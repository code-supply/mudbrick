defmodule Mudbrick.OpenType.GPOS do
  @moduledoc false

  # Pair adjustment (kerning) from the GPOS table.
  #
  # Within a lookup, the first subtable that matches a pair of glyphs decides
  # its adjustment; later subtables are not consulted for that pair.

  import Bitwise
  import Mudbrick.OpenType.LayoutTable, only: [offset: 2, coverage_glyphs: 1, class_def: 1]

  alias Mudbrick.OpenType.LayoutTable

  @doc """
  Reads the lookups behind the `kern` feature for the font's default script.

  Returns a list of lookups, each a list of subtables.
  """
  def read_kern_lookups(table) do
    table
    |> LayoutTable.lookups(["kern"], 9)
    |> Enum.filter(&match?({2, _}, &1))
    |> Enum.map(fn {2, subtables} -> Enum.map(subtables, &subtable/1) end)
  end

  @doc """
  The adjustment to each glyph's advance caused by pair kerning, as a list the
  same length as `glyphs`.
  """
  def advance_adjustments(lookups, glyphs) do
    pairs = Enum.zip(glyphs, Enum.drop(glyphs, 1) ++ [nil])

    Enum.map(pairs, fn
      {_first, nil} ->
        0

      {first, second} ->
        lookups
        |> Enum.map(&first_advance(&1, first, second))
        |> Enum.sum()
    end)
  end

  defp first_advance(subtables, first, second) do
    case find_pair(subtables, first, second) do
      {x_advance, _} -> x_advance
      nil -> 0
    end
  end

  defp find_pair(subtables, first, second) do
    Enum.find_value(subtables, &pair(&1, first, second))
  end

  defp pair({:glyph_pairs, pairs}, first, second) do
    get_in(pairs, [Access.key(first, %{}), Access.key(second)])
  end

  defp pair({:class_pairs, coverage, class1, class2, records}, first, second) do
    if MapSet.member?(coverage, first) do
      records
      |> elem(Map.get(class1, first, 0))
      |> elem(Map.get(class2, second, 0))
    end
  end

  # -- pair adjustment subtables -------------------------------------------------

  defp subtable(
         <<1::16, coverage::16, format1::16, format2::16, count::16, offsets::binary>> = data
       ) do
    glyphs = data |> offset(coverage) |> coverage_glyphs()
    pair_sets = for <<(<<off::16>> <- binary_part(offsets, 0, count * 2))>>, do: off

    {:glyph_pairs,
     glyphs
     |> Enum.zip(pair_sets)
     |> Map.new(fn {glyph, off} -> {glyph, pair_set(offset(data, off), format1, format2)} end)}
  end

  defp subtable(
         <<2::16, coverage::16, format1::16, format2::16, class1_off::16, class2_off::16,
           class1_count::16, class2_count::16, records::binary>> = data
       ) do
    size1 = value_size(format1)
    size2 = value_size(format2)

    {rows, _} =
      Enum.map_reduce(1..class1_count, records, fn _, rest ->
        {row, rest} =
          Enum.map_reduce(1..class2_count, rest, fn _, rest ->
            <<v1::binary-size(^size1), v2::binary-size(^size2), rest::binary>> = rest
            {{x_advance(format1, v1), x_advance(format2, v2)}, rest}
          end)

        {List.to_tuple(row), rest}
      end)

    {:class_pairs, data |> offset(coverage) |> coverage_glyphs() |> MapSet.new(),
     data |> offset(class1_off) |> class_def(), data |> offset(class2_off) |> class_def(),
     List.to_tuple(rows)}
  end

  defp pair_set(<<count::16, records::binary>>, format1, format2) do
    size1 = value_size(format1)
    size2 = value_size(format2)

    for <<(<<second::16, v1::binary-size(^size1), v2::binary-size(^size2)>> <-
             binary_part(records, 0, count * (2 + size1 + size2)))>>,
        into: %{},
        do: {second, {x_advance(format1, v1), x_advance(format2, v2)}}
  end

  # -- value records -------------------------------------------------------------

  defp value_size(format), do: 2 * Enum.count(0..15, &((format >>> &1 &&& 1) == 1))

  defp x_advance(format, record) do
    skipped = 2 * Enum.count(0..1, &((format >>> &1 &&& 1) == 1))

    if (format &&& 0x4) != 0 do
      <<_::binary-size(^skipped), value::signed-16, _::binary>> = record
      value
    else
      0
    end
  end
end

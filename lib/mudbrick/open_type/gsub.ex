defmodule Mudbrick.OpenType.GSUB do
  @moduledoc false

  # Glyph substitution from the GSUB table: single substitutions (type 1) and
  # ligatures (type 4), for the features that are on by default. Other lookup
  # types are ignored.
  #
  # Within a lookup, the first subtable that matches at a position wins.

  import Mudbrick.OpenType.LayoutTable, only: [offset: 2, coverage_glyphs: 1]

  alias Mudbrick.OpenType.LayoutTable

  @default_features ~w(ccmp locl rlig liga clig calt rclt)

  @doc "Reads the lookups behind the default features for the font's default script."
  def read_lookups(table) do
    table
    |> LayoutTable.lookups(@default_features, 7)
    |> Enum.flat_map(fn
      {1, subtables} -> [{:single, Enum.map(subtables, &single/1)}]
      {4, subtables} -> [{:ligature, Enum.map(subtables, &ligature/1)}]
      _unsupported -> []
    end)
  end

  @doc "Applies every lookup, in order, to a list of glyph ids."
  def substitute(lookups, glyphs) do
    Enum.reduce(lookups, glyphs, fn {_kind, subtables}, glyphs ->
      apply_lookup(subtables, glyphs)
    end)
  end

  @doc "The `{ligature_glyph, component_glyphs}` rules of every ligature lookup."
  def ligatures(lookups) do
    for {:ligature, subtables} <- lookups,
        {:ligatures, rules} <- subtables,
        {first, sets} <- rules,
        {components, ligature} <- sets,
        do: {ligature, [first | components]}
  end

  defp apply_lookup(_subtables, []), do: []

  defp apply_lookup(subtables, [glyph | rest]) do
    case Enum.find_value(subtables, &substitution(&1, glyph, rest)) do
      {replacement, remaining} -> [replacement | apply_lookup(subtables, remaining)]
      nil -> [glyph | apply_lookup(subtables, rest)]
    end
  end

  defp substitution({:single, replacements}, glyph, rest) do
    case Map.fetch(replacements, glyph) do
      {:ok, replacement} -> {replacement, rest}
      :error -> nil
    end
  end

  defp substitution({:ligatures, rules}, glyph, rest) do
    rules
    |> Map.get(glyph, [])
    |> Enum.find_value(fn {components, ligature} ->
      if List.starts_with?(rest, components) do
        {ligature, Enum.drop(rest, length(components))}
      end
    end)
  end

  defp single(<<1::16, coverage::16, delta::signed-16, _::binary>> = data) do
    {:single,
     data
     |> offset(coverage)
     |> coverage_glyphs()
     |> Map.new(&{&1, rem(&1 + delta + 65_536, 65_536)})}
  end

  defp single(<<2::16, coverage::16, count::16, replacements::binary>> = data) do
    glyphs = data |> offset(coverage) |> coverage_glyphs()
    replacements = for <<(<<glyph::16>> <- binary_part(replacements, 0, count * 2))>>, do: glyph

    {:single, glyphs |> Enum.zip(replacements) |> Map.new()}
  end

  defp ligature(<<1::16, coverage::16, count::16, offsets::binary>> = data) do
    sets = for <<(<<off::16>> <- binary_part(offsets, 0, count * 2))>>, do: off

    {:ligatures,
     data
     |> offset(coverage)
     |> coverage_glyphs()
     |> Enum.zip(sets)
     |> Map.new(fn {glyph, off} -> {glyph, ligature_set(offset(data, off))} end)}
  end

  defp ligature_set(<<count::16, offsets::binary>> = set) do
    for <<(<<off::16>> <- binary_part(offsets, 0, count * 2))>> do
      <<ligature::16, component_count::16, components::binary>> = offset(set, off)

      {for(<<(<<glyph::16>> <- binary_part(components, 0, (component_count - 1) * 2))>>,
         do: glyph
       ), ligature}
    end
  end
end

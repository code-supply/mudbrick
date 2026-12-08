defmodule Mudbrick.OpenType.Subset do
  @moduledoc false

  # Cuts a font down to the glyphs a document draws.
  #
  # Glyph ids are left alone, so everything that already refers to glyphs (the
  # text in content streams, glyph widths) stays valid. Outlines of unused
  # glyphs are emptied rather than renumbered, and tables that only matter for
  # laying out text (substitution, kerning, character mapping) are dropped,
  # since text is already laid out by the time it reaches a PDF.
  #
  # Fonts with TrueType outlines also lose the glyphs after the last one kept.

  import Bitwise

  alias Mudbrick.OpenType
  alias Mudbrick.OpenType.CFF

  @truetype_version 0x00010000
  @cff_version 0x4F54544F

  @kept_tables ~w(cvt  fpgm prep)
  @whole_file_checksum 0xB1B0AFBA
  @head_adjustment_offset 8
  @head_loca_format_offset 50
  @maxp_glyph_count_offset 4
  @hhea_full_metrics_offset 34
  # A full horizontal metric is an advance width and a side bearing. Glyphs
  # after the last full metric have just a side bearing.
  @full_metric_size 4
  @bearing_size 2
  # Offsets in the short form of loca are stored halved in 16 bits.
  @max_short_loca_length 2 * 0xFFFF

  @spec truetype(OpenType.t(), Enumerable.t()) :: binary()
  def truetype(%OpenType{outlines: :truetype} = font, glyphs) do
    keep =
      font
      |> with_components(MapSet.new([0 | Enum.to_list(glyphs)]))
      |> Enum.filter(&(&1 < glyph_count(font)))

    # Glyphs after the last one kept are never referred to, so the font can
    # simply stop there, rather than carrying an empty slot for each of them.
    count = Enum.max(keep) + 1
    {glyf, loca, loca_format} = outlines(font, MapSet.new(keep), count)

    tables =
      for tag <- @kept_tables, data = OpenType.table(font, tag), into: %{}, do: {tag, data}

    tables
    |> Map.put("head", head(font, loca_format))
    |> Map.put("maxp", maxp(font, count))
    |> Map.put("hhea", hhea(font, count))
    |> Map.put("hmtx", hmtx(font, count))
    |> Map.put("glyf", glyf)
    |> Map.put("loca", loca)
    |> assemble(@truetype_version)
  end

  @doc """
  Cuts a font with CFF outlines down to the glyphs a document draws. Gives an
  error for fonts whose outlines can't be safely reduced, like those built from
  accented characters or with calculated subroutine numbers.
  """
  @spec cff(OpenType.t(), Enumerable.t()) :: {:ok, binary()} | {:error, atom()}
  def cff(%OpenType{outlines: :cff} = font, glyphs) do
    with {:ok, cff} <- CFF.subset(OpenType.table(font, "CFF "), glyphs) do
      tables =
        for tag <- ~w(head hhea hmtx maxp), into: %{}, do: {tag, OpenType.table(font, tag)}

      {:ok,
       tables
       |> Map.update!("head", &without_adjustment/1)
       |> Map.put("CFF ", cff)
       |> assemble(@cff_version)}
    end
  end

  defp glyph_count(font) do
    <<_version::32, count::16, _::binary>> = OpenType.table(font, "maxp")
    count
  end

  defp full_metrics(font) do
    <<_::binary-size(@hhea_full_metrics_offset), count::16, _::binary>> =
      OpenType.table(font, "hhea")

    count
  end

  defp with_components(font, glyphs), do: add_components(font, MapSet.to_list(glyphs), glyphs)

  defp add_components(_font, [], seen), do: seen

  defp add_components(font, [gid | pending], seen) do
    new =
      font
      |> OpenType.glyph_components(gid)
      |> Enum.reject(&MapSet.member?(seen, &1))

    add_components(font, new ++ pending, MapSet.union(seen, MapSet.new(new)))
  end

  defp outlines(font, keep, count) do
    glyphs =
      for gid <- 0..(count - 1) do
        if MapSet.member?(keep, gid), do: pad(OpenType.glyph_data(font, gid)), else: <<>>
      end

    offsets =
      glyphs
      |> Enum.scan(0, &(byte_size(&1) + &2))
      |> then(&[0 | &1])

    format = if List.last(offsets) <= @max_short_loca_length, do: 0, else: 1

    {IO.iodata_to_binary(glyphs), loca(offsets, format), format}
  end

  defp loca(offsets, 0), do: for(offset <- offsets, into: <<>>, do: <<div(offset, 2)::16>>)
  defp loca(offsets, 1), do: for(offset <- offsets, into: <<>>, do: <<offset::32>>)

  defp without_adjustment(<<before::binary-size(@head_adjustment_offset), _::32, rest::binary>>),
    do: <<before::binary, 0::32, rest::binary>>

  defp head(font, loca_format) do
    <<before::binary-size(@head_adjustment_offset), _adjustment::32,
      middle::binary-size(@head_loca_format_offset - @head_adjustment_offset - 4),
      _loca_format::16, rest::binary>> = OpenType.table(font, "head")

    <<before::binary, 0::32, middle::binary, loca_format::16, rest::binary>>
  end

  defp maxp(font, count) do
    <<before::binary-size(@maxp_glyph_count_offset), _count::16, rest::binary>> =
      OpenType.table(font, "maxp")

    <<before::binary, count::16, rest::binary>>
  end

  defp hhea(font, count) do
    <<before::binary-size(@hhea_full_metrics_offset), _full_metrics::16, rest::binary>> =
      OpenType.table(font, "hhea")

    <<before::binary, min(full_metrics(font), count)::16, rest::binary>>
  end

  defp hmtx(font, count) do
    hmtx = OpenType.table(font, "hmtx")
    full = full_metrics(font)

    if count <= full do
      binary_part(hmtx, 0, count * @full_metric_size)
    else
      binary_part(hmtx, 0, full * @full_metric_size + (count - full) * @bearing_size)
    end
  end

  defp assemble(tables, version) do
    sorted = Enum.sort(tables)
    count = length(sorted)
    first_offset = 12 + 16 * count

    {entries, _next_offset} =
      Enum.map_reduce(sorted, first_offset, fn {tag, data}, offset ->
        {{tag, checksum(data), offset, byte_size(data), pad(data)}, offset + padded_size(data)}
      end)

    directory =
      for {tag, sum, offset, length, _data} <- entries, into: <<>> do
        <<tag::binary-size(4), sum::32, offset::32, length::32>>
      end

    body = for {_tag, _sum, _offset, _length, data} <- entries, into: <<>>, do: data
    unadjusted = <<header(count, version)::binary, directory::binary, body::binary>>

    put_adjustment(unadjusted, entries, @whole_file_checksum - checksum(unadjusted))
  end

  defp header(count, version) do
    search_range = 16 * (1 <<< floor(:math.log2(count)))
    entry_selector = floor(:math.log2(count))

    <<version::32, count::16, search_range::16, entry_selector::16,
      16 * count - search_range::16>>
  end

  defp put_adjustment(file, entries, adjustment) do
    {_tag, _sum, head_offset, _length, _data} = List.keyfind(entries, "head", 0)
    at = head_offset + @head_adjustment_offset
    <<before::binary-size(^at), _::32, rest::binary>> = file
    wrapped = adjustment &&& 0xFFFFFFFF

    <<before::binary, wrapped::32, rest::binary>>
  end

  defp checksum(data) do
    padded = pad(data)

    for <<word::32 <- padded>>, reduce: 0 do
      sum -> sum + word &&& 0xFFFFFFFF
    end
  end

  defp pad(data), do: <<data::binary, 0::size((padded_size(data) - byte_size(data)) * 8)>>

  defp padded_size(data), do: byte_size(data) + 3 &&& bnot(3)
end

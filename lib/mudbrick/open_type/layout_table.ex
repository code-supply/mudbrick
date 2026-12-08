defmodule Mudbrick.OpenType.LayoutTable do
  @moduledoc false

  # Structures shared by the GSUB and GPOS tables: script, feature and lookup
  # lists, coverage tables and class definitions.

  @doc """
  The lookups behind any feature in `tags`, for the font's default script and
  language, in lookup-list order.

  Each lookup is `{type, subtables}` where `subtables` are raw binaries. Extension
  lookups are unwrapped to the type and binaries they point at.
  """
  def lookups(nil, _tags, _extension_type), do: []

  def lookups(
        <<_major::16, _minor::16, script_list::16, feature_list::16, lookup_list::16, _::binary>> =
          table,
        tags,
        extension_type
      ) do
    features = features(offset(table, feature_list))
    lookup_list = offset(table, lookup_list)

    table
    |> offset(script_list)
    |> default_feature_indices()
    |> Enum.map(&Enum.at(features, &1))
    |> Enum.filter(fn {tag, _} -> tag in tags end)
    |> Enum.flat_map(fn {_tag, lookup_indices} -> lookup_indices end)
    |> Enum.uniq()
    |> Enum.sort()
    |> Enum.map(&lookup(lookup_list, &1, extension_type))
  end

  def coverage_glyphs(<<1::16, count::16, glyphs::binary>>),
    do: for(<<(<<glyph::16>> <- binary_part(glyphs, 0, count * 2))>>, do: glyph)

  def coverage_glyphs(<<2::16, count::16, ranges::binary>>) do
    for <<(<<first::16, last::16, _start_index::16>> <- binary_part(ranges, 0, count * 6))>>,
        glyph <- first..last,
        do: glyph
  end

  def class_def(<<1::16, first::16, count::16, classes::binary>>) do
    for(<<(<<class::16>> <- binary_part(classes, 0, count * 2))>>, do: class)
    |> Enum.with_index(first)
    |> Map.new(fn {class, glyph} -> {glyph, class} end)
  end

  def class_def(<<2::16, count::16, ranges::binary>>) do
    for <<(<<first::16, last::16, class::16>> <- binary_part(ranges, 0, count * 6))>>,
        glyph <- first..last,
        into: %{},
        do: {glyph, class}
  end

  def offset(binary, offset), do: binary_part(binary, offset, byte_size(binary) - offset)

  defp default_feature_indices(<<count::16, records::binary>> = script_list) do
    scripts =
      for <<(<<tag::binary-size(4), off::16>> <- binary_part(records, 0, count * 6))>>,
        into: %{},
        do: {tag, off}

    case scripts["latn"] || scripts["DFLT"] do
      nil -> []
      off -> script_list |> offset(off) |> default_lang_sys() |> lang_sys_features()
    end
  end

  defp default_lang_sys(<<0::16, _::binary>>), do: nil
  defp default_lang_sys(<<off::16, _::binary>> = script), do: offset(script, off)

  defp lang_sys_features(nil), do: []

  defp lang_sys_features(<<_lookup_order::16, required::16, count::16, indices::binary>>) do
    listed = for <<(<<index::16>> <- binary_part(indices, 0, count * 2))>>, do: index
    if required == 0xFFFF, do: listed, else: [required | listed]
  end

  defp features(<<count::16, records::binary>> = feature_list) do
    for <<(<<tag::binary-size(4), off::16>> <- binary_part(records, 0, count * 6))>> do
      <<_params::16, lookup_count::16, indices::binary>> = offset(feature_list, off)

      {tag, for(<<(<<index::16>> <- binary_part(indices, 0, lookup_count * 2))>>, do: index)}
    end
  end

  defp lookup(<<_count::16, offsets::binary>> = lookup_list, index, extension_type) do
    <<_::binary-size(^index * 2), lookup_offset::16, _::binary>> = offsets
    <<type::16, _flag::16, count::16, rest::binary>> = lookup = offset(lookup_list, lookup_offset)

    subtables =
      for <<(<<off::16>> <- binary_part(rest, 0, count * 2))>>, do: offset(lookup, off)

    unwrap_extension(type, subtables, extension_type)
  end

  defp unwrap_extension(type, subtables, type) do
    resolved =
      for <<1::16, actual_type::16, off::32, _::binary>> = extension <- subtables,
          do: {actual_type, offset(extension, off)}

    case resolved do
      [] -> {type, []}
      [{actual_type, _} | _] -> {actual_type, Enum.map(resolved, &elem(&1, 1))}
    end
  end

  defp unwrap_extension(type, subtables, _extension_type), do: {type, subtables}
end

defmodule Mudbrick.OpenType do
  @moduledoc false

  # Reads the parts of OpenType and TrueType fonts that Mudbrick needs:
  # naming, metrics, character mapping, glyph substitution and kerning.

  import Bitwise

  alias Mudbrick.OpenType.GPOS
  alias Mudbrick.OpenType.GSUB

  @type t :: %__MODULE__{}

  @derive {Inspect, only: [:name, :units_per_em]}
  defstruct data: <<>>,
            tables: %{},
            name: nil,
            outlines: :truetype,
            units_per_em: 1000,
            bbox: [],
            ascent: 0,
            descent: 0,
            cap_height: 0,
            stem_v: 0,
            italic_angle: 0.0,
            flags: 0,
            glyph_widths: [],
            default_width: 0,
            cmap: %{},
            kern_lookups: [],
            subst_lookups: []

  @flag_fixed 0b0001
  @flag_serif 0b0010
  @flag_symbolic 0b0100
  @flag_script 0b1000
  @flag_italic 0b1000000
  @flag_force_bold 1 <<< 18

  def parse(data) do
    %__MODULE__{data: data, outlines: outlines(data), tables: read_table_directory(data)}
    |> read_name()
    |> read_head()
    |> read_os2()
    |> read_post()
    |> read_hmtx()
    |> scale_metrics()
    |> read_cmap()
    |> read_kerning()
    |> read_substitutions()
  end

  defp outlines(<<"OTTO", _::binary>>), do: :cff
  defp outlines(_data), do: :truetype

  defp read_table_directory(<<_version::32, count::16, _::48, rest::binary>>) do
    for <<(<<tag::binary-size(4), _checksum::32, offset::32, length::32>> <-
             binary_part(rest, 0, count * 16))>>,
        into: %{},
        do: {tag, {offset, length}}
  end

  @doc "The raw bytes of a table, or `nil` if the font doesn't have it."
  def table(font, tag) do
    case font.tables do
      %{^tag => {offset, length}} -> binary_part(font.data, offset, length)
      _ -> nil
    end
  end

  defp read_name(font) do
    %{font | name: font |> table("name") |> postscript_name()}
  end

  defp postscript_name(nil), do: "NO-VALID-NAME"

  defp postscript_name(<<_format::16, count::16, string_offset::16, rest::binary>> = table) do
    names =
      for <<(<<platform::16, encoding::16, _language::16, name_id::16, length::16, offset::16>> <-
               binary_part(rest, 0, count * 12))>>,
          {platform, encoding} in [{3, 1}, {3, 10}, {0, 3}, {0, 4}, {0, 6}],
          into: %{} do
        raw = binary_part(table, string_offset + offset, length)
        {name_id, :unicode.characters_to_binary(raw, {:utf16, :big})}
      end

    names[6] || names[4] || names[1] || "NO-VALID-NAME"
  end

  defp read_head(font) do
    case table(font, "head") do
      <<_version::32, _revision::32, _checksum_adjustment::32, 0x5F0F3CF5::32, _flags::16,
        units_per_em::16, _created::64, _modified::64, x_min::signed-16, y_min::signed-16,
        x_max::signed-16, y_max::signed-16, _::binary>> ->
        %{font | units_per_em: units_per_em, bbox: [x_min, y_min, x_max, y_max]}

      nil ->
        %{font | units_per_em: 1000, bbox: [-100, -100, 100, 100]}
    end
  end

  defp read_os2(font) do
    {weight_class, family_class, font} =
      case table(font, "OS/2") do
        nil ->
          [_, y_min, _, y_max] = font.bbox
          {500, 0, %{font | ascent: y_max, descent: y_min, cap_height: y_max}}

        <<version::16, _avg_char_width::signed-16, weight_class::16, _width_class::16,
          _fs_type::16, _subscript_and_superscript::binary-size(16), _strikeout::binary-size(4),
          family_class::signed-16, _panose::binary-size(10), _unicode_ranges::binary-size(16),
          _vendor::32, _fs_selection::16, _first_char::16, _last_char::16,
          typo_ascender::signed-16, typo_descender::signed-16, _typo_line_gap::signed-16,
          _win_ascent::16, _win_descent::16, rest::binary>> ->
          {weight_class, family_class,
           %{
             font
             | ascent: typo_ascender,
               descent: typo_descender,
               cap_height: cap_height(version, rest, font.units_per_em)
           }}
      end

    stem_v = 50 + trunc(weight_class / 65.0 * (weight_class / 65.0))

    flags =
      @flag_symbolic ||| serif_flag(family_class) ||| script_flag(family_class) |||
        force_bold_flag(weight_class)

    %{font | stem_v: stem_v, flags: flags}
  end

  defp cap_height(
         version,
         <<_code_pages::64, _x_height::signed-16, cap_height::signed-16, _::binary>>,
         _
       )
       when version > 1,
       do: cap_height

  defp cap_height(_version, _rest, units_per_em), do: 0.7 * units_per_em

  defp serif_flag(family_class) when (family_class >>> 8) in 1..7, do: @flag_serif
  defp serif_flag(_), do: 0

  defp script_flag(family_class) when family_class >>> 8 == 10, do: @flag_script
  defp script_flag(_), do: 0

  defp force_bold_flag(weight_class) when weight_class >= 600, do: @flag_force_bold
  defp force_bold_flag(_), do: 0

  defp read_post(font) do
    case table(font, "post") do
      <<_version::32, mantissa::signed-16, fraction::16, _underline::binary-size(4),
        is_fixed_pitch::32, _::binary>> ->
        italic_angle = mantissa + fraction / 65_536

        flags =
          font.flags ||| if(italic_angle != 0, do: @flag_italic, else: 0) |||
            if is_fixed_pitch > 0, do: @flag_fixed, else: 0

        %{font | italic_angle: italic_angle, flags: flags}

      nil ->
        font
    end
  end

  defp read_hmtx(font) do
    with <<_::binary-size(34), metric_count::16>> <- table(font, "hhea"),
         <<_version::32, glyph_count::16, _::binary>> <- table(font, "maxp"),
         hmtx when is_binary(hmtx) <- table(font, "hmtx") do
      advances =
        for <<(<<advance::16, _bearing::16>> <- binary_part(hmtx, 0, metric_count * 4))>>,
          do: advance

      padding = List.duplicate(List.last(advances), max(glyph_count - metric_count, 0))
      widths = advances ++ padding

      %{font | glyph_widths: widths, default_width: hd(widths)}
    else
      _ -> font
    end
  end

  # PDF measures glyphs in thousandths of an em, whatever grid the font was
  # designed on, so convert everything the PDF will see up front.
  defp scale_metrics(font) do
    scale = &to_pdf_units(font, &1)
    [x_min, y_min, x_max, y_max] = font.bbox

    %{
      font
      | bbox: [scale.(x_min), scale.(y_min), scale.(x_max), scale.(y_max)],
        ascent: scale.(font.ascent),
        descent: scale.(font.descent),
        cap_height: scale.(font.cap_height),
        glyph_widths: Enum.map(font.glyph_widths, scale),
        default_width: scale.(font.default_width)
    }
  end

  defp to_pdf_units(font, value), do: round(value * 1000 / font.units_per_em)

  @cmap_preference [{3, 10}, {0, 6}, {0, 4}, {3, 1}, {0, 3}, {0, 2}, {0, 1}, {0, 0}, {3, 0}]

  @doc "Glyph id for a codepoint; 0 (the missing glyph) when unmapped."
  def glyph_id(font, codepoint), do: Map.get(font.cmap, codepoint, 0)

  @doc "Map of glyph id to the codepoints it represents, for text extraction."
  def codepoints(font) do
    characters =
      font.cmap
      |> Enum.sort()
      |> Enum.reduce(%{}, fn {codepoint, gid}, acc -> Map.put_new(acc, gid, [codepoint]) end)

    font.subst_lookups
    |> GSUB.ligatures()
    |> Enum.reduce(characters, fn {ligature, components}, acc ->
      if Enum.all?(components, &Map.has_key?(characters, &1)) do
        Map.put_new(acc, ligature, Enum.flat_map(components, &Map.fetch!(characters, &1)))
      else
        acc
      end
    end)
  end

  defp read_cmap(font) do
    case table(font, "cmap") do
      <<_version::16, count::16, rest::binary>> = cmap ->
        encodings =
          for <<(<<platform::16, encoding::16, offset::32>> <- binary_part(rest, 0, count * 8))>>,
            do: {{platform, encoding}, offset}

        {_, offset} =
          Enum.find_value(@cmap_preference, hd(encodings), fn preferred ->
            List.keyfind(encodings, preferred, 0)
          end)

        subtable = binary_part(cmap, offset, byte_size(cmap) - offset)
        %{font | cmap: subtable |> cmap_subtable()}

      _ ->
        font
    end
  end

  defp cmap_subtable(<<4::16, _length::16, _language::16, rest::binary>>) do
    <<double_segments::16, _search::48, segments::binary>> = rest
    count = div(double_segments, 2)

    <<end_codes::binary-size(^count)-unit(16), _reserved::16,
      start_codes::binary-size(^count)-unit(16), deltas::binary-size(^count)-unit(16),
      range_offsets::binary-size(^count)-unit(16), glyph_ids::binary>> = segments

    segments =
      Enum.zip([
        for(<<(<<x::16>> <- end_codes)>>, do: x),
        for(<<(<<x::16>> <- start_codes)>>, do: x),
        for(<<(<<x::16>> <- deltas)>>, do: x),
        for(<<(<<x::16>> <- range_offsets)>>, do: x)
      ])

    segments
    |> Enum.with_index()
    |> Enum.flat_map(fn
      {{0xFFFF, _start, _delta, _offset}, _index} ->
        []

      {{last, first, delta, 0}, _index} ->
        for code <- first..last, do: {code, code + delta &&& 0xFFFF}

      {{last, first, delta, offset}, index} ->
        for code <- first..last do
          position = offset + 2 * (code - first) - 2 * (count - index)
          <<_::binary-size(^position), glyph::16, _::binary>> = glyph_ids
          {code, if(glyph == 0, do: 0, else: glyph + delta &&& 0xFFFF)}
        end
    end)
    |> Enum.reject(fn {_code, gid} -> gid == 0 end)
    |> Map.new()
  end

  defp cmap_subtable(
         <<12::16, _reserved::16, _length::32, _language::32, count::32, groups::binary>>
       ) do
    for <<(<<first::32, last::32, gid::32>> <- binary_part(groups, 0, count * 12))>>,
        code <- first..last,
        into: %{},
        do: {code, gid + code - first}
  end

  defp cmap_subtable(_unsupported), do: %{}

  defp read_kerning(font) do
    %{font | kern_lookups: font |> table("GPOS") |> GPOS.read_kern_lookups()}
  end

  defp read_substitutions(font) do
    %{font | subst_lookups: font |> table("GSUB") |> GSUB.read_lookups()}
  end

  @doc """
  Substitutes glyphs for the text and measures how much pair kerning moves each
  one, as a list of `{glyph_id, kerning}`. Negative kerning pulls the next glyph
  closer.
  """
  def shape(font, text) do
    glyphs =
      for codepoint <- String.to_charlist(text), do: glyph_id(font, codepoint)

    glyphs = GSUB.substitute(font.subst_lookups, glyphs)

    adjustments =
      for kerning <- GPOS.advance_adjustments(font.kern_lookups, glyphs),
          do: to_pdf_units(font, kerning)

    Enum.zip(glyphs, adjustments)
  end

  @doc """
  The raw outline data of a glyph in a font with TrueType outlines. Empty for
  glyphs without an outline (like a space), glyphs the font doesn't have, and
  fonts that don't have TrueType outlines.
  """
  def glyph_data(%{outlines: :truetype} = font, gid) do
    with <<_::binary-size(50), format::signed-16, _::binary>> <- table(font, "head"),
         loca when is_binary(loca) <- table(font, "loca"),
         glyf when is_binary(glyf) <- table(font, "glyf"),
         {start, finish} when finish > start <- glyph_range(loca, format, gid),
         true <- finish <= byte_size(glyf) do
      binary_part(glyf, start, finish - start)
    else
      _ -> <<>>
    end
  end

  def glyph_data(_font, _gid), do: <<>>

  defp glyph_range(loca, 0, gid) do
    skip = gid * 2

    case loca do
      <<_::binary-size(^skip), start::16, finish::16, _::binary>> -> {start * 2, finish * 2}
      _ -> nil
    end
  end

  defp glyph_range(loca, 1, gid) do
    skip = gid * 4

    case loca do
      <<_::binary-size(^skip), start::32, finish::32, _::binary>> -> {start, finish}
      _ -> nil
    end
  end

  @doc "The glyphs a composite glyph is built from. Empty for simple glyphs."
  def glyph_components(font, gid) do
    case glyph_data(font, gid) do
      <<contours::signed-16, _bounds::binary-size(8), components::binary>> when contours < 0 ->
        component_glyphs(components, [])

      _ ->
        []
    end
  end

  @more_components 0x0020

  defp component_glyphs(<<flags::16, gid::16, rest::binary>>, acc) do
    skip = argument_size(flags) + transform_size(flags)
    <<_::binary-size(^skip), rest::binary>> = rest

    if (flags &&& @more_components) != 0 do
      component_glyphs(rest, [gid | acc])
    else
      Enum.reverse([gid | acc])
    end
  end

  defp argument_size(flags) when (flags &&& 0x0001) != 0, do: 4
  defp argument_size(_flags), do: 2

  defp transform_size(flags) when (flags &&& 0x0008) != 0, do: 2
  defp transform_size(flags) when (flags &&& 0x0040) != 0, do: 4
  defp transform_size(flags) when (flags &&& 0x0080) != 0, do: 8
  defp transform_size(_flags), do: 0

  @doc "Width of a glyph before any kerning."
  def glyph_width(font, gid), do: Enum.at(font.glyph_widths, gid, font.default_width)

  @doc "Lays out text as a list of `{glyph_id, x_advance}`, kerning included."
  def layout(font, text) do
    for {gid, kerning} <- shape(font, text), do: {gid, glyph_width(font, gid) + kerning}
  end
end

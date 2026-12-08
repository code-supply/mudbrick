defmodule Mudbrick.Font do
  @type t :: %__MODULE__{
          descendant: Mudbrick.Indirect.Object.t(),
          encoding: atom(),
          name: atom(),
          resource_identifier: atom(),
          to_unicode: Mudbrick.Indirect.Object.t(),
          type: atom(),
          parsed: map()
        }

  @enforce_keys [
    :name,
    :resource_identifier,
    :type
  ]

  defstruct [
    :descendant,
    :encoding,
    :name,
    :resource_identifier,
    :to_unicode,
    :type,
    :parsed
  ]

  defmodule MustBeChosen do
    defexception message: "You must choose a font unless you have exactly one font"
  end

  defmodule Unregistered do
    defexception [:message]
  end

  alias __MODULE__
  alias Mudbrick.Document
  alias Mudbrick.Font.CMap
  alias Mudbrick.Object
  alias Mudbrick.OpenType
  alias Mudbrick.Stream

  @doc false
  def new(opts) do
    case Keyword.fetch(opts, :parsed) do
      {:ok, _parsed} ->
        struct!(__MODULE__, Keyword.put(opts, :type, :Type0))

      :error ->
        struct!(__MODULE__, opts)
    end
  end

  @doc false
  def add_objects(doc, fonts) do
    sorted_fonts = fonts |> Enum.into([]) |> Enum.sort()

    {doc, font_objects, _id} =
      for {human_name, file_contents} <- sorted_fonts, reduce: {doc, %{}, 0} do
        {doc, font_objects, id} ->
          font_opts =
            [resource_identifier: :"F#{id + 1}"]

          opentype = OpenType.parse(file_contents)

          font_name = String.to_atom(opentype.name)

          {doc, font} =
            doc
            |> add_font_file(file_contents, opentype.outlines)
            |> add_descriptor(opentype, font_name)
            |> add_cid_font(opentype, font_name)
            |> add_font(opentype, font_name, font_opts)

          {doc, Map.put(font_objects, human_name, font), id + 1}
      end

    {doc, font_objects}
  end

  @doc false
  def width(_font, _size, "", _opts) do
    0
  end

  def width(font, size, text, opts) do
    glyphs = OpenType.shape(font.parsed, text)

    widths =
      if Keyword.get(opts, :auto_kern) do
        for {gid, kerning} <- glyphs, do: OpenType.glyph_width(font.parsed, gid) + kerning
      else
        for {gid, _kerning} <- glyphs, do: OpenType.glyph_width(font.parsed, gid)
      end

    Enum.reduce(widths, 0, fn width, acc ->
      acc + width / 1000 * size
    end)
  end

  @doc false
  def kerned(font, text) do
    for {gid, kerning} <- OpenType.shape(font.parsed, text) do
      case kerning do
        0 -> Mudbrick.to_hex(gid)
        kerning -> {Mudbrick.to_hex(gid), -kerning}
      end
    end
  end

  defp add_font_file(doc, contents, outlines) do
    doc
    |> Document.add(
      Stream.new(
        compress: doc.compress,
        data: contents,
        additional_entries: font_file_entries(contents, outlines)
      )
    )
  end

  defp font_file_entries(contents, :cff),
    do: %{Length1: byte_size(contents), Subtype: :OpenType}

  defp font_file_entries(contents, :truetype),
    do: %{Length1: byte_size(contents)}

  defp add_descriptor(doc, opentype, font_name) do
    doc
    |> Document.add(
      &Font.Descriptor.new(
        ascent: opentype.ascent,
        cap_height: opentype.cap_height,
        descent: opentype.descent,
        file: &1,
        file_key: file_key(opentype.outlines),
        flags: opentype.flags,
        font_name: font_name,
        bounding_box: opentype.bbox,
        italic_angle: opentype.italic_angle,
        stem_vertical: opentype.stem_v
      )
    )
  end

  defp add_cid_font(doc, opentype, font_name) do
    doc
    |> Document.add(
      &Font.CIDFont.new(
        default_width: opentype.default_width,
        descriptor: &1,
        type: cid_font_type(opentype.outlines),
        cid_to_gid_map: cid_to_gid_map(opentype.outlines),
        font_name: font_name,
        widths: opentype.glyph_widths
      )
    )
  end

  defp file_key(:cff), do: :FontFile3
  defp file_key(:truetype), do: :FontFile2

  defp cid_font_type(:cff), do: :CIDFontType0
  defp cid_font_type(:truetype), do: :CIDFontType2

  defp cid_to_gid_map(:cff), do: nil
  defp cid_to_gid_map(:truetype), do: :Identity

  defp add_font({doc, cid_font}, opentype, font_name, font_opts) do
    doc
    |> Document.add(CMap.new(compress: doc.compress, parsed: opentype))
    |> Document.add(fn cmap ->
      Font.new(
        Keyword.merge(font_opts,
          descendant: cid_font,
          encoding: :"Identity-H",
          name: font_name,
          parsed: opentype,
          to_unicode: cmap
        )
      )
    end)
  end

  defimpl Mudbrick.Object do
    def to_iodata(font) do
      Object.to_iodata(%{
        Type: :Font,
        BaseFont: font.name,
        Subtype: font.type,
        Encoding: font.encoding,
        DescendantFonts: [font.descendant.ref],
        ToUnicode: font.to_unicode.ref
      })
    end
  end
end

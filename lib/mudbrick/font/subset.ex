defmodule Mudbrick.Font.Subset do
  @moduledoc false

  # Cuts the font data in a document down to what the document actually draws.
  # Runs when the document is rendered, once all the text is known. Objects are
  # replaced in place, so object numbers stay as they were.
  #
  # Every font has its glyph widths and glyph-to-text mapping reduced. Fonts
  # with TrueType outlines also have their font file reduced; fonts with CFF
  # outlines keep their whole file.

  alias Mudbrick.Document
  alias Mudbrick.Font
  alias Mudbrick.Font.UsedGlyphs
  alias Mudbrick.OpenType
  alias Mudbrick.Stream

  @spec apply(Document.t()) :: Document.t()
  def apply(%Document{subset_fonts: false} = doc), do: doc

  def apply(%Document{} = doc) do
    used = UsedGlyphs.collect(doc)

    for %{value: %Font{} = font} <- doc.objects, reduce: doc do
      doc -> subset_font(doc, font, Map.get(used, font.resource_identifier, MapSet.new()))
    end
  end

  defp subset_font(doc, font, glyphs) do
    doc
    |> update_object(font.descendant, &keep_widths(&1, glyphs))
    |> update_object(font.to_unicode, &%{&1 | glyphs: glyphs})
    |> keep_outlines(font, glyphs)
  end

  defp keep_outlines(doc, %Font{parsed: %OpenType{outlines: :truetype} = parsed} = font, glyphs) do
    file = font_file(doc, font)
    reduced = OpenType.Subset.truetype(parsed, glyphs)

    update_object(doc, file, fn _stream ->
      Stream.new(
        compress: doc.compress,
        data: reduced,
        additional_entries: %{Length1: byte_size(reduced)}
      )
    end)
  end

  defp keep_outlines(doc, _font, _glyphs), do: doc

  defp font_file(doc, font) do
    cid_font = Document.object_with_ref(doc, font.descendant.ref).value
    Document.object_with_ref(doc, cid_font.descriptor.ref).value.file
  end

  defp update_object(doc, %{ref: ref}, fun) do
    {doc, _object} = Document.update(doc, Document.object_with_ref(doc, ref), fun)
    doc
  end

  defp keep_widths(%Font.CIDFont{widths: widths} = cid_font, glyphs) do
    all_widths =
      if is_list(widths), do: widths |> Enum.with_index(&{&2, &1}) |> Map.new(), else: widths

    %{cid_font | widths: Map.take(all_widths, MapSet.to_list(glyphs))}
  end
end

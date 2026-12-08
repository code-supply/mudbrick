defmodule Mudbrick.Font.Subset do
  @moduledoc false

  # Cuts the font data in a document down to what the document actually draws.
  # Runs when the document is rendered, once all the text is known. Objects are
  # replaced in place, so object numbers stay as they were.
  #
  # Every font has its glyph widths and glyph-to-text mapping reduced. Fonts
  # with TrueType outlines also have their font file reduced and their name
  # tagged to say so; fonts with CFF outlines keep their whole file and name.

  alias Mudbrick.Document
  alias Mudbrick.Font
  alias Mudbrick.Font.UsedGlyphs
  alias Mudbrick.OpenType
  alias Mudbrick.Stream

  @spec apply(Document.t()) :: Document.t()
  def apply(%Document{subset_fonts: false} = doc), do: doc

  def apply(%Document{} = doc) do
    used = UsedGlyphs.collect(doc)

    for %{value: %Font{}} = font_object <- doc.objects, reduce: doc do
      doc ->
        glyphs = Map.get(used, font_object.value.resource_identifier, MapSet.new())
        subset_font(doc, font_object, glyphs)
    end
  end

  defp subset_font(doc, %{value: font} = font_object, glyphs) do
    doc
    |> update_object(font.descendant, &keep_widths(&1, glyphs))
    |> update_object(font.to_unicode, &%{&1 | glyphs: glyphs})
    |> keep_outlines(font_object, glyphs)
  end

  defp keep_outlines(
         doc,
         %{value: %Font{parsed: %OpenType{outlines: :truetype} = parsed}} = font_object,
         glyphs
       ) do
    font = font_object.value
    reduced = OpenType.Subset.truetype(parsed, glyphs)
    cid_font = Document.object_with_ref(doc, font.descendant.ref).value
    descriptor = Document.object_with_ref(doc, cid_font.descriptor.ref).value
    tagged_name = tagged_name(font.name, glyphs)

    doc
    |> update_object(descriptor.file, fn _stream ->
      Stream.new(
        compress: doc.compress,
        data: reduced,
        additional_entries: %{Length1: byte_size(reduced)}
      )
    end)
    |> update_object(font_object, &%{&1 | name: tagged_name})
    |> update_object(font.descendant, &%{&1 | font_name: tagged_name})
    |> update_object(cid_font.descriptor, &%{&1 | font_name: tagged_name})
  end

  defp keep_outlines(doc, _font_object, _glyphs), do: doc

  # The PDF standard asks for the name of a reduced font to start with six
  # capital letters and a plus, so that two different reductions of the same
  # font can't be mistaken for each other.
  defp tagged_name(name, glyphs) do
    <<letters::binary-size(6), _::binary>> =
      :erlang.md5(:erlang.term_to_binary({name, glyphs |> MapSet.to_list() |> Enum.sort()}))

    tag = for <<byte <- letters>>, into: "", do: <<?A + rem(byte, 26)>>

    :"#{tag}+#{name}"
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

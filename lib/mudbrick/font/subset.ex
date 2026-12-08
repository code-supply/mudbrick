defmodule Mudbrick.Font.Subset do
  @moduledoc false

  # Cuts the font data in a document down to what the document actually draws.
  # Runs when the document is rendered, once all the text is known. Objects are
  # replaced in place, so object numbers stay as they were.
  #
  # Every font has its glyph widths and glyph-to-text mapping reduced. Its font
  # file is reduced too, and its name tagged to say so, unless the outlines are
  # of a kind that can't be safely reduced, in which case it keeps its whole
  # file and its name.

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

  # Reduces the font file and says so in the font's name. A font whose
  # outlines can't be safely reduced is left whole, and keeps its name.
  defp keep_outlines(doc, %{value: %Font{parsed: parsed} = font} = font_object, glyphs) do
    case reduce(parsed, glyphs) do
      {:ok, reduced} ->
        cid_font = Document.object_with_ref(doc, font.descendant.ref).value
        descriptor = Document.object_with_ref(doc, cid_font.descriptor.ref).value
        tagged_name = tagged_name(font.name, glyphs)

        doc
        |> update_object(descriptor.file, &replace_data(&1, reduced, doc.compress))
        |> update_object(font_object, &%{&1 | name: tagged_name})
        |> update_object(font.descendant, &%{&1 | font_name: tagged_name})
        |> update_object(cid_font.descriptor, &%{&1 | font_name: tagged_name})

      :error ->
        doc
    end
  end

  defp reduce(%OpenType{outlines: :truetype} = parsed, glyphs),
    do: {:ok, OpenType.Subset.truetype(parsed, glyphs)}

  defp reduce(%OpenType{outlines: :cff} = parsed, glyphs) do
    case OpenType.Subset.cff(parsed, glyphs) do
      {:ok, reduced} -> {:ok, reduced}
      {:error, _reason} -> :error
    end
  end

  defp reduce(_parsed, _glyphs), do: :error

  # Whatever else the stream says about the font file stays as it was.
  defp replace_data(%Stream{additional_entries: entries}, data, compress) do
    Stream.new(
      compress: compress,
      data: data,
      additional_entries: Map.put(entries, :Length1, byte_size(data))
    )
  end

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

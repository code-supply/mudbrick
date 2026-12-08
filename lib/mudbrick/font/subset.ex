defmodule Mudbrick.Font.Subset do
  @moduledoc false

  # Cuts the font data in a document down to what the document actually draws.
  # Runs when the document is rendered, once all the text is known. Objects are
  # replaced in place, so object numbers stay as they were.

  alias Mudbrick.Document
  alias Mudbrick.Font
  alias Mudbrick.Font.UsedGlyphs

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

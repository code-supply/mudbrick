defmodule Mudbrick.Font.UsedGlyphs do
  @moduledoc false

  # Finds which glyphs each font actually draws in a document, so that a font
  # can later be cut down to just those glyphs. The result maps a font's
  # resource identifier to a set of glyph IDs.

  alias Mudbrick.ContentStream
  alias Mudbrick.ContentStream.{Tf, TJ}
  alias Mudbrick.Document

  @spec collect(Document.t()) :: %{atom() => MapSet.t(non_neg_integer())}
  def collect(%Document{objects: objects}) do
    for %{value: %ContentStream{} = content_stream} <- objects, reduce: %{} do
      used -> collect_stream(content_stream, used)
    end
  end

  defp collect_stream(content_stream, used) do
    {used, _current_font} =
      content_stream.operations
      |> Enum.reverse()
      |> Enum.reduce({used, nil}, fn
        %Tf{font_identifier: font_identifier}, {used, _current_font} ->
          {used, font_identifier}

        %TJ{kerned_text: kerned_text}, {used, current_font} ->
          {add_glyphs(used, current_font, kerned_text), current_font}

        _operation, acc ->
          acc
      end)

    used
  end

  defp add_glyphs(used, font_identifier, kerned_text) do
    glyphs = for item <- kerned_text, into: MapSet.new(), do: glyph_id(item)

    Map.update(used, font_identifier, glyphs, &MapSet.union(&1, glyphs))
  end

  defp glyph_id({hex_glyph, _kerning}), do: glyph_id(hex_glyph)
  defp glyph_id(hex_glyph), do: String.to_integer(hex_glyph, 16)
end

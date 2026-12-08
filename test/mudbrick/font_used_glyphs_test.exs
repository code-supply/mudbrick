defmodule Mudbrick.FontUsedGlyphsTest do
  use ExUnit.Case, async: true

  import Mudbrick
  import Mudbrick.TestHelper

  alias Mudbrick.Font.UsedGlyphs
  alias Mudbrick.OpenType

  defp glyph_ids(font_data, text) do
    parsed = OpenType.parse(font_data)
    for {gid, _kerning} <- OpenType.shape(parsed, text), into: MapSet.new(), do: gid
  end

  test "a document with no text uses no glyphs" do
    {doc, _} = new(fonts: %{dejavu: dejavu_sans()}) |> page(size: {100, 100})

    assert UsedGlyphs.collect(doc) == %{}
  end

  test "collects the glyphs a font was asked to draw" do
    {doc, _} =
      new(fonts: %{dejavu: dejavu_sans()})
      |> page(size: {100, 100})
      |> text("Hello", font_size: 10, position: {0, 0})

    assert UsedGlyphs.collect(doc) == %{F1: glyph_ids(dejavu_sans(), "Hello")}
  end

  test "a glyph drawn many times is only collected once" do
    {doc, _} =
      new(fonts: %{dejavu: dejavu_sans()})
      |> page(size: {100, 100})
      |> text("aaaa", font_size: 10, position: {0, 0})

    assert UsedGlyphs.collect(doc) == %{F1: glyph_ids(dejavu_sans(), "a")}
  end

  test "keeps each font's glyphs separate" do
    {doc, _} =
      new(fonts: %{dejavu: dejavu_sans(), bodoni: bodoni_regular()})
      |> page(size: {100, 100})
      |> text("ab", font: :dejavu, font_size: 10, position: {0, 0})
      |> text("xy", font: :bodoni, font_size: 10, position: {0, 20})

    assert UsedGlyphs.collect(doc) == %{
             F1: glyph_ids(bodoni_regular(), "xy"),
             F2: glyph_ids(dejavu_sans(), "ab")
           }
  end

  test "collects glyphs from text spread across pages and styled parts" do
    {doc, _} =
      new(fonts: %{dejavu: dejavu_sans()})
      |> page(size: {100, 100})
      |> text(["ab", {"cd", colour: {1, 0, 0}}], font_size: 10, position: {0, 0})
      |> page(size: {100, 100})
      |> text("ef", font_size: 10, position: {0, 0})

    assert UsedGlyphs.collect(doc) == %{F1: glyph_ids(dejavu_sans(), "abcdef")}
  end
end

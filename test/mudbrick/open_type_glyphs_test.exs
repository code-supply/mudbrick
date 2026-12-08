defmodule Mudbrick.OpenTypeGlyphsTest do
  use ExUnit.Case, async: true

  import Mudbrick.TestHelper

  alias Mudbrick.OpenType

  setup do
    {:ok, font: OpenType.parse(dejavu_sans())}
  end

  test "reads the outline data of a glyph", %{font: font} do
    data = OpenType.glyph_data(font, OpenType.glyph_id(font, ?H))

    assert <<1::signed-16, _bounds::binary-size(8), _outline::binary>> = data
  end

  test "a glyph with no outline has no data", %{font: font} do
    assert OpenType.glyph_data(font, OpenType.glyph_id(font, ?\s)) == <<>>
  end

  test "a glyph id beyond the end of the font has no data", %{font: font} do
    assert OpenType.glyph_data(font, 1_000_000) == <<>>
  end

  test "simple glyphs are not built from other glyphs", %{font: font} do
    assert OpenType.glyph_components(font, OpenType.glyph_id(font, ?H)) == []
  end

  test "accented glyphs are built from the glyphs of their parts", %{font: font} do
    components = OpenType.glyph_components(font, OpenType.glyph_id(font, ?é))

    assert length(components) == 2
    assert OpenType.glyph_id(font, ?e) in components

    for component <- components do
      assert OpenType.glyph_data(font, component) != <<>>
    end
  end

  test "fonts with CFF outlines have no TrueType glyph data" do
    font = OpenType.parse(libertinus_serif_regular())

    assert OpenType.glyph_data(font, OpenType.glyph_id(font, ?H)) == <<>>
    assert OpenType.glyph_components(font, OpenType.glyph_id(font, ?H)) == []
  end
end

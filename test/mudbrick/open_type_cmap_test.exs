defmodule Mudbrick.OpenTypeCMapTest do
  use ExUnit.Case, async: true

  import Mudbrick.TestHelper

  alias Mudbrick.OpenType

  setup do
    {:ok, font: OpenType.parse(libertinus_serif_regular())}
  end

  test "maps characters to glyphs", %{font: font} do
    assert OpenType.glyph_id(font, ?A) == 34
    assert OpenType.glyph_id(font, ?.) == 15
  end

  test "maps unsupported characters to the missing glyph", %{font: font} do
    assert OpenType.glyph_id(font, 0x1F600) == 0
  end

  test "maps glyphs back to characters for text extraction", %{font: font} do
    assert OpenType.codepoints(font)[34] == [?A]
    assert OpenType.codepoints(font)[15] == [?.]
  end
end

defmodule Mudbrick.OpenTypeCMapTest do
  use ExUnit.Case, async: true

  import Mudbrick.TestHelper

  alias Mudbrick.OpenType

  setup do
    {:ok, font: OpenType.parse(source_sans_regular())}
  end

  test "maps characters to glyphs", %{font: font} do
    assert OpenType.glyph_id(font, ?A) == 2
    assert OpenType.glyph_id(font, ?.) == 1387
  end

  test "maps unsupported characters to the missing glyph", %{font: font} do
    assert OpenType.glyph_id(font, 0x1F600) == 0
  end

  test "maps glyphs back to characters for text extraction", %{font: font} do
    assert OpenType.codepoints(font)[2] == [?A]
    assert OpenType.codepoints(font)[1387] == [?.]
  end
end

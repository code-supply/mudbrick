defmodule Mudbrick.OpenTypeTest do
  use ExUnit.Case, async: true

  import Mudbrick.TestHelper

  alias Mudbrick.OpenType

  # Expected values are HarfBuzz 14.5.1 `hb-shape` output for Libertinus Serif
  # Regular (1000 units per em): {glyph id, x advance after kerning}.
  @harfbuzz [
    {"does not kern a full stop after a capital A", "A.", [{34, 695}, {15, 220}]},
    {"does not kern a full stop after a digit", "3.", [{20, 465}, {15, 220}]},
    {"kerns a full stop after a lower-case r", "r.", [{83, 313}, {15, 220}]},
    {"kerns a full stop after a capital T", "T.", [{53, 534}, {15, 220}]},
    {"kerns two capitals that nest together", "AV", [{34, 583}, {55, 652}]},
    {"does not kern a capital before a lower-case letter", "Dr", [{37, 701}, {83, 372}]}
  ]

  test "recognises PostScript-flavoured fonts as having CFF outlines" do
    assert OpenType.parse(libertinus_serif_regular()).outlines == :cff
  end

  test "recognises TrueType-flavoured fonts as having glyf outlines" do
    assert OpenType.parse(dejavu_sans()).outlines == :truetype
  end

  for {description, text, expected} <- @harfbuzz do
    test "laying out text #{description}" do
      font = OpenType.parse(libertinus_serif_regular())

      assert OpenType.layout(font, unquote(text)) == unquote(Macro.escape(expected))
    end
  end
end

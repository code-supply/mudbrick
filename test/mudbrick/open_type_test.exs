defmodule Mudbrick.OpenTypeTest do
  use ExUnit.Case, async: true

  import Mudbrick.TestHelper

  alias Mudbrick.OpenType

  # Expected values are HarfBuzz 14.5.1 `hb-shape` output for Source Sans 3
  # Regular (1000 units per em): {glyph id, x advance after kerning}.
  @harfbuzz [
    {"does not kern a full stop after a capital A", "A.", [{2, 544}, {1387, 249}]},
    {"does not kern a full stop after a digit", "3.", [{1336, 497}, {1387, 249}]},
    {"kerns a full stop after a lower-case r", "r.", [{45, 290}, {1387, 249}]},
    {"kerns a full stop after a capital T", "T.", [{21, 430}, {1387, 249}]},
    {"kerns two capitals that nest together", "AV", [{2, 530}, {23, 515}]},
    {"does not kern a capital before a lower-case letter", "Dr", [{5, 615}, {45, 347}]}
  ]

  for {description, text, expected} <- @harfbuzz do
    test "laying out text #{description}" do
      font = OpenType.parse(source_sans_regular())

      assert OpenType.layout(font, unquote(text)) == unquote(Macro.escape(expected))
    end
  end
end

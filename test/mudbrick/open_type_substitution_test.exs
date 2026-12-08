defmodule Mudbrick.OpenTypeSubstitutionTest do
  use ExUnit.Case, async: true

  import Mudbrick.TestHelper

  alias Mudbrick.OpenType

  setup do
    {:ok, font: OpenType.parse(source_sans_regular())}
  end

  # Expected values are HarfBuzz 14.5.1 `hb-shape` output for Source Sans 3 Regular.
  test "replaces letter sequences with ligature glyphs", %{font: font} do
    assert OpenType.layout(font, "Software") == [
             {20, 534},
             {42, 542},
             {690, 594},
             {50, 709},
             {28, 504},
             {45, 337},
             {32, 496}
           ]
  end

  test "knows which characters a ligature glyph stands for", %{font: font} do
    assert OpenType.codepoints(font)[690] == [?f, ?t]
  end
end

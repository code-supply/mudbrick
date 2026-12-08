defmodule Mudbrick.OpenTypeSubstitutionTest do
  use ExUnit.Case, async: true

  import Mudbrick.TestHelper

  alias Mudbrick.OpenType

  setup do
    {:ok, font: OpenType.parse(libertinus_serif_regular())}
  end

  # Expected values are HarfBuzz 14.5.1 `hb-shape` output for Libertinus Serif Regular.
  test "replaces letter sequences with ligature glyphs", %{font: font} do
    assert OpenType.layout(font, "Software") == [
             {52, 485},
             {80, 504},
             {2435, 596},
             {88, 747},
             {66, 457},
             {83, 364},
             {70, 447}
           ]
  end

  test "knows which characters a ligature glyph stands for", %{font: font} do
    assert OpenType.codepoints(font)[2435] == [?f, ?t]
  end
end

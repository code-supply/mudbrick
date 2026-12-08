defmodule Mudbrick.OpenTypeMetricsTest do
  use ExUnit.Case, async: true

  import Mudbrick.TestHelper

  alias Mudbrick.OpenType

  setup do
    {:ok, font: OpenType.parse(source_sans_regular())}
  end

  test "reads the PostScript name", %{font: font} do
    assert font.name == "SourceSans3-Regular"
  end

  test "reads the design metrics", %{font: font} do
    assert %{
             units_per_em: 1000,
             bbox: [-614, -295, 2159, 958],
             ascent: 1000,
             descent: -326,
             cap_height: 660,
             stem_v: 87,
             italic_angle: +0.0,
             flags: 4
           } = font
  end

  test "reads a width for every glyph", %{font: font} do
    assert length(font.glyph_widths) == 2478
    assert Enum.take(font.glyph_widths, 3) == [653, 200, 544]
    assert font.default_width == 653
  end
end

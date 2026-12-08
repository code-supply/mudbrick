defmodule Mudbrick.OpenTypeMetricsTest do
  use ExUnit.Case, async: true

  import Bitwise

  @flag_serif 0b0010

  import Mudbrick.TestHelper

  alias Mudbrick.OpenType

  setup do
    {:ok, font: OpenType.parse(libertinus_serif_regular())}
  end

  test "reads the PostScript name", %{font: font} do
    assert font.name == "LibertinusSerif-Regular"
  end

  test "reads the design metrics", %{font: font} do
    assert %{
             units_per_em: 1000,
             bbox: [-6275, -256, 6171, 1125],
             ascent: 894,
             descent: -246,
             cap_height: 658,
             stem_v: 87,
             italic_angle: +0.0,
             flags: 6
           } = font
  end

  test "reads a width for every glyph", %{font: font} do
    assert length(font.glyph_widths) == 2793
    assert Enum.take(font.glyph_widths, 3) == [500, 250, 288]
    assert font.default_width == 500
  end

  describe "a font whose design grid is not 1000 units per em" do
    # DejaVu Sans is designed on a 2048 unit grid. Expected values are the raw
    # font units (651, 1540, 1556, -492, 1229, -131) times 1000 / 2048, rounded.
    setup do
      {:ok, font: OpenType.parse(dejavu_sans())}
    end

    test "reports glyph widths in thousandths of an em", %{font: font} do
      assert OpenType.glyph_width(font, OpenType.glyph_id(font, ?\s)) == 318
      assert OpenType.glyph_width(font, OpenType.glyph_id(font, ?H)) == 752
    end

    test "reports the default width in thousandths of an em", %{font: font} do
      assert font.default_width == 600
    end

    test "reports ascent and descent in thousandths of an em", %{font: font} do
      assert font.ascent == 760
      assert font.descent == -240
    end

    test "reports the bounding box in thousandths of an em", %{font: font} do
      assert font.bbox == [-1021, -463, 1793, 1232]
    end

    test "reports cap height in thousandths of an em", %{font: font} do
      assert font.cap_height == 700
    end

    test "reports kerning in thousandths of an em", %{font: font} do
      assert [{_, -64}, {_, 0}] = OpenType.shape(font, "AV")
    end
  end

  describe "font descriptor flags" do
    test "flags a serif font as serif" do
      assert (OpenType.parse(libertinus_serif_regular()).flags &&& @flag_serif) == @flag_serif
    end

    for {name, class, subclass, serif?} <- [
          {"the last serif class", 7, 0, true},
          {"the first sans serif class", 8, 0, false},
          {"no classification, whatever the subclass", 0, 0xFF, false}
        ] do
      test "#{name} #{if serif?, do: "is", else: "is not"} flagged as serif" do
        font = with_family_class(libertinus_serif_regular(), unquote(class), unquote(subclass))

        assert (OpenType.parse(font).flags &&& @flag_serif) == @flag_serif == unquote(serif?)
      end
    end

    # The family class is the first two bytes after offset 30 of the OS/2 table:
    # class in the high byte, subclass in the low byte.
    defp with_family_class(<<_::32, num_tables::16, _::48, rest::binary>> = font, class, subclass) do
      [os2_offset] =
        for <<tag::binary-4, _checksum::32, offset::32,
              _length::32 <-
                binary_part(rest, 0, num_tables * 16)>>,
            tag == "OS/2",
            do: offset

      prefix = os2_offset + 30
      <<before::binary-size(^prefix), _::16, after_class::binary>> = font
      <<before::binary, class::8, subclass::8, after_class::binary>>
    end
  end
end

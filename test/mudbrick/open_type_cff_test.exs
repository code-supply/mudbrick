defmodule Mudbrick.OpenTypeCFFTest do
  use ExUnit.Case, async: true

  import Mudbrick.TestHelper

  alias Mudbrick.OpenType
  alias Mudbrick.OpenType.CFF

  @fonts [
    libertinus: &__MODULE__.libertinus/0,
    bodoni_regular: &__MODULE__.bodoni_regular/0,
    bodoni_bold: &__MODULE__.bodoni_bold/0,
    franklin: &__MODULE__.franklin_regular/0
  ]

  def libertinus, do: libertinus_serif_regular()
  def bodoni_regular, do: Mudbrick.TestHelper.bodoni_regular()
  def bodoni_bold, do: Mudbrick.TestHelper.bodoni_bold()
  def franklin_regular, do: Mudbrick.TestHelper.franklin_regular()

  defp cff_of(font_data) do
    font = OpenType.parse(font_data)
    {font, OpenType.table(font, "CFF ")}
  end

  defp glyph_count(font) do
    <<_version::32, count::16, _::binary>> = OpenType.table(font, "maxp")
    count
  end

  describe "reading a CFF table" do
    for {name, font_fun} <- @fonts do
      test "finds an outline program for every glyph in #{name}" do
        {font, table} = cff_of(unquote(font_fun).())

        assert {:ok, cff} = CFF.parse(table)
        assert length(cff.charstrings) == glyph_count(font)
        assert Enum.all?(cff.charstrings, &is_binary/1)
      end

      test "finds the subroutines in #{name}" do
        {_font, table} = cff_of(unquote(font_fun).())

        assert {:ok, cff} = CFF.parse(table)
        assert Enum.all?(cff.global_subrs ++ cff.local_subrs, &is_binary/1)
        assert length(cff.global_subrs) + length(cff.local_subrs) > 0
      end
    end

    test "the missing-glyph outline program ends the glyph" do
      {_font, table} = cff_of(libertinus_serif_regular())
      {:ok, cff} = CFF.parse(table)

      # Type 2 charstrings finish with endchar (14), or return (11) into one.
      assert :binary.last(hd(cff.charstrings)) in [14, 11]
    end

    test "refuses fonts that are not a CFF table" do
      assert {:error, _reason} = CFF.parse(<<1, 2, 3>>)
    end
  end

  describe "INDEX structures" do
    test "an empty one is just a zero count" do
      assert CFF.index([]) == <<0, 0>>
    end

    test "round trip whatever they hold" do
      items = [<<>>, <<1>>, <<2, 3, 4>>, :binary.copy(<<7>>, 300)]

      encoded = CFF.index(items)

      assert {^items, end_offset} = CFF.read_index(encoded, 0)
      assert end_offset == byte_size(encoded)
    end

    test "use a wider offset size when the data is big" do
      items = [:binary.copy(<<1>>, 70_000)]
      <<_count::16, offset_size, _::binary>> = CFF.index(items)

      assert offset_size == 3
      assert {^items, _end} = CFF.read_index(CFF.index(items), 0)
    end
  end
end

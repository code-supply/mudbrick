defmodule Mudbrick.FontSubsettingTest do
  use ExUnit.Case, async: true

  import Mudbrick
  import Mudbrick.TestHelper

  alias Mudbrick.OpenType

  defp rendered(text, opts) do
    {doc, _} =
      new(Keyword.merge([fonts: %{dejavu: dejavu_sans()}], opts))
      |> page(size: {100, 100})
      |> text(text, font_size: 10, position: {0, 0})

    doc |> render() |> IO.iodata_to_binary()
  end

  defp gid(char), do: dejavu() |> OpenType.glyph_id(char)
  defp width(char), do: dejavu() |> OpenType.glyph_width(gid(char))
  defp dejavu, do: OpenType.parse(dejavu_sans())

  describe "without the option" do
    test "maps every glyph in the font back to text" do
      refute rendered("Hi", []) =~ "\n2 beginbfchar"
    end

    test "describes the width of every glyph in the font" do
      assert rendered("Hi", []) =~ "/W [0 ["
    end
  end

  describe "with the option" do
    test "maps only the glyphs that were drawn back to text" do
      output = rendered("Hi", subset_fonts: true)

      assert output =~ "\n2 beginbfchar"
      assert output =~ "<#{Mudbrick.to_hex(gid(?H))}> <0048>"
      assert output =~ "<#{Mudbrick.to_hex(gid(?i))}> <0069>"
    end

    test "describes the width of only the glyphs that were drawn" do
      output = rendered("Hz", subset_fonts: true)

      assert output =~ "/W [#{gid(?H)} [#{width(?H)}] #{gid(?z)} [#{width(?z)}]]"
    end

    test "groups glyphs with neighbouring ids into one run of widths" do
      output = rendered("ab", subset_fonts: true)

      assert gid(?b) == gid(?a) + 1
      assert output =~ "/W [#{gid(?a)} [#{width(?a)} #{width(?b)}]]"
    end

    test "a registered font that draws nothing keeps no glyph descriptions" do
      {doc, _} =
        new(fonts: %{dejavu: dejavu_sans()}, subset_fonts: true) |> page(size: {100, 100})

      output = doc |> render() |> IO.iodata_to_binary()

      assert output =~ "\n0 beginbfchar"
      assert output =~ "/W []"
    end
  end
end

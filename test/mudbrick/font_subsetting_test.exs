defmodule Mudbrick.FontSubsettingTest do
  use ExUnit.Case, async: true

  import Mudbrick
  import Mudbrick.TestHelper

  alias Mudbrick.Font.Subset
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

  # The document as it is just before rendering, after fonts have been reduced.
  defp subsetted(fonts, writes) do
    context = new(fonts: fonts, subset_fonts: true) |> page(size: {100, 100})

    {doc, _} =
      Enum.reduce(writes, context, fn {text, font}, context ->
        text(context, text, font: font, font_size: 10, position: {0, 0})
      end)

    Subset.apply(doc)
  end

  defp embedded_font_files(doc) do
    for %{value: %Mudbrick.Stream{additional_entries: %{Length1: length1}} = stream} <-
          doc.objects do
      {length1, IO.iodata_to_binary(stream.data)}
    end
  end

  describe "with the option and a font with TrueType outlines" do
    test "embeds only the outlines of the glyphs that were drawn" do
      doc = subsetted(%{dejavu: dejavu_sans()}, [{"Hello", :dejavu}])
      [{_length1, file}] = embedded_font_files(doc)

      original = dejavu()
      reduced = OpenType.parse(file)

      for char <- ~c"Helo" do
        gid = OpenType.glyph_id(original, char)
        assert OpenType.glyph_data(reduced, gid) == OpenType.glyph_data(original, gid)
      end

      assert OpenType.glyph_data(reduced, OpenType.glyph_id(original, ?z)) == <<>>
      assert byte_size(file) * 10 < byte_size(dejavu_sans())
    end

    test "records the size of the reduced font file" do
      doc = subsetted(%{dejavu: dejavu_sans()}, [{"Hello", :dejavu}])
      [{length1, file}] = embedded_font_files(doc)

      assert length1 == byte_size(file)
    end

    test "a font that draws nothing keeps only its missing-glyph outline" do
      doc = subsetted(%{dejavu: dejavu_sans()}, [])
      [{_length1, file}] = embedded_font_files(doc)

      reduced = OpenType.parse(file)
      original = dejavu()

      assert OpenType.glyph_data(reduced, 0) == OpenType.glyph_data(original, 0)
      assert OpenType.glyph_data(reduced, OpenType.glyph_id(original, ?H)) == <<>>
    end
  end

  describe "the name of a reduced font" do
    defp tagged_names(fonts, text) do
      output = rendered_with(fonts, text)
      Regex.scan(~r"/(?:BaseFont|FontName) /([A-Z]{6})\+(\S+)", output, capture: :all_but_first)
    end

    test "is prefixed with six capital letters, as the PDF standard asks" do
      names = tagged_names(%{dejavu: dejavu_sans()}, "Hello")

      # The Type0 font, the CID font and the font descriptor.
      assert [[tag, "DejaVuSans"], [tag, "DejaVuSans"], [tag, "DejaVuSans"]] = names
    end

    test "is the same every time for the same glyphs" do
      names = tagged_names(%{dejavu: dejavu_sans()}, "Hello")

      assert names != []
      assert names == tagged_names(%{dejavu: dejavu_sans()}, "Hello")
    end

    test "differs when different glyphs are kept" do
      refute tagged_names(%{dejavu: dejavu_sans()}, "Hello") ==
               tagged_names(%{dejavu: dejavu_sans()}, "Goodbye")
    end

    test "is untouched when the font was not reduced" do
      assert tagged_names(%{bodoni: bodoni_regular()}, "Hello") == []

      assert rendered_with(%{bodoni: bodoni_regular()}, "Hello") =~
               "/BaseFont /LibreBodoni-Regular"
    end

    test "is untouched without the option" do
      output = rendered("Hello", [])

      assert output =~ "/BaseFont /DejaVuSans"
      refute output =~ ~r"/[A-Z]{6}\+DejaVuSans"
    end
  end

  describe "with the option and a font with CFF outlines" do
    test "keeps the whole font" do
      doc = subsetted(%{bodoni: bodoni_regular()}, [{"Hello", :bodoni}])

      assert [{_length1, file}] = embedded_font_files(doc)
      assert file == bodoni_regular()
    end

    test "still describes only the glyphs that were drawn" do
      output = rendered_with(%{bodoni: bodoni_regular()}, "Hi")

      assert output =~ "\n2 beginbfchar"
    end

    test "does not stop a TrueType font in the same document being reduced" do
      doc =
        subsetted(
          %{bodoni: bodoni_regular(), dejavu: dejavu_sans()},
          [{"Hello", :bodoni}, {"Hello", :dejavu}]
        )

      files = embedded_font_files(doc) |> Enum.map(&elem(&1, 1))

      assert bodoni_regular() in files
      assert Enum.any?(files, &(byte_size(&1) * 10 < byte_size(dejavu_sans())))
    end
  end

  defp rendered_with(fonts, text) do
    {doc, _} =
      new(fonts: fonts, subset_fonts: true)
      |> page(size: {100, 100})
      |> text(text, font_size: 10, position: {0, 0})

    doc |> render() |> IO.iodata_to_binary()
  end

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

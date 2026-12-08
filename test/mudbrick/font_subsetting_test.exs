defmodule Mudbrick.FontSubsettingTest do
  use ExUnit.Case, async: true

  import Mudbrick
  import Mudbrick.TestHelper

  alias Mudbrick.Font.Subset
  alias Mudbrick.OpenType
  alias Mudbrick.OpenType.CFF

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

    test "is tagged for fonts with CFF outlines too" do
      assert [
               [tag, "LibreBodoni-Regular"],
               [tag, "LibreBodoni-Regular"],
               [tag, "LibreBodoni-Regular"]
             ] =
               tagged_names(%{bodoni: bodoni_regular()}, "Hello")
    end

    test "is untouched when the font could not be reduced" do
      fonts = %{bodoni: with_unreadable_cff(bodoni_regular())}

      assert tagged_names(fonts, "Hello") == []
      assert rendered_with(fonts, "Hello") =~ "/BaseFont /LibreBodoni-Regular"
    end

    test "is untouched without the option" do
      output = rendered("Hello", [])

      assert output =~ "/BaseFont /DejaVuSans"
      refute output =~ ~r"/[A-Z]{6}\+DejaVuSans"
    end
  end

  # A copy of the font whose CFF table can't be read, as if its outlines were
  # of a kind that is not safe to reduce. Everything else about it still works.
  defp with_unreadable_cff(font_data) do
    {offset, _length} = OpenType.parse(font_data).tables["CFF "]
    <<before::binary-size(^offset), _major_version, rest::binary>> = font_data

    <<before::binary, 9, rest::binary>>
  end

  describe "with the option and a font with CFF outlines" do
    test "embeds only the outlines of the glyphs that were drawn" do
      doc = subsetted(%{bodoni: bodoni_regular()}, [{"Hello", :bodoni}])
      [{_length1, file}] = embedded_font_files(doc)

      original = OpenType.parse(bodoni_regular())
      reduced = OpenType.parse(file)
      {:ok, original_cff} = CFF.parse(OpenType.table(original, "CFF "))
      {:ok, reduced_cff} = CFF.parse(OpenType.table(reduced, "CFF "))

      assert reduced.outlines == :cff

      for char <- ~c"Helo" do
        gid = OpenType.glyph_id(original, char)
        assert Enum.at(reduced_cff.charstrings, gid) == Enum.at(original_cff.charstrings, gid)
      end

      other = OpenType.glyph_id(original, ?z)
      assert Enum.at(reduced_cff.charstrings, other) == <<14>>
      assert byte_size(file) * 2 < byte_size(bodoni_regular())
    end

    test "records the size of the reduced font file" do
      doc = subsetted(%{bodoni: bodoni_regular()}, [{"Hello", :bodoni}])
      [{length1, file}] = embedded_font_files(doc)

      assert length1 == byte_size(file)
    end

    test "keeps the whole font when it could not be reduced" do
      font = with_unreadable_cff(bodoni_regular())
      doc = subsetted(%{bodoni: font}, [{"Hello", :bodoni}])

      assert [{_length1, ^font}] = embedded_font_files(doc)
    end

    test "still describes only the glyphs that were drawn" do
      output = rendered_with(%{bodoni: bodoni_regular()}, "Hi")

      assert output =~ "\n2 beginbfchar"
    end

    test "reduces every font in the document, whatever kind of outlines it has" do
      doc =
        subsetted(
          %{bodoni: bodoni_regular(), dejavu: dejavu_sans()},
          [{"Hello", :bodoni}, {"Hello", :dejavu}]
        )

      for {_length1, file} <- embedded_font_files(doc) do
        assert byte_size(file) * 2 < byte_size(bodoni_regular()) or
                 byte_size(file) * 10 < byte_size(dejavu_sans())
      end

      refute bodoni_regular() in Enum.map(embedded_font_files(doc), &elem(&1, 1))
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

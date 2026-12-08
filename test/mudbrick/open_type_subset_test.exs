defmodule Mudbrick.OpenTypeSubsetTest do
  use ExUnit.Case, async: true

  import Bitwise
  import Mudbrick.TestHelper

  alias Mudbrick.OpenType
  alias Mudbrick.OpenType.CFF
  alias Mudbrick.OpenType.Subset

  @whole_file_checksum 0xB1B0AFBA

  setup do
    original = OpenType.parse(dejavu_sans())

    {:ok, original: original}
  end

  defp gids(font, text) do
    for char <- String.to_charlist(text), into: MapSet.new(), do: OpenType.glyph_id(font, char)
  end

  defp subset(font, text), do: Subset.truetype(font, gids(font, text))

  defp checksum(data) do
    padding_bits = rem(4 - rem(byte_size(data), 4), 4) * 8
    padded = <<data::binary, 0::size(padding_bits)>>

    for <<word::32 <- padded>>, reduce: 0 do
      sum -> sum + word &&& 0xFFFFFFFF
    end
  end

  defp directory(<<_version::32, count::16, _search::48, rest::binary>> = font_data) do
    for <<(<<tag::binary-size(4), sum::32, offset::32, length::32>> <-
             binary_part(rest, 0, count * 16))>> do
      {tag, sum, binary_part(font_data, offset, length)}
    end
  end

  test "keeps the outlines of the glyphs asked for", %{original: original} do
    reduced = OpenType.parse(subset(original, "Hello"))

    for gid <- gids(original, "Hello") do
      assert OpenType.glyph_data(reduced, gid) != <<>>
      assert OpenType.glyph_data(reduced, gid) == OpenType.glyph_data(original, gid)
    end
  end

  test "removes the outlines of glyphs that were not asked for", %{original: original} do
    reduced = OpenType.parse(subset(original, "Hello"))

    assert OpenType.glyph_data(reduced, OpenType.glyph_id(original, ?z)) == <<>>
    assert OpenType.glyph_data(reduced, OpenType.glyph_id(original, ?B)) == <<>>
  end

  test "always keeps the glyph shown for missing characters", %{original: original} do
    reduced = OpenType.parse(subset(original, "Hello"))

    assert OpenType.glyph_data(original, 0) != <<>>
    assert OpenType.glyph_data(reduced, 0) == OpenType.glyph_data(original, 0)
  end

  test "keeps the parts that accented glyphs are built from", %{original: original} do
    reduced = OpenType.parse(subset(original, "é"))
    accented = OpenType.glyph_id(original, ?é)
    components = OpenType.glyph_components(original, accented)

    assert components != []
    assert OpenType.glyph_components(reduced, accented) == components

    for component <- components do
      assert OpenType.glyph_data(reduced, component) != <<>>
      assert OpenType.glyph_data(reduced, component) == OpenType.glyph_data(original, component)
    end
  end

  test "keeps glyph ids and widths unchanged", %{original: original} do
    reduced = OpenType.parse(subset(original, "Hello"))

    assert reduced.units_per_em == original.units_per_em

    for gid <- gids(original, "Hello") do
      assert OpenType.glyph_width(reduced, gid) == OpenType.glyph_width(original, gid)
    end
  end

  test "keeps only the tables needed to draw glyphs", %{original: original} do
    tags = original |> subset("Hello") |> directory() |> Enum.map(&elem(&1, 0))

    for required <- ~w(head hhea maxp hmtx loca glyf), do: assert(required in tags)
    for unneeded <- ~w(GSUB GPOS cmap kern), do: refute(unneeded in tags)
  end

  test "is a small fraction of the size of the whole font", %{original: original} do
    assert byte_size(subset(original, "Hello")) * 10 < byte_size(dejavu_sans())
  end

  describe "dropping the glyphs after the last one that is kept" do
    defp glyph_count(font) do
      <<_version::32, count::16, _::binary>> = OpenType.table(font, "maxp")
      count
    end

    defp full_metrics(font) do
      <<_::binary-size(34), count::16, _::binary>> = OpenType.table(font, "hhea")
      count
    end

    test "leaves the font with no glyphs beyond the last one kept", %{original: original} do
      reduced = OpenType.parse(subset(original, "Hello"))

      assert glyph_count(reduced) == Enum.max(gids(original, "Hello")) + 1
      assert glyph_count(reduced) < glyph_count(original)
    end

    test "keeps one outline offset per glyph, plus the end", %{original: original} do
      reduced = OpenType.parse(subset(original, "Hello"))

      # Outlines this small use the short, two byte form of offsets.
      assert byte_size(OpenType.table(reduced, "loca")) == (glyph_count(reduced) + 1) * 2
    end

    test "keeps one set of horizontal metrics per glyph", %{original: original} do
      reduced = OpenType.parse(subset(original, "Hello"))

      assert full_metrics(reduced) == glyph_count(reduced)
      assert byte_size(OpenType.table(reduced, "hmtx")) == glyph_count(reduced) * 4
    end

    test "keeps the shared width of trailing glyphs when the last glyph is kept", %{
      original: original
    } do
      last = glyph_count(original) - 1
      reduced = OpenType.parse(Subset.truetype(original, MapSet.new([last])))

      # DejaVu Sans gives its last glyphs a side bearing but no width of their own.
      assert full_metrics(original) < glyph_count(original)
      assert glyph_count(reduced) == glyph_count(original)
      assert full_metrics(reduced) == full_metrics(original)
      assert OpenType.glyph_width(reduced, last) == OpenType.glyph_width(original, last)

      assert byte_size(OpenType.table(reduced, "hmtx")) ==
               byte_size(OpenType.table(original, "hmtx"))
    end

    test "is a very small font when only early glyphs are kept", %{original: original} do
      assert byte_size(subset(original, "Hello")) < 10_000
    end
  end

  describe "a font with CFF outlines" do
    setup do
      font = OpenType.parse(libertinus_serif_regular())
      text = "Hello, world"
      kept = gids(font, text)
      {:ok, data} = Subset.cff(font, kept)

      {:ok, cff_font: font, kept: kept, data: data, reduced: OpenType.parse(data)}
    end

    test "is still a font with CFF outlines", %{data: data, reduced: reduced} do
      assert <<"OTTO", _::binary>> = data
      assert reduced.outlines == :cff
    end

    test "keeps the outlines of the glyphs asked for", ctx do
      {:ok, original_cff} = CFF.parse(OpenType.table(ctx.cff_font, "CFF "))
      {:ok, reduced_cff} = CFF.parse(OpenType.table(ctx.reduced, "CFF "))

      for gid <- ctx.kept do
        assert Enum.at(reduced_cff.charstrings, gid) == Enum.at(original_cff.charstrings, gid)
      end
    end

    test "keeps glyph ids and widths unchanged", ctx do
      assert ctx.reduced.units_per_em == ctx.cff_font.units_per_em

      for gid <- ctx.kept do
        assert OpenType.glyph_width(ctx.reduced, gid) == OpenType.glyph_width(ctx.cff_font, gid)
      end
    end

    test "keeps only the tables needed to draw glyphs", %{data: data} do
      tags = data |> directory() |> Enum.map(&elem(&1, 0))

      for required <- ["CFF ", "head", "hhea", "hmtx", "maxp"], do: assert(required in tags)
      for unneeded <- ~w(GSUB GPOS GDEF cmap name post), do: refute(unneeded in tags)
    end

    test "is a small fraction of the size of the whole font", %{data: data} do
      assert byte_size(data) * 5 < byte_size(libertinus_serif_regular())
    end

    test "adds up to the magic number, with every table's checksum recorded", %{data: data} do
      assert checksum(data) == @whole_file_checksum

      for {tag, recorded, table} <- directory(data) do
        table = if tag == "head", do: put_adjustment(table, 0), else: table
        assert recorded == checksum(table), "wrong checksum for #{tag}"
      end
    end

    test "tables start on four byte boundaries", %{data: data} do
      <<_::32, count::16, _::48, rest::binary>> = data

      for <<(<<_tag::binary-size(4), _sum::32, offset::32, _length::32>> <-
               binary_part(rest, 0, count * 16))>> do
        assert rem(offset, 4) == 0
      end
    end
  end

  test "an empty request still produces a usable font", %{original: original} do
    reduced = OpenType.parse(Subset.truetype(original, MapSet.new()))

    assert OpenType.glyph_data(reduced, 0) == OpenType.glyph_data(original, 0)
  end

  describe "the font file's checksums" do
    test "every table's checksum is recorded in the directory", %{original: original} do
      for {tag, recorded, data} <- original |> subset("Hello") |> directory() do
        # The whole-file adjustment lives in the head table and is excluded from its checksum.
        data = if tag == "head", do: put_adjustment(data, 0), else: data

        assert recorded == checksum(data), "wrong checksum for #{tag}"
      end
    end

    test "the whole file adds up to the magic number", %{original: original} do
      assert original |> subset("Hello") |> checksum() == @whole_file_checksum
    end

    test "tables start on four byte boundaries", %{original: original} do
      <<_::32, count::16, _::48, rest::binary>> = subset(original, "Hello")

      for <<(<<_tag::binary-size(4), _sum::32, offset::32, _length::32>> <-
               binary_part(rest, 0, count * 16))>> do
        assert rem(offset, 4) == 0
      end
    end
  end

  defp put_adjustment(<<before::binary-size(8), _::32, rest::binary>>, value) do
    <<before::binary, value::32, rest::binary>>
  end
end

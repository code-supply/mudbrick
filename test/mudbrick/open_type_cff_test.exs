defmodule Mudbrick.OpenTypeCFFTest do
  use ExUnit.Case, async: true

  import Mudbrick.TestHelper

  alias Mudbrick.OpenType
  alias Mudbrick.OpenType.CFF
  alias Mudbrick.OpenType.CFF.Charstring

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

  describe "reducing a CFF table to some glyphs" do
    @endchar <<14>>
    @return <<11>>

    setup do
      font = OpenType.parse(libertinus_serif_regular())
      table = OpenType.table(font, "CFF ")
      {:ok, original} = CFF.parse(table)

      kept =
        font
        |> OpenType.shape("Hello, world")
        |> Enum.map(&elem(&1, 0))
        |> MapSet.new()
        |> MapSet.put(0)

      {:ok, reduced_table} = CFF.subset(table, kept)
      {:ok, reduced} = CFF.parse(reduced_table)

      {:ok,
       table: table,
       reduced_table: reduced_table,
       original: original,
       reduced: reduced,
       kept: kept}
    end

    defp used_subroutines(cff, kept) do
      for gid <- kept, reduce: {MapSet.new(), MapSet.new()} do
        {local, global} ->
          {:ok, {l, g}} =
            cff.charstrings
            |> Enum.at(gid)
            |> Charstring.subroutines(cff.local_subrs, cff.global_subrs)

          {MapSet.union(local, l), MapSet.union(global, g)}
      end
    end

    test "keeps the outline programs of the glyphs asked for", ctx do
      for gid <- ctx.kept do
        assert Enum.at(ctx.reduced.charstrings, gid) == Enum.at(ctx.original.charstrings, gid)
      end
    end

    test "keeps a slot for every glyph so glyph ids do not change", ctx do
      assert length(ctx.reduced.charstrings) == length(ctx.original.charstrings)
    end

    test "empties the outline programs of the other glyphs", ctx do
      others =
        for {charstring, gid} <- Enum.with_index(ctx.reduced.charstrings),
            not MapSet.member?(ctx.kept, gid),
            do: charstring

      assert others != []
      assert Enum.all?(others, &(&1 == @endchar))
    end

    test "keeps the subroutines the kept glyphs rely on", ctx do
      {local, global} = used_subroutines(ctx.original, ctx.kept)

      assert MapSet.size(local) + MapSet.size(global) > 0

      for index <- local do
        assert Enum.at(ctx.reduced.local_subrs, index) == Enum.at(ctx.original.local_subrs, index)
      end

      for index <- global do
        assert Enum.at(ctx.reduced.global_subrs, index) ==
                 Enum.at(ctx.original.global_subrs, index)
      end
    end

    test "empties the subroutines nothing relies on", ctx do
      {local, global} = used_subroutines(ctx.original, ctx.kept)

      unused_local =
        for {subr, index} <- Enum.with_index(ctx.reduced.local_subrs),
            not MapSet.member?(local, index),
            do: subr

      unused_global =
        for {subr, index} <- Enum.with_index(ctx.reduced.global_subrs),
            not MapSet.member?(global, index),
            do: subr

      assert length(ctx.reduced.local_subrs) == length(ctx.original.local_subrs)
      assert length(ctx.reduced.global_subrs) == length(ctx.original.global_subrs)
      assert Enum.all?(unused_local ++ unused_global, &(&1 == @return))
      assert length(unused_local) + length(unused_global) > 0
    end

    test "leaves everything else in the font as it was", ctx do
      assert ctx.reduced.names == ctx.original.names
      assert ctx.reduced.strings == ctx.original.strings
      assert ctx.reduced.charset == ctx.original.charset

      # Offsets move around, but every other setting is the same.
      settings = fn cff, offset_operators ->
        for {operator, operands, _} <- cff.top_dict,
            operator not in offset_operators,
            do: {operator, operands}
      end

      assert settings.(ctx.reduced, [15, 16, 17, 18]) == settings.(ctx.original, [15, 16, 17, 18])

      private = fn cff ->
        for {operator, operands, _} <- cff.private_dict, operator != 19, do: {operator, operands}
      end

      assert private.(ctx.reduced) == private.(ctx.original)
    end

    test "is a small fraction of the size of the whole table", ctx do
      # What remains is mostly glyph names in the string INDEX. They are kept
      # because the character set refers to them by position.
      assert byte_size(ctx.reduced_table) * 5 < byte_size(ctx.table)
    end

    test "can be reduced again to the same glyphs without changing", ctx do
      assert {:ok, again} = CFF.subset(ctx.reduced_table, ctx.kept)
      assert again == ctx.reduced_table
    end

    test "an empty request leaves only the missing-glyph outline", ctx do
      {:ok, bare} = CFF.subset(ctx.table, MapSet.new())
      {:ok, parsed} = CFF.parse(bare)

      assert hd(parsed.charstrings) == hd(ctx.original.charstrings)
      assert Enum.all?(tl(parsed.charstrings), &(&1 == @endchar))
    end

    test "refuses what it cannot read" do
      assert {:error, _reason} = CFF.subset(<<1, 2, 3>>, MapSet.new())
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

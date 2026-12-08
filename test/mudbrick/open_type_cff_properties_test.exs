defmodule Mudbrick.OpenTypeCFFPropertiesTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  import Bitwise
  import Mudbrick.TestHelper

  alias Mudbrick.OpenType
  alias Mudbrick.OpenType.CFF
  alias Mudbrick.OpenType.CFF.Charstring
  alias Mudbrick.OpenType.Subset

  @whole_file_checksum 0xB1B0AFBA
  # Raise this to hunt for rare failures, e.g. `PROPERTY_RUNS=1000 mix test`.
  @runs String.to_integer(System.get_env("PROPERTY_RUNS", "25"))

  setup_all do
    font = OpenType.parse(libertinus_serif_regular())
    table = OpenType.table(font, "CFF ")
    {:ok, original} = CFF.parse(table)

    {:ok, font: font, table: table, original: original, glyph_count: length(original.charstrings)}
  end

  defp glyph_sets(glyph_count) do
    gen all size <- member_of([0, 1, 5, 50, 500, 2000]),
            gids <- uniq_list_of(integer(0..(glyph_count - 1)), length: size, max_tries: 1000) do
      MapSet.new(gids)
    end
  end

  defp reduce(table, gids) do
    {:ok, reduced_table} = CFF.subset(table, gids)
    {:ok, reduced} = CFF.parse(reduced_table)
    {reduced_table, reduced}
  end

  defp used_subroutines(cff, gids) do
    for gid <- MapSet.put(gids, 0), reduce: {MapSet.new(), MapSet.new()} do
      {local, global} ->
        {:ok, {l, g}} =
          cff.charstrings
          |> Enum.at(gid)
          |> Charstring.subroutines(cff.local_subrs, cff.global_subrs)

        {MapSet.union(local, l), MapSet.union(global, g)}
    end
  end

  defp checksum(data) do
    padding_bits = rem(4 - rem(byte_size(data), 4), 4) * 8
    padded = <<data::binary, 0::size(padding_bits)>>

    for <<word::32 <- padded>>, reduce: 0 do
      sum -> sum + word &&& 0xFFFFFFFF
    end
  end

  property "the outlines of requested glyphs survive and all others are emptied", ctx do
    check all gids <- glyph_sets(ctx.glyph_count), max_runs: @runs do
      {_table, reduced} = reduce(ctx.table, gids)
      kept = MapSet.put(gids, 0)

      assert length(reduced.charstrings) == ctx.glyph_count

      for {charstring, gid} <- Enum.with_index(reduced.charstrings) do
        if MapSet.member?(kept, gid) do
          assert charstring == Enum.at(ctx.original.charstrings, gid)
        else
          assert charstring == <<14>>
        end
      end
    end
  end

  property "exactly the subroutines the kept glyphs rely on survive", ctx do
    check all gids <- glyph_sets(ctx.glyph_count), max_runs: @runs do
      {_table, reduced} = reduce(ctx.table, gids)
      {local, global} = used_subroutines(ctx.original, gids)

      assert length(reduced.local_subrs) == length(ctx.original.local_subrs)
      assert length(reduced.global_subrs) == length(ctx.original.global_subrs)

      for {subr, index} <- Enum.with_index(reduced.local_subrs) do
        expected = if index in local, do: Enum.at(ctx.original.local_subrs, index), else: <<11>>
        assert subr == expected
      end

      for {subr, index} <- Enum.with_index(reduced.global_subrs) do
        expected = if index in global, do: Enum.at(ctx.original.global_subrs, index), else: <<11>>
        assert subr == expected
      end
    end
  end

  property "everything that is not an outline or a subroutine is unchanged", ctx do
    check all gids <- glyph_sets(ctx.glyph_count), max_runs: @runs do
      {_table, reduced} = reduce(ctx.table, gids)

      assert reduced.names == ctx.original.names
      assert reduced.strings == ctx.original.strings
      assert reduced.charset == ctx.original.charset
    end
  end

  property "the reduced table can be reduced again to the same glyphs without changing", ctx do
    check all gids <- glyph_sets(ctx.glyph_count), max_runs: @runs do
      {once, _} = reduce(ctx.table, gids)
      {twice, _} = reduce(once, gids)

      assert twice == once
    end
  end

  property "the whole font is well formed whichever glyphs are kept", ctx do
    check all gids <- glyph_sets(ctx.glyph_count), max_runs: @runs do
      {:ok, data} = Subset.cff(ctx.font, gids)

      assert <<"OTTO", _::binary>> = data
      assert checksum(data) == @whole_file_checksum

      reduced = OpenType.parse(data)
      assert reduced.outlines == :cff

      for gid <- gids do
        assert OpenType.glyph_width(reduced, gid) == OpenType.glyph_width(ctx.font, gid)
      end
    end
  end
end

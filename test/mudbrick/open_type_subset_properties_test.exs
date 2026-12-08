defmodule Mudbrick.OpenTypeSubsetPropertiesTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  import Bitwise
  import Mudbrick.TestHelper

  alias Mudbrick.OpenType
  alias Mudbrick.OpenType.Subset

  @whole_file_checksum 0xB1B0AFBA
  # Raise this to hunt for rare failures, e.g. `PROPERTY_RUNS=1000 mix test`.
  @runs String.to_integer(System.get_env("PROPERTY_RUNS", "25"))

  setup_all do
    font = OpenType.parse(dejavu_sans())
    <<_version::32, glyph_count::16, _::binary>> = OpenType.table(font, "maxp")

    {:ok, font: font, glyph_count: glyph_count}
  end

  # Glyph ids from anywhere in the font, in sets from empty to big enough that
  # the outlines no longer fit the short form of the loca table.
  defp glyph_sets(glyph_count) do
    gen all size <- member_of([0, 1, 5, 50, 500, 2500]),
            gids <- uniq_list_of(integer(0..(glyph_count - 1)), length: size, max_tries: 1000) do
      MapSet.new(gids)
    end
  end

  # Everything that has to survive: the requested glyphs, the missing-glyph
  # outline, and the parts of any requested glyph built from other glyphs.
  defp expected_kept(font, gids) do
    gids
    |> MapSet.put(0)
    |> Enum.reduce(MapSet.new(), &add_with_components(font, &1, &2))
  end

  defp add_with_components(font, gid, kept) do
    if MapSet.member?(kept, gid) do
      kept
    else
      font
      |> OpenType.glyph_components(gid)
      |> Enum.reduce(MapSet.put(kept, gid), &add_with_components(font, &1, &2))
    end
  end

  defp checksum(data) do
    padding_bits = rem(4 - rem(byte_size(data), 4), 4) * 8
    padded = <<data::binary, 0::size(padding_bits)>>

    for <<word::32 <- padded>>, reduce: 0 do
      sum -> sum + word &&& 0xFFFFFFFF
    end
  end

  defp tables(<<_version::32, count::16, _search::48, rest::binary>> = font_data) do
    for <<(<<tag::binary-size(4), sum::32, offset::32, length::32>> <-
             binary_part(rest, 0, count * 16))>> do
      {tag, sum, offset, binary_part(font_data, offset, length)}
    end
  end

  defp glyph_count(font) do
    <<_version::32, count::16, _::binary>> = OpenType.table(font, "maxp")
    count
  end

  defp full_metrics(font) do
    <<_::binary-size(34), count::16, _::binary>> = OpenType.table(font, "hhea")
    count
  end

  defp loca_format(font) do
    <<_::binary-size(50), format::16, _::binary>> = OpenType.table(font, "head")
    format
  end

  property "every requested outline survives unchanged", %{font: font, glyph_count: count} do
    check all gids <- glyph_sets(count), max_runs: @runs do
      reduced = font |> Subset.truetype(gids) |> OpenType.parse()

      for gid <- expected_kept(font, gids) do
        assert OpenType.glyph_data(reduced, gid) == OpenType.glyph_data(font, gid)
      end
    end
  end

  property "no outline survives that wasn't asked for", %{font: font, glyph_count: count} do
    check all gids <- glyph_sets(count), max_runs: @runs do
      reduced = font |> Subset.truetype(gids) |> OpenType.parse()
      kept = expected_kept(font, gids)

      for gid <- 0..(count - 1), not MapSet.member?(kept, gid) do
        assert OpenType.glyph_data(reduced, gid) == <<>>
      end
    end
  end

  property "glyph ids and widths never change", %{font: font, glyph_count: count} do
    check all gids <- glyph_sets(count), max_runs: @runs do
      reduced = font |> Subset.truetype(gids) |> OpenType.parse()

      assert reduced.units_per_em == font.units_per_em

      for gid <- gids do
        assert OpenType.glyph_width(reduced, gid) == OpenType.glyph_width(font, gid)
      end
    end
  end

  property "the file is always well formed", %{font: font, glyph_count: count} do
    check all gids <- glyph_sets(count), max_runs: @runs do
      data = Subset.truetype(font, gids)

      assert checksum(data) == @whole_file_checksum

      for {tag, recorded, offset, table} <- tables(data) do
        # The whole-file adjustment is stored in head but left out of its checksum.
        table =
          if tag == "head",
            do:
              (fn <<a::binary-size(8), _::32, b::binary>> -> <<a::binary, 0::32, b::binary>> end).(
                table
              ),
            else: table

        assert rem(offset, 4) == 0, "#{tag} is not aligned"
        assert recorded == checksum(table), "wrong checksum for #{tag}"
      end
    end
  end

  property "the loca table matches the glyph data whichever form it takes", %{
    font: font,
    glyph_count: count
  } do
    check all gids <- glyph_sets(count), max_runs: @runs do
      reduced = font |> Subset.truetype(gids) |> OpenType.parse()
      glyf_size = byte_size(OpenType.table(reduced, "glyf"))

      assert loca_format(reduced) in [0, 1]
      # Short offsets can only reach 2 * 65535 bytes into the glyph data.
      if glyf_size > 2 * 0xFFFF, do: assert(loca_format(reduced) == 1)

      assert byte_size(OpenType.table(reduced, "loca")) ==
               (glyph_count(reduced) + 1) * if(loca_format(reduced) == 0, do: 2, else: 4)
    end
  end

  property "the font stops at the last glyph that is kept", %{font: font, glyph_count: count} do
    check all gids <- glyph_sets(count), max_runs: @runs do
      reduced = font |> Subset.truetype(gids) |> OpenType.parse()

      assert glyph_count(reduced) == Enum.max(expected_kept(font, gids)) + 1
    end
  end

  property "the horizontal metrics always agree with the glyph count", %{
    font: font,
    glyph_count: count
  } do
    check all gids <- glyph_sets(count), max_runs: @runs do
      reduced = font |> Subset.truetype(gids) |> OpenType.parse()
      glyphs = glyph_count(reduced)
      full = full_metrics(reduced)

      assert full <= glyphs
      assert full <= full_metrics(font)
      # A full metric is four bytes. Glyphs after the last one have a two byte side bearing.
      assert byte_size(OpenType.table(reduced, "hmtx")) == full * 4 + (glyphs - full) * 2

      # Whatever was cut, no glyph beyond the end is described.
      assert glyphs <= count
    end
  end

  property "reducing a reduced font to the same glyphs changes nothing", %{
    font: font,
    glyph_count: count
  } do
    check all gids <- glyph_sets(count), max_runs: @runs do
      once = Subset.truetype(font, gids)
      twice = once |> OpenType.parse() |> Subset.truetype(gids)

      assert twice == once
    end
  end

  test "a very large set of glyphs needs the long form of the loca table", %{
    font: font,
    glyph_count: count
  } do
    everything = MapSet.new(0..(count - 1))
    reduced = font |> Subset.truetype(everything) |> OpenType.parse()

    assert loca_format(reduced) == 1

    for gid <- 0..(count - 1)//7 do
      assert OpenType.glyph_data(reduced, gid) == OpenType.glyph_data(font, gid)
    end
  end
end

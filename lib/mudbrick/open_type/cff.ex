defmodule Mudbrick.OpenType.CFF do
  @moduledoc false

  # Reads the Compact Font Format tables that carry outlines in OpenType fonts
  # whose filenames usually end in .otf.
  #
  # A CFF table is a header followed by INDEX structures (arrays of
  # variable-length items) and DICTs (key-value tables of numbers). Offsets in
  # the Top DICT point at the character set, the glyph outline programs
  # ("charstrings") and the Private DICT, which in turn points at the local
  # subroutines.
  #
  # Only name-keyed fonts are understood. CID-keyed fonts, which spread their
  # outlines across several font dictionaries, are refused.

  alias Mudbrick.OpenType.CFF.Charstring

  @endchar <<14>>
  @return <<11>>

  @top_charset 15
  @top_encoding 16
  @top_charstrings 17
  @top_private 18
  @top_ros {12, 30}
  @private_subrs 19

  defstruct header: <<>>,
            names: <<>>,
            top_dict: [],
            strings: <<>>,
            global_subrs: [],
            charstrings: [],
            charset: <<>>,
            charset_offset: 0,
            private_dict: [],
            local_subrs: []

  @type dict_entry ::
          {operator :: non_neg_integer() | {12, non_neg_integer()}, [number()], binary()}
  @type t :: %__MODULE__{}

  @spec parse(binary()) :: {:ok, t()} | {:error, atom()}
  def parse(<<1, _minor, header_size, _offset_size, _::binary>> = table) do
    {_names, names_end} = read_index(table, header_size)
    {[top_dict_data], top_end} = read_index(table, names_end)
    {_strings, strings_end} = read_index(table, top_end)
    {global_subrs, _end} = read_index(table, strings_end)

    top = read_dict(top_dict_data)

    with :ok <- check_name_keyed(top),
         {:ok, charstrings_offset} <- single_operand(top, @top_charstrings),
         {charstrings, _} = read_index(table, charstrings_offset),
         {:ok, {private_size, private_offset}} <- private_location(top) do
      private_data = binary_part(table, private_offset, private_size)
      private = read_dict(private_data)

      {:ok,
       %__MODULE__{
         header: binary_part(table, 0, header_size),
         names: slice(table, header_size, names_end),
         top_dict: top,
         strings: slice(table, top_end, strings_end),
         global_subrs: global_subrs,
         charstrings: charstrings,
         charset: charset_data(table, top, length(charstrings)),
         charset_offset: charset_offset(top),
         private_dict: private,
         local_subrs: local_subrs(table, private, private_offset)
       }}
    end
  rescue
    _ -> {:error, :malformed}
  end

  def parse(_other), do: {:error, :not_cff}

  @doc """
  Cuts a CFF table down to some glyphs. Outline programs of other glyphs, and
  subroutines that none of the kept glyphs call, are replaced with the
  shortest valid program, so glyph ids and subroutine numbers don't change.
  """
  @spec subset(binary(), Enumerable.t()) :: {:ok, binary()} | {:error, atom()}
  def subset(table, glyphs) do
    with {:ok, cff} <- parse(table),
         keep = keep_set(cff, glyphs),
         {:ok, {local, global}} <- used_subroutines(cff, keep) do
      {:ok, rebuild(cff, keep, local, global)}
    end
  end

  defp keep_set(cff, glyphs) do
    count = length(cff.charstrings)

    glyphs
    |> Enum.filter(&(&1 < count))
    |> MapSet.new()
    |> MapSet.put(0)
  end

  defp used_subroutines(cff, keep) do
    charstrings = List.to_tuple(cff.charstrings)

    Enum.reduce_while(keep, {:ok, {MapSet.new(), MapSet.new()}}, fn gid, {:ok, {local, global}} ->
      case Charstring.subroutines(elem(charstrings, gid), cff.local_subrs, cff.global_subrs) do
        {:ok, {l, g}} -> {:cont, {:ok, {MapSet.union(local, l), MapSet.union(global, g)}}}
        {:error, _reason} = error -> {:halt, error}
      end
    end)
  end

  defp rebuild(cff, keep, local, global) do
    charstrings =
      for {charstring, gid} <- Enum.with_index(cff.charstrings) do
        if MapSet.member?(keep, gid), do: charstring, else: @endchar
      end

    global_index = index(blank_unused(cff.global_subrs, global))
    charstrings_index = index(charstrings)

    local_index =
      if cff.local_subrs == [], do: <<>>, else: index(blank_unused(cff.local_subrs, local))

    # Offsets are written with a fixed width, so each DICT's size is known
    # before the offsets it contains are.
    private_size = byte_size(private_dict(cff, 0))
    private = private_dict(cff, private_size)

    top_index_size = byte_size(index([top_dict(cff, 0, 0, private_size, 0)]))

    charset_position =
      byte_size(cff.header) + byte_size(cff.names) + top_index_size + byte_size(cff.strings) +
        byte_size(global_index)

    charstrings_position = charset_position + byte_size(cff.charset)
    private_position = charstrings_position + byte_size(charstrings_index)

    charset_operand = if cff.charset_offset <= 2, do: cff.charset_offset, else: charset_position
    top = top_dict(cff, charset_operand, charstrings_position, private_size, private_position)

    IO.iodata_to_binary([
      cff.header,
      cff.names,
      index([top]),
      cff.strings,
      global_index,
      cff.charset,
      charstrings_index,
      private,
      local_index
    ])
  end

  defp blank_unused(subrs, used) do
    for {subr, index} <- Enum.with_index(subrs) do
      if MapSet.member?(used, index), do: subr, else: @return
    end
  end

  # The font's settings, bar the offsets that have moved. The encoding is left
  # out, since PDF readers never use it.
  defp top_dict(cff, charset, charstrings, private_size, private_position) do
    settings =
      for {operator, _operands, original} <- cff.top_dict,
          operator not in [@top_charset, @top_encoding, @top_charstrings, @top_private],
          do: original

    IO.iodata_to_binary([
      settings,
      fixed(charset),
      @top_charset,
      fixed(charstrings),
      @top_charstrings,
      fixed(private_size),
      fixed(private_position),
      @top_private
    ])
  end

  # The local subroutines follow the Private DICT directly, so their offset,
  # which counts from the start of the Private DICT, is the DICT's own size.
  defp private_dict(cff, subrs_offset) do
    IO.iodata_to_binary(
      for {operator, _operands, original} <- cff.private_dict do
        if operator == @private_subrs, do: [fixed(subrs_offset), @private_subrs], else: original
      end
    )
  end

  # A number that always takes five bytes, whatever its size.
  defp fixed(number), do: <<29, number::signed-32>>

  defp slice(table, from, until), do: binary_part(table, from, until - from)

  defp check_name_keyed(top) do
    if Enum.any?(top, fn {operator, _, _} -> operator == @top_ros end),
      do: {:error, :cid_keyed},
      else: :ok
  end

  defp single_operand(entries, operator) do
    case List.keyfind(entries, operator, 0) do
      {_, [value], _} -> {:ok, value}
      _ -> {:error, :malformed}
    end
  end

  defp private_location(top) do
    case List.keyfind(top, @top_private, 0) do
      {_, [size, offset], _} -> {:ok, {size, offset}}
      _ -> {:error, :malformed}
    end
  end

  defp charset_offset(top) do
    case List.keyfind(top, @top_charset, 0) do
      {_, [offset], _} -> offset
      nil -> 0
    end
  end

  # Offsets 0, 1 and 2 name character sets that every reader already knows.
  defp charset_data(table, top, glyph_count) do
    case charset_offset(top) do
      offset when offset <= 2 -> <<>>
      offset -> read_charset(table, offset, glyph_count)
    end
  end

  defp read_charset(table, offset, glyph_count) do
    <<_::binary-size(^offset), format, rest::binary>> = table

    size =
      case format do
        0 -> 2 * (glyph_count - 1)
        1 -> ranges_size(rest, glyph_count - 1, 1, 0)
        2 -> ranges_size(rest, glyph_count - 1, 2, 0)
      end

    binary_part(table, offset, 1 + size)
  end

  # Each range covers its first glyph plus `left` more, so add up ranges until
  # every glyph (bar .notdef) is covered.
  defp ranges_size(_data, remaining, _left_size, taken) when remaining <= 0, do: taken

  defp ranges_size(data, remaining, left_size, taken) do
    left_bits = left_size * 8
    <<_first::16, left::size(^left_bits), rest::binary>> = data
    ranges_size(rest, remaining - (left + 1), left_size, taken + 2 + left_size)
  end

  defp local_subrs(table, private, private_offset) do
    case List.keyfind(private, @private_subrs, 0) do
      {_, [relative_offset], _} ->
        {subrs, _end} = read_index(table, private_offset + relative_offset)
        subrs

      nil ->
        []
    end
  end

  @doc "Reads the INDEX at `offset`, returning its items and the offset just after it."
  @spec read_index(binary(), non_neg_integer()) :: {[binary()], non_neg_integer()}
  def read_index(data, offset) do
    <<_::binary-size(^offset), count::16, after_count::binary>> = data

    if count == 0 do
      {[], offset + 2}
    else
      <<offset_size, rest::binary>> = after_count
      offsets_size = (count + 1) * offset_size
      <<offsets::binary-size(^offsets_size), _::binary>> = rest

      positions =
        for n <- 0..count,
            do: :binary.decode_unsigned(binary_part(offsets, n * offset_size, offset_size))

      # Positions count from the byte before the data starts.
      data_start = offset + 3 + offsets_size - 1

      items =
        positions
        |> Enum.chunk_every(2, 1, :discard)
        |> Enum.map(fn [from, until] -> binary_part(data, data_start + from, until - from) end)

      {items, data_start + List.last(positions)}
    end
  end

  @doc "Writes items as an INDEX, using the narrowest offsets that fit."
  @spec index([binary()]) :: binary()
  def index([]), do: <<0, 0>>

  def index(items) do
    total = items |> Enum.map(&byte_size/1) |> Enum.sum()
    offset_size = offset_size(total + 1)
    offset_bits = offset_size * 8

    {offsets, _} =
      Enum.map_reduce(items, 1, fn item, position -> {position, position + byte_size(item)} end)

    offsets = offsets ++ [total + 1]

    IO.iodata_to_binary([
      <<length(items)::16, offset_size>>,
      for(position <- offsets, do: <<position::size(offset_bits)>>),
      items
    ])
  end

  defp offset_size(largest) when largest < 0x100, do: 1
  defp offset_size(largest) when largest < 0x10000, do: 2
  defp offset_size(largest) when largest < 0x1000000, do: 3
  defp offset_size(_largest), do: 4

  @doc "Reads a DICT as a list of `{operator, operands, original bytes}`."
  @spec read_dict(binary()) :: [dict_entry()]
  def read_dict(data), do: read_entries(data, data, [])

  defp read_entries(<<>>, _whole, entries), do: Enum.reverse(entries)

  defp read_entries(rest, whole, entries) do
    start = byte_size(whole) - byte_size(rest)
    {operator, operands, after_entry} = read_entry(rest, [])
    original = binary_part(whole, start, byte_size(rest) - byte_size(after_entry))

    read_entries(after_entry, whole, [{operator, operands, original} | entries])
  end

  defp read_entry(<<12, second, rest::binary>>, operands),
    do: {{12, second}, Enum.reverse(operands), rest}

  defp read_entry(<<operator, rest::binary>>, operands) when operator <= 21,
    do: {operator, Enum.reverse(operands), rest}

  defp read_entry(data, operands) do
    {value, rest} = read_operand(data)
    read_entry(rest, [value | operands])
  end

  defp read_operand(<<b0, rest::binary>>) when b0 in 32..246, do: {b0 - 139, rest}

  defp read_operand(<<b0, b1, rest::binary>>) when b0 in 247..250,
    do: {(b0 - 247) * 256 + b1 + 108, rest}

  defp read_operand(<<b0, b1, rest::binary>>) when b0 in 251..254,
    do: {-(b0 - 251) * 256 - b1 - 108, rest}

  defp read_operand(<<28, value::signed-16, rest::binary>>), do: {value, rest}
  defp read_operand(<<29, value::signed-32, rest::binary>>), do: {value, rest}
  defp read_operand(<<30, rest::binary>>), do: skip_real(rest)

  defp skip_real(<<high::4, low::4, rest::binary>>) do
    if high == 0xF or low == 0xF, do: {0.0, rest}, else: skip_real(rest)
  end
end

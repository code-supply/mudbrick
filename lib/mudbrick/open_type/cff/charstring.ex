defmodule Mudbrick.OpenType.CFF.Charstring do
  @moduledoc false

  # Works out which subroutines a glyph's outline program uses, by running
  # just enough of it. The outline itself is never drawn; all that matters is
  # following calls, and keeping track of how many stems have been declared,
  # because a hint mask is followed by one bit per stem and its length decides
  # where the next operator starts.

  @max_depth 10

  @hstem 1
  @vstem 3
  @callsubr 10
  @return 11
  @endchar 14
  @hstemhm 18
  @hintmask 19
  @cntrmask 20
  @callgsubr 29
  @escape 12

  defmodule State do
    @moduledoc false
    # The operand stack has its top first. Entries are numbers, or `:unknown`
    # for results that depend on things this doesn't work out.
    defstruct stack: [], stems: 0, local: MapSet.new(), global: MapSet.new()
  end

  @type result ::
          {:ok, {MapSet.t(non_neg_integer()), MapSet.t(non_neg_integer())}}
          | {:error, atom()}

  @spec subroutines(binary(), [binary()], [binary()]) :: result()
  def subroutines(charstring, local_subrs, global_subrs) do
    subrs = %{local: List.to_tuple(local_subrs), global: List.to_tuple(global_subrs)}

    case run(charstring, %State{}, subrs, 0) do
      {:error, _reason} = error -> error
      {_how_it_ended, state} -> {:ok, {state.local, state.global}}
    end
  end

  # Runs one charstring or subroutine. Ends with `:return` when it hands back
  # to its caller, `:endchar` when the glyph is finished, and `:end` when the
  # bytes simply run out.
  defp run(<<>>, state, _subrs, _depth), do: {:end, state}

  defp run(<<b0, rest::binary>>, state, subrs, depth) when b0 in 32..246,
    do: run(rest, push(state, b0 - 139), subrs, depth)

  defp run(<<b0, b1, rest::binary>>, state, subrs, depth) when b0 in 247..250,
    do: run(rest, push(state, (b0 - 247) * 256 + b1 + 108), subrs, depth)

  defp run(<<b0, b1, rest::binary>>, state, subrs, depth) when b0 in 251..254,
    do: run(rest, push(state, -(b0 - 251) * 256 - b1 - 108), subrs, depth)

  defp run(<<28, value::signed-16, rest::binary>>, state, subrs, depth),
    do: run(rest, push(state, value), subrs, depth)

  defp run(<<255, whole::signed-16, fraction::16, rest::binary>>, state, subrs, depth),
    do: run(rest, push(state, whole + fraction / 65_536), subrs, depth)

  defp run(<<operator, rest::binary>>, state, subrs, depth)
       when operator in [@hstem, @vstem, @hstemhm, 23],
       do: run(rest, declare_stems(state), subrs, depth)

  defp run(<<operator, rest::binary>>, state, subrs, depth)
       when operator in [@hintmask, @cntrmask] do
    state = declare_stems(state)
    mask_size = div(state.stems + 7, 8)

    case rest do
      <<_mask::binary-size(^mask_size), after_mask::binary>> ->
        run(after_mask, state, subrs, depth)

      _ ->
        {:error, :truncated}
    end
  end

  defp run(<<@callsubr, rest::binary>>, state, subrs, depth),
    do: call(:local, rest, state, subrs, depth)

  defp run(<<@callgsubr, rest::binary>>, state, subrs, depth),
    do: call(:global, rest, state, subrs, depth)

  defp run(<<@return, _rest::binary>>, state, _subrs, _depth), do: {:return, state}

  defp run(<<@endchar, _rest::binary>>, state, _subrs, _depth) do
    # With four or more arguments, endchar draws an accented character out of
    # two other glyphs, named by the old standard encoding.
    if length(state.stack) >= 4, do: {:error, :accented_character}, else: {:endchar, state}
  end

  defp run(<<@escape, operator, rest::binary>>, state, subrs, depth),
    do: run(rest, escape(operator, state), subrs, depth)

  # Anything else is a drawing operator, which uses up the stack.
  defp run(<<_operator, rest::binary>>, state, subrs, depth),
    do: run(rest, %{state | stack: []}, subrs, depth)

  defp push(state, value), do: %{state | stack: [value | state.stack]}

  # Stems are declared two numbers at a time. An odd one out is the glyph's width.
  defp declare_stems(state) do
    %{state | stems: state.stems + div(length(state.stack), 2), stack: []}
  end

  defp call(_kind, _rest, _state, _subrs, depth) when depth >= @max_depth, do: {:error, :too_deep}

  # A subroutine works on the same operand stack as the code that called it.
  defp call(kind, rest, %State{stack: [number | below]} = state, subrs, depth) do
    table = Map.fetch!(subrs, kind)

    with {:ok, index} <- subroutine_index(number, tuple_size(table)) do
      state = mark(%{state | stack: below}, kind, index)

      case run(elem(table, index), state, subrs, depth + 1) do
        {:error, _reason} = error -> error
        {:endchar, state} -> {:endchar, state}
        {_returned, state} -> run(rest, state, subrs, depth)
      end
    end
  end

  defp call(_kind, _rest, _state, _subrs, _depth), do: {:error, :unknown_subroutine}

  defp mark(state, :local, index), do: %{state | local: MapSet.put(state.local, index)}
  defp mark(state, :global, index), do: %{state | global: MapSet.put(state.global, index)}

  defp subroutine_index(:unknown, _count), do: {:error, :unknown_subroutine}

  defp subroutine_index(operand, count) do
    index = trunc(operand) + bias(count)

    if index in 0..(count - 1)//1, do: {:ok, index}, else: {:error, :missing_subroutine}
  end

  defp bias(count) when count < 1240, do: 107
  defp bias(count) when count < 33_900, do: 1131
  defp bias(_count), do: 32_768

  defp escape(operator, %State{stack: stack} = state) do
    %{state | stack: arithmetic(operator, stack)}
  end

  # What the arithmetic operators do to the stack. Results that can't be known
  # without more work become `:unknown`, which only matters if they are later
  # used as a subroutine number.
  defp arithmetic(10, [b, a | rest]), do: [sum(a, b) | rest]
  defp arithmetic(11, [b, a | rest]), do: [difference(a, b) | rest]
  defp arithmetic(24, [b, a | rest]), do: [product(a, b) | rest]
  defp arithmetic(12, [b, a | rest]), do: [quotient(a, b) | rest]
  defp arithmetic(14, [a | rest]), do: [negate(a) | rest]
  defp arithmetic(9, [a | rest]), do: [absolute(a) | rest]
  defp arithmetic(18, [_ | rest]), do: rest
  defp arithmetic(27, [a | rest]), do: [a, a | rest]
  defp arithmetic(28, [b, a | rest]), do: [a, b | rest]
  defp arithmetic(operator, [_, _ | rest]) when operator in [3, 4, 15], do: [:unknown | rest]
  defp arithmetic(operator, [_ | rest]) when operator in [5, 21, 26], do: [:unknown | rest]
  defp arithmetic(20, [_, _ | rest]), do: rest
  defp arithmetic(22, [_, _, _, _ | rest]), do: [:unknown | rest]
  defp arithmetic(23, stack), do: [:unknown | stack]
  defp arithmetic(29, [_ | rest]), do: [:unknown | rest]
  defp arithmetic(30, [_, _ | rest]), do: Enum.map(rest, fn _ -> :unknown end)
  # Flexes and the like are drawing operators.
  defp arithmetic(_operator, _stack), do: []

  defp sum(a, b) when is_number(a) and is_number(b), do: a + b
  defp sum(_, _), do: :unknown
  defp difference(a, b) when is_number(a) and is_number(b), do: a - b
  defp difference(_, _), do: :unknown
  defp product(a, b) when is_number(a) and is_number(b), do: a * b
  defp product(_, _), do: :unknown
  defp quotient(a, b) when is_number(a) and is_number(b) and b != 0, do: a / b
  defp quotient(_, _), do: :unknown
  defp negate(a) when is_number(a), do: -a
  defp negate(_), do: :unknown
  defp absolute(a) when is_number(a), do: abs(a)
  defp absolute(_), do: :unknown
end

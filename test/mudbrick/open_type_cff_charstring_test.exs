defmodule Mudbrick.OpenTypeCFFCharstringTest do
  use ExUnit.Case, async: true

  alias Mudbrick.OpenType
  alias Mudbrick.OpenType.CFF
  alias Mudbrick.OpenType.CFF.Charstring

  # Type 2 charstrings write small numbers as one byte, the number plus 139.
  # Operators used below: 1 hstem, 10 callsubr, 11 return, 14 endchar,
  # 18 hstemhm, 19 hintmask, 29 callgsubr, and 12 10 for add.
  @endchar 14
  @callsubr 10
  @callgsubr 29
  @return 11

  defp number(n) when n in -107..107, do: <<n + 139>>

  # Subroutines are called by an index, written as a number relative to a bias
  # that depends on how many subroutines there are: 107 for fewer than 1240.
  defp call_local(index), do: number(index - 107) <> <<@callsubr>>
  defp call_global(index), do: number(index - 107) <> <<@callgsubr>>

  defp subrs(count, overrides \\ %{}) do
    for n <- 0..(count - 1), do: Map.get(overrides, n, <<@return>>)
  end

  defp calls(charstring, local \\ subrs(10), global \\ subrs(10)) do
    Charstring.subroutines(charstring, local, global)
  end

  test "a glyph that calls nothing uses no subroutines" do
    assert calls(<<@endchar>>) == {:ok, {MapSet.new(), MapSet.new()}}
  end

  test "finds local subroutines that a glyph calls" do
    assert calls(call_local(5) <> <<@endchar>>) == {:ok, {MapSet.new([5]), MapSet.new()}}
  end

  test "finds global subroutines that a glyph calls" do
    assert calls(call_global(7) <> <<@endchar>>) == {:ok, {MapSet.new(), MapSet.new([7])}}
  end

  test "finds subroutines called by other subroutines" do
    local = subrs(10, %{5 => call_local(6) <> call_global(2) <> <<@return>>})

    assert calls(call_local(5) <> <<@endchar>>, local) ==
             {:ok, {MapSet.new([5, 6]), MapSet.new([2])}}
  end

  test "does not mistake the bytes of a hint mask for operators" do
    # One stem, so a one byte mask. This mask is the same byte as callsubr.
    charstring =
      number(0) <> number(0) <> <<1>> <> <<19, @callsubr>> <> call_local(5) <> <<@endchar>>

    assert calls(charstring) == {:ok, {MapSet.new([5]), MapSet.new()}}
  end

  test "counts stems that are implied by arguments to a hint mask" do
    # One stem declared, then a second given as two arguments to hintmask: two
    # stems, still one mask byte.
    charstring =
      number(0) <>
        number(0) <>
        <<1>> <>
        number(0) <>
        number(0) <> <<19, @callsubr>> <> call_local(5) <> <<@endchar>>

    assert calls(charstring) == {:ok, {MapSet.new([5]), MapSet.new()}}
  end

  test "reads as many mask bytes as there are groups of eight stems" do
    nine_stems = String.duplicate(number(0), 18) <> <<18>>
    # Nine stems need a two byte mask. Both bytes look like callsubr.
    charstring = nine_stems <> <<19, @callsubr, @callsubr>> <> call_local(5) <> <<@endchar>>

    assert calls(charstring) == {:ok, {MapSet.new([5]), MapSet.new()}}
  end

  test "keeps counting stems across subroutine calls" do
    # The subroutine declares the one stem that decides the mask's length.
    local = subrs(10, %{3 => number(0) <> number(0) <> <<1, @return>>})

    charstring =
      call_local(3) <> <<19, @callsubr>> <> call_local(5) <> <<@endchar>>

    assert calls(charstring, local) == {:ok, {MapSet.new([3, 5]), MapSet.new()}}
  end

  test "works out subroutine numbers that are calculated" do
    # -100 + -2 = -102, which with a bias of 107 is subroutine 5.
    charstring = number(-100) <> number(-2) <> <<12, 10, @callsubr, @endchar>>

    assert calls(charstring) == {:ok, {MapSet.new([5]), MapSet.new()}}
  end

  test "uses a bigger bias when there are a lot of subroutines" do
    local = subrs(1240)
    # With 1240 subroutines the bias is 1131, so subroutine 3 is written -1128.
    charstring = <<28, -1128::signed-16, @callsubr, @endchar>>

    assert calls(charstring, local) == {:ok, {MapSet.new([3]), MapSet.new()}}
  end

  test "gives up on subroutine numbers it cannot work out" do
    charstring = <<12, 23, @callsubr, @endchar>>

    assert {:error, :unknown_subroutine} = calls(charstring)
  end

  test "gives up on calls to subroutines that do not exist" do
    assert {:error, :missing_subroutine} = calls(call_local(50) <> <<@endchar>>)
  end

  test "gives up on subroutines that call themselves forever" do
    local = subrs(10, %{5 => call_local(5) <> <<@return>>})

    assert {:error, :too_deep} = calls(call_local(5) <> <<@endchar>>, local)
  end

  test "gives up on accented characters built from two other glyphs" do
    # endchar with four arguments is the old way to draw an accent.
    charstring = String.duplicate(number(0), 4) <> <<@endchar>>

    assert {:error, :accented_character} = calls(charstring)
  end

  describe "every glyph in a real font" do
    for {name, env} <- [
          libertinus: "FONT_LIBERTINUS_SERIF_REGULAR",
          bodoni: "FONT_LIBRE_BODONI_REGULAR",
          franklin: "FONT_LIBRE_FRANKLIN_REGULAR"
        ] do
      test "is understood in #{name}" do
        font = OpenType.parse(File.read!(System.fetch_env!(unquote(env))))
        {:ok, cff} = CFF.parse(OpenType.table(font, "CFF "))

        for {charstring, gid} <- Enum.with_index(cff.charstrings) do
          assert {:ok, {local, global}} =
                   Charstring.subroutines(charstring, cff.local_subrs, cff.global_subrs),
                 "glyph #{gid}"

          assert Enum.all?(local, &(&1 < length(cff.local_subrs)))
          assert Enum.all?(global, &(&1 < length(cff.global_subrs)))
        end
      end
    end
  end

  test "the helper writes small numbers as the number plus 139" do
    assert number(0) == <<139>>
    assert number(-107) == <<32>>
    assert number(107) == <<246>>
  end
end

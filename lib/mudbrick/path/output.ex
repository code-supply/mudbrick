defmodule Mudbrick.Path.Output do
  @moduledoc false

  defstruct operations: []

  alias Mudbrick.ContentStream.{
    L,
    M,
    QPop,
    QPush,
    Re,
    Rg,
    S,
    W
  }

  def to_iodata(%Mudbrick.Path{sub_paths: []}) do
    %__MODULE__{}
  end

  def to_iodata(%Mudbrick.Path{} = path) do
    path.sub_paths
    |> Enum.reverse()
    |> Enum.reduce(add(%__MODULE__{}, %QPush{}), &add_sub_path/2)
    |> add(%QPop{})
  end

  defp add_sub_path(%Mudbrick.Path.Move{} = move, acc) do
    add(acc, %M{coords: move.to})
  end

  defp add_sub_path(%Mudbrick.Path.Line{} = line, acc) do
    {r, g, b} = line.colour

    acc
    |> add(Rg.new(stroking: true, r: r, g: g, b: b))
    |> add(%W{width: line.width})
    |> add(%L{coords: line.to})
    |> add(%S{})
  end

  defp add_sub_path(%Mudbrick.Path.Rectangle{} = rect, acc) do
    {r, g, b} = rect.colour

    acc
    |> add(Rg.new(stroking: true, r: r, g: g, b: b))
    |> add(%W{width: rect.line_width})
    |> add(%Re{lower_left: rect.lower_left, dimensions: rect.dimensions})
    |> add(%S{})
  end

  def add(%__MODULE__{} = output, op) do
    %{output | operations: [op | output.operations]}
  end
end

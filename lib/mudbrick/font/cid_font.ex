defmodule Mudbrick.Font.CIDFont do
  @moduledoc false

  @enforce_keys [
    :default_width,
    :descriptor,
    :font_name,
    :type,
    :widths
  ]
  defstruct [
    :cid_to_gid_map,
    :default_width,
    :descriptor,
    :font_name,
    :type,
    :widths
  ]

  def new(opts) do
    struct!(__MODULE__, opts)
  end

  defimpl Mudbrick.Object do
    def to_iodata(cid_font) do
      %{
        Type: :Font,
        Subtype: cid_font.type,
        BaseFont: cid_font.font_name,
        CIDSystemInfo: %{
          Registry: "Adobe",
          Ordering: "Identity",
          Supplement: 0
        },
        FontDescriptor: cid_font.descriptor.ref,
        DW: cid_font.default_width,
        W: w_array(cid_font.widths)
      }
      |> put_cid_to_gid_map(cid_font.cid_to_gid_map)
      |> Mudbrick.Object.to_iodata()
    end

    # A list is the width of every glyph in order, starting from glyph 0. A map
    # of glyph id to width describes only some glyphs.
    defp w_array(widths) when is_list(widths), do: [0, widths]

    defp w_array(widths) when is_map(widths) do
      widths
      |> Enum.sort()
      |> Enum.reduce([], fn
        {gid, width}, [{first, count, run} | runs] when gid == first + count ->
          [{first, count + 1, [width | run]} | runs]

        {gid, width}, runs ->
          [{gid, 1, [width]} | runs]
      end)
      |> Enum.reverse()
      |> Enum.flat_map(fn {first, _count, run} -> [first, Enum.reverse(run)] end)
    end

    defp put_cid_to_gid_map(entries, nil), do: entries
    defp put_cid_to_gid_map(entries, map), do: Map.put(entries, :CIDToGIDMap, map)
  end
end

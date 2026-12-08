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
        W: [0, cid_font.widths]
      }
      |> put_cid_to_gid_map(cid_font.cid_to_gid_map)
      |> Mudbrick.Object.to_iodata()
    end

    defp put_cid_to_gid_map(entries, nil), do: entries
    defp put_cid_to_gid_map(entries, map), do: Map.put(entries, :CIDToGIDMap, map)
  end
end

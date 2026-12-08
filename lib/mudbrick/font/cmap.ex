defmodule Mudbrick.Font.CMap do
  @moduledoc false

  # When `glyphs` is a set of glyph ids, only those glyphs are mapped.
  defstruct compress: false,
            glyphs: nil,
            parsed: nil

  def new(opts) do
    struct!(__MODULE__, opts)
  end

  defimpl Mudbrick.Object do
    def to_iodata(cmap) do
      pairs =
        cmap.parsed
        |> Mudbrick.OpenType.codepoints()
        |> Enum.filter(fn {gid, _codepoints} -> mapped?(cmap.glyphs, gid) end)
        |> Enum.map(fn {gid, codepoints} ->
          ["<", Mudbrick.to_hex(gid), "> <", utf16_hex(codepoints), ">\n"]
        end)
        |> Enum.sort()

      data = [
        """
        /CIDInit /ProcSet findresource begin
        12 dict begin
        begincmap
        /CIDSystemInfo
        <</Registry (Adobe)
          /Ordering (UCS)
          /Supplement 0
        >> def
        /CMapName /Adobe-Identity-UCS def
        /CMapType 2 def
        1 begincodespacerange
        <0000> <ffff>
        endcodespacerange
        """,
        pairs |> length() |> to_string(),
        """
         beginbfchar
        """,
        pairs,
        """
        endbfchar
        endcmap
        CMapName currentdict /CMap defineresource pop
        end
        end\
        """
      ]

      Mudbrick.Object.to_iodata(
        Mudbrick.Stream.new(
          compress: cmap.compress,
          data: data
        )
      )
    end

    defp mapped?(nil, _gid), do: true
    defp mapped?(glyphs, gid), do: MapSet.member?(glyphs, gid)

    defp utf16_hex(codepoints) do
      codepoints
      |> List.to_string()
      |> :unicode.characters_to_binary(:utf8, {:utf16, :big})
      |> Base.encode16()
    end
  end
end

defmodule Mudbrick.TestHelper do
  @bodoni_regular System.fetch_env!("FONT_LIBRE_BODONI_REGULAR") |> File.read!()
  @bodoni_bold System.fetch_env!("FONT_LIBRE_BODONI_BOLD") |> File.read!()
  @franklin_regular System.fetch_env!("FONT_LIBRE_FRANKLIN_REGULAR") |> File.read!()
  @libertinus_serif_regular System.fetch_env!("FONT_LIBERTINUS_SERIF_REGULAR") |> File.read!()
  @dejavu_sans System.fetch_env!("FONT_DEJAVU_SANS") |> File.read!()
  @flower Path.join(__DIR__, "fixtures/JPEG_example_flower.jpg") |> File.read!()
  @example_png Path.join(__DIR__, "fixtures/Example.png") |> File.read!()

  use ExUnitProperties
  alias Mudbrick.Page

  def invalid_colour do
    import StreamData

    valid_component = float(min: 0, max: 1)

    {integer(0..2), float(min: 1.00001), list_of(valid_component, length: 2)}
    |> bind(fn {insertion_point, invalid_component, initial_list} ->
      initial_list
      |> List.insert_at(insertion_point, invalid_component)
      |> List.to_tuple()
      |> constant()
    end)
  end

  def show(o) do
    Mudbrick.Object.to_iodata(o) |> to_string()
  end

  def operations({_doc, content_stream}) do
    content_stream.value.operations
    |> Enum.reverse()
    |> Enum.map(&show/1)
  end

  def operations(doc) do
    content_stream = Mudbrick.Document.find_object(doc, &match?(%Mudbrick.ContentStream{}, &1))
    operations({doc, content_stream})
  end

  def bodoni_regular do
    @bodoni_regular
  end

  def bodoni_bold do
    @bodoni_bold
  end

  def franklin_regular do
    @franklin_regular
  end

  def libertinus_serif_regular do
    @libertinus_serif_regular
  end

  def dejavu_sans do
    @dejavu_sans
  end

  def flower do
    @flower
  end

  def example_png do
    @example_png
  end

  def wrapped_output(f, output_mod) when is_function(f) do
    import Mudbrick

    {doc, _contents_obj} =
      context =
      Mudbrick.new(
        title: "My thing",
        compress: false,
        fonts: %{
          a: bodoni_regular(),
          b: bodoni_bold(),
          c: franklin_regular()
        }
      )
      |> page(size: Page.size(:letter))

    fonts = Mudbrick.Document.root_page_tree(doc).value.fonts

    block =
      f.(%{
        fonts: %{
          regular: Map.fetch!(fonts, :a).value,
          bold: Map.fetch!(fonts, :b).value,
          franklin_regular: Map.fetch!(fonts, :c).value
        }
      })

    ops = output_mod.to_iodata(block).operations

    context
    |> Mudbrick.ContentStream.put(operations: ops)
    |> render()
    |> output()

    ops
  end

  def output(chain) do
    tap(chain, fn rendered ->
      File.write("test.pdf", rendered)
    end)
  end

  def fonts do
    optional_map(%{
      bodoni_bold: constant(bodoni_bold()),
      bodoni_regular: constant(bodoni_regular()),
      franklin_regular: constant(franklin_regular())
    })
  end

  def images do
    optional_map(%{
      flower: constant(flower())
    })
  end

  def datetime do
    gen all i <- integer(0..143_256_036_886_856) do
      DateTime.from_unix!(i, 1024)
    end
  end

  def metadata_option do
    gen all producer <- string(:alphanumeric),
            creator_tool <- string(:alphanumeric),
            create_date <- datetime(),
            modify_date <- datetime(),
            title <- string(:alphanumeric),
            creators <- list_of(string(:alphanumeric)),
            option <-
              member_of(
                producer: producer,
                creator_tool: creator_tool,
                create_date: create_date,
                modify_date: modify_date,
                title: title,
                creators: creators
              ) do
      option
    end
  end

  def metadata_options do
    gen all options <- list_of(metadata_option()) do
      options |> Map.new() |> Enum.into([])
    end
  end

  def document_option do
    gen all fonts <- fonts(),
            images <- images(),
            compress <- boolean(),
            option <-
              one_of([
                member_of(
                  compress: compress,
                  fonts: fonts,
                  images: images
                ),
                metadata_option()
              ]) do
      option
    end
  end

  def document_options do
    gen all options <- list_of(document_option()) do
      options |> Map.new() |> Enum.into([])
    end
  end

  def page_options do
    optional_map(%{size: non_negative_coords()})
    |> map(&Map.to_list/1)
  end

  def image_options do
    optional_map(%{
      position: coords(),
      scale: scale(),
      skew: coords()
    })
    |> map(&Map.to_list/1)
  end

  def coords do
    {float_non_exponential(), float_non_exponential()}
  end

  def non_negative_coords do
    {float(min: 0, max: 999), float(min: 0, max: 999)}
  end

  def scale do
    one_of([
      {:auto, float_non_exponential()},
      {float_non_exponential(), :auto},
      coords()
    ])
  end

  defp float_non_exponential do
    float(min: -999, max: 999)
  end
end

ExUnit.start()

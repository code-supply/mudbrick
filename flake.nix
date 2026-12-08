{
  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs/nixpkgs-unstable";
  };

  outputs =
    { self, nixpkgs }:
    let
      forAllSystems =
        function:
        nixpkgs.lib.genAttrs [
          "x86_64-linux"
          "aarch64-linux"
          "aarch64-darwin"
        ] (system: function nixpkgs.legacyPackages.${system});
    in
    {
      devShells = forAllSystems (pkgs: {
        default =
          with pkgs;
          mkShell {
            packages =
              let
                beamPackages = beamMinimal29Packages.overrideScope (_: prev: { elixir = prev.elixir_1_20; });
                release = writeShellApplication {
                  name = "release";
                  runtimeInputs = [
                    beamPackages.elixir
                    gh
                  ];
                  text = ''
                    tag=$1

                    mix test
                    gh repo set-default code-supply/mudbrick
                    gh release create "$tag" --draft --generate-notes
                    mix hex.publish
                  '';
                };
              in
              [
                beamPackages.elixir
                beamPackages.hex
                (beamPackages.elixir-ls.override { elixir = beamPackages.elixir; })
                qpdf
                release
              ];

            shellHook = ''
              export ERL_AFLAGS="-kernel shell_history enabled shell_history_file_bytes 1024000"
              export FONT_LIBRE_BODONI_REGULAR="${libre-bodoni}/share/fonts/opentype/LibreBodoni-Regular.otf"
              export FONT_LIBRE_BODONI_BOLD="${libre-bodoni}/share/fonts/opentype/LibreBodoni-Bold.otf"
              export FONT_LIBRE_FRANKLIN_REGULAR="${libre-franklin}/share/fonts/opentype/LibreFranklin-Regular.otf"
              export FONT_LIBERTINUS_SERIF_REGULAR="${libertinus}/share/fonts/opentype/LibertinusSerif-Regular.otf"
              export FONT_DEJAVU_SANS="${dejavu_fonts}/share/fonts/truetype/DejaVuSans.ttf"
            '';
          };
      });
    };
}

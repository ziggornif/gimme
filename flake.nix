{
  description = "Gimme development environment";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

  outputs =
    { nixpkgs, ... }:
    {
      devShells = nixpkgs.lib.genAttrs [ "x86_64-linux" "aarch64-linux" "aarch64-darwin" ] (
        system:
        let
          pkgs = nixpkgs.legacyPackages.${system};
        in
        {
          default = pkgs.mkShell {
            packages = with pkgs; [
              go_1_26
              golangci-lint
              gnumake
              git
              docker-client
              coreutils
              gawk
              gnugrep
            ];

            GOTOOLCHAIN = "local";
          };
        }
      );
    };
}

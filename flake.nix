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
              curl
              go_1_26
              golangci-lint
              gnumake
              git
              docker-client
              coreutils
              gawk
              gnugrep
            ] ++ pkgs.lib.optionals (
              pkgs.stdenv.hostPlatform.isLinux
              && pkgs.lib.meta.availableOn pkgs.stdenv.hostPlatform pkgs.rustfs
              && !(pkgs.rustfs.meta.broken or false)
            ) [ pkgs.rustfs ];

            GOTOOLCHAIN = "local";
          };
        }
      );
    };
}

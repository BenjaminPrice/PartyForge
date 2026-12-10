{
  description = "PartyForge development environment";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

  outputs =
    { nixpkgs, ... }:
    let
      systems = [
        "x86_64-linux"
        "aarch64-linux"
        "x86_64-darwin"
        "aarch64-darwin"
      ];
      forAllSystems = f: nixpkgs.lib.genAttrs systems (system: f nixpkgs.legacyPackages.${system});
    in
    {
      devShells = forAllSystems (pkgs: {
        default = pkgs.mkShell {
          packages = [
            pkgs.lua5_1
            pkgs.lua51Packages.busted
            pkgs.lua51Packages.luacheck
            pkgs.stylua
            pkgs.gnumake
            pkgs.zip
            pkgs.unzip
          ];
        };
      });
    };
}

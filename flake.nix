{
  description = "Reproducible tools for offline iPadOS firmware analysis";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";

  outputs = { nixpkgs, ... }:
    let
      systems = [ "x86_64-linux" "aarch64-linux" "aarch64-darwin" ];
    in
    {
      devShells = nixpkgs.lib.genAttrs systems (system:
        let
          pkgs = import nixpkgs { inherit system; };
          inherit (pkgs.stdenv.hostPlatform) isLinux;
          tools = with pkgs; [
            bash coreutils curl file gnugrep gnused gnutar ipsw jq
            llvmPackages.llvm python3 ripgrep shellcheck unzip zip
          ] ++ nixpkgs.lib.optionals isLinux (with pkgs; [ apfs-fuse dmg2img fuse3 ]);
        in
        {
          default = pkgs.mkShellNoCC { packages = tools; };
          decompile = pkgs.mkShellNoCC {
            packages = tools ++ [ (pkgs.rizin.withPlugins (plugins: [ plugins.rz-ghidra ])) ];
          };
        });
    };
}

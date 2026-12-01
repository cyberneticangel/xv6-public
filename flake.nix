{
  description = "Build, run, and debug x86 xv6";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.05";

  outputs = { nixpkgs, ... }:
    let
      system = "x86_64-linux";
      pkgs = nixpkgs.legacyPackages.${system};
    in
    {
      devShells.${system}.default = pkgs.mkShell {
        packages = with pkgs; [ binutils gnumake perl qemu gdb ];

        # The kernel and boot sector run without a host C runtime.
        hardeningDisable = [ "all" ];
        # Modern GCC warns about sh.c's non-returning recursion and mp.c's
        # direct access to BIOS addresses. Keep those warnings non-fatal.
        NIX_CFLAGS_COMPILE = "-Wno-error=infinite-recursion -Wno-error=array-bounds";
        QEMU = "qemu-system-i386";
      };
    };
}

{
  description = "An app replaces itself with a newer release that its owner signed, on the Mac and on Android.";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/5845f98838c97f955775009bea141c8e442b692c";
    core-flake = {
      url = "github:purplenoodlesoop/core-flake";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    { core-flake, ... }:
    with core-flake;
    lib.evalFlake {
      perSystem.imports = with nixosModules; [
        tasks
        ./nix/sign.nix
        ./nix/checks.nix
        ./nix/tasks.nix
      ];
    };
}

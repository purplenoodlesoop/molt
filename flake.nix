{
  description = "An app replaces itself with a newer release that its owner signed, on the Mac and on Android.";

  inputs.core-flake.url = "github:purplenoodlesoop/core-flake";

  outputs =
    inputs:
    inputs.core-flake.lib.project {
      inherit inputs;
      parts = [
        ./nix/sign.nix
        ./nix/plugin.nix
        ./nix/tests.nix
      ];
    };
}

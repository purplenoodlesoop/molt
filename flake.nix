{
  description = "An app replaces itself with a newer release that its owner signed, on the Mac and on Android.";

  # Kelp and Go's standard library come compiled from here.
  nixConfig = {
    extra-substituters = [ "https://kelp.cachix.org" ];
    extra-trusted-public-keys = [
      "kelp.cachix.org-1:GgImd5oMm+wrKKQp8CZoYwxRtiYiahs4z9EBu0Wxf9M="
    ];
  };

  inputs.core-flake.url = "github:purplenoodlesoop/core-flake";

  outputs =
    inputs:
    inputs.core-flake.lib.project {
      inherit inputs;
      parts = [
        ./nix/sign.nix
        ./nix/plugin.nix
        ./nix/push.nix
        ./nix/tests.nix
      ];
      nixos = ./nixos/push.nix;
    };
}

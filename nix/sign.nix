{ pkgs, ... }:
{
  flake.packages.molt = pkgs.writeShellApplication {
    name = "molt";
    runtimeInputs = with pkgs; [
      coreutils
      openssl
    ];
    text = builtins.readFile ./molt.sh;
  };
}

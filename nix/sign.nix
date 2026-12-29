{ pkgs, ... }:
{
  molt = pkgs.writeShellApplication {
    name = "molt";
    runtimeInputs = with pkgs; [
      coreutils
      curl
      openssl
    ];
    text = builtins.readFile ./molt.sh;
  };
}

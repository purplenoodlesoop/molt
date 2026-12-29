# The service that tells open apps of releases, and the module that runs it.
{
  kelp,
  machine,
  parts,
  pkgs,
  inputs,
  ...
}:
{
  molt-push = kelp {
    src = ../server;
    main.molt-push = "Main";
    testFiles.vectors = ../vectors;
  };

  # Behind a proxy of the usual kind: who listens hears of a release, the limit for each address
  # goes by what the proxy says, and the newest is there after a restart.
  push-vm = machine {
    name = "molt-push";

    nodes.machine =
      { lib, ... }:
      {
        imports = [ inputs.self.nixosModules.default ];
        environment.systemPackages = [
          parts.molt
          pkgs.curl
        ];
        services.molt-push = {
          enable = true;
          apps."org.example.notes" = lib.fileContents ../vectors/pin;
          listenersFromOne = 2;
        };
        services.nginx = {
          enable = true;
          recommendedProxySettings = true;
          virtualHosts.localhost = {
            extraConfig = "access_log off;";
            locations."/".proxyPass = "http://127.0.0.1:8655";
          };
        };
      };

    testScript = ''
      listen = "http://localhost/listen/org.example.notes/macos"
      code = "curl -s -o /dev/null -m 2 -w '%{http_code}'"

      machine.wait_for_unit("nginx.service")
      machine.wait_for_open_port(8655)
      machine.fail("ss -tlnH sport = :8655 | grep -v 127.0.0.1")

      for name in ["one", "two"]:
          machine.succeed(f"systemd-run --unit {name} --collect sh -c '${pkgs.curl}/bin/curl -sN {listen} > /tmp/{name}'")
          machine.wait_until_succeeds(f"grep -x : /tmp/{name}", timeout=10)
      machine.succeed(f"{code} {listen} | grep 429")

      machine.fail("molt publish ${../vectors/other-keys.txt} http://localhost")
      machine.succeed("molt publish ${../vectors/signed.txt} http://localhost/")
      for name in ["one", "two"]:
          machine.wait_until_succeeds(f"grep -x 'data: build 41' /tmp/{name}", timeout=5)

      machine.systemctl("stop one two")
      machine.systemctl("restart molt-push.service")
      machine.wait_for_open_port(8655)
      machine.succeed(f"(curl -sN -m 2 {listen} || true) | grep -x 'data: build 41'")
      machine.fail("journalctl -u molt-push | grep -E 'listen/|127.0.0.1:[0-9]+ '")
      print(machine.succeed("systemd-analyze security molt-push.service | tail -1"))
    '';
  };
}

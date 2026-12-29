own:
{
  config,
  lib,
  pkgs,
  ...
}:
let
  inherit (lib)
    mkEnableOption
    mkOption
    mkIf
    types
    ;
  cfg = config.services.molt-push;
in
{
  options.services.molt-push = {
    enable = mkEnableOption "molt's push service, which tells open apps of a new release the moment that it is published";

    package = mkOption {
      type = types.package;
      default = (own pkgs).molt-push;
      defaultText = lib.literalMD "that of this flake";
      description = "The molt-push package to run.";
    };

    apps = mkOption {
      type = types.attrsOf (types.strMatching "[0-9a-f]{64}");
      example = lib.literalExpression ''{ "org.example.notes" = lib.fileContents ./notes.pin; }'';
      description = "The apps whose releases it takes, each with its pin as `molt pin` prints it.";
    };

    host = mkOption {
      type = types.str;
      default = "127.0.0.1";
      description = "Address the service listens on; a reverse proxy in front terminates TLS.";
    };

    port = mkOption {
      type = types.port;
      default = 8655;
      description = "Port the service listens on.";
    };

    originHeader = mkOption {
      type = types.str;
      default = "x-forwarded-for";
      example = "cf-connecting-ip";
      description = ''
        Header in which the proxy says who asks, which the limit for each address goes by. The last
        address in it counts. The proxy has to set it itself: one that a client may write is no limit.
      '';
    };

    listeners = mkOption {
      type = types.ints.positive;
      default = 4096;
      description = "How many may listen at once.";
    };

    listenersFromOne = mkOption {
      type = types.ints.positive;
      default = 64;
      description = "How many may listen at once from one IPv4 address or one /64 of IPv6.";
    };
  };

  config = mkIf cfg.enable {
    systemd.services.molt-push = {
      description = "molt's push service";
      wantedBy = [ "multi-user.target" ];
      after = [ "network.target" ];
      serviceConfig = {
        ExecStart = lib.escapeShellArgs [
          (lib.getExe cfg.package)
          "--host"
          cfg.host
          "--port"
          cfg.port
          "--apps"
          (pkgs.writeText "molt-push-apps.json" (builtins.toJSON cfg.apps))
          "--folder"
          "/var/lib/molt-push"
          "--origin-header"
          cfg.originHeader
          "--listeners"
          cfg.listeners
          "--listeners-from-one"
          cfg.listenersFromOne
        ];
        DynamicUser = true;
        StateDirectory = "molt-push";
        StateDirectoryMode = "0700";
        Restart = "on-failure";
        LimitNOFILE = 2 * cfg.listeners + 1024;
        MemoryMax = "512M";
        CapabilityBoundingSet = "";
        LockPersonality = true;
        MemoryDenyWriteExecute = true;
        NoNewPrivileges = true;
        PrivateDevices = true;
        PrivateTmp = true;
        PrivateUsers = true;
        ProcSubset = "pid";
        ProtectClock = true;
        ProtectControlGroups = true;
        ProtectHome = true;
        ProtectHostname = true;
        ProtectKernelLogs = true;
        ProtectKernelModules = true;
        ProtectKernelTunables = true;
        ProtectProc = "invisible";
        ProtectSystem = "strict";
        RestrictAddressFamilies = [
          "AF_INET"
          "AF_INET6"
        ];
        RestrictNamespaces = true;
        RestrictRealtime = true;
        RestrictSUIDSGID = true;
        SystemCallArchitectures = "native";
        SystemCallFilter = [
          "@system-service"
          "~@privileged @resources"
        ];
        UMask = "0077";
      };
    };
  };
}

{
  pkgs,
  lib,
  config,
  ...
}:
let
  copySdk = "${pkgs.rsync}/bin/rsync --archive --copy-unsafe-links --chmod=Du+rwx,Fu+rw";

  # Flutter's macOS build changes files of its own SDK, which the store does
  # not allow, so on a Mac it gets a writable copy.
  flutterRoot = ''
    FLUTTER_ROOT="''${XDG_CACHE_HOME:-$HOME/.cache}/molt/flutter/${baseNameOf pkgs.flutter.outPath}"
    export FLUTTER_ROOT
    if [ ! -d "$FLUTTER_ROOT" ]; then
      staging="$FLUTTER_ROOT.staging.$$"
      mkdir -p "$staging"
      ${copySdk} '${pkgs.flutter}/' "$staging/"
      rm -f "$staging/bin/dart"
      ln -s cache/dart-sdk/bin/dart "$staging/bin/dart"
      mv "$staging" "$FLUTTER_ROOT"
    fi
  '';

  root = ''cd "$(${pkgs.git}/bin/git rev-parse --show-toplevel)"'';

  tools = lib.makeBinPath [
    config.flake.packages.molt
    pkgs.python3
  ];

  needsAMac = ''
    printf '%s\n' 'this needs a Mac with Xcode' >&2
    exit 1
  '';

  onAMac = body: if pkgs.stdenv.hostPlatform.isDarwin then body else needsAMac;
in
{
  flake.shell = [ pkgs.flutter ];

  tasks = {
    fmt = {
      description = "Format Dart and Nix";
      body = ''
        ${root}
        ${pkgs.flutter}/bin/dart format lib bin test example/lib
        ${lib.getExe pkgs.nixfmt} flake.nix nix/*.nix
      '';
    };

    codegen = {
      description = "Run freezed, whose output is committed";
      body = ''
        ${root}
        ${pkgs.flutter}/bin/flutter pub get
        ${pkgs.flutter}/bin/flutter pub run build_runner build
      '';
    };

    test-dart = {
      description = "Analyse and test the Dart half";
      body = ''
        ${root}
        ${pkgs.flutter}/bin/flutter pub get
        ${pkgs.flutter}/bin/dart analyze --fatal-infos
        ${pkgs.flutter}/bin/flutter test
      '';
    };

    test-installer = {
      description = "Test the Mac's installer: what it accepts and all it refuses";
      body = onAMac ''
        ${root}
        cd macos/installer
        /usr/bin/xcrun swift test
      '';
    };

    test-android = {
      description = "Let the example app update itself in the running emulator named, with the Android SDK in ANDROID_HOME";
      body = ''
        ${root}
        : "''${ANDROID_HOME:?set ANDROID_HOME to an Android SDK}"
        ${flutterRoot}
        export JAVA_HOME='${pkgs.jdk17}'
        export PATH="${tools}:$PATH"
        ${pkgs.bash}/bin/bash -euo pipefail test/android.sh "$@"
      '';
    };

    test-mac = {
      description = "Build the example app, then let it update itself on this Mac, from a good release and from bad ones";
      body = onAMac ''
        ${root}
        ${flutterRoot}
        export PATH="${tools}:$PATH"
        ${pkgs.bash}/bin/bash -euo pipefail test/mac.sh
      '';
    };
  };
}

{
  pkgs,
  parts,
  flutter,
  check,
  task,
  job,
  ...
}:
let
  jar =
    path: hash:
    pkgs.fetchurl {
      url = "https://repo1.maven.org/maven2/${path}";
      inherit hash;
    };
  bouncycastle = jar "org/bouncycastle/bcprov-jdk18on/1.86/bcprov-jdk18on-1.86.jar" "sha256-KvGQswDLsLNeJIzPX0oGtgcgMK6z2nqY7HOr5bTLNx8=";
  junit = jar "junit/junit/4.13.2/junit-4.13.2.jar" "sha256-jklbY0Rp1k+4rPo0laBly6zIoP/1XOHjEAe+TBbcV9M=";
  hamcrest = jar "org/hamcrest/hamcrest-core/1.3/hamcrest-core-1.3.jar" "sha256-Zv3vkelzk0jfeglqo4SlaF9Oh1WEzOiThqekclHE2Ok=";
  kotlin = ../android/src;

  onAndroid =
    what: script:
    task {
      about = "${what} in the running emulator named, with the Android SDK in ANDROID_HOME";
      tools = [
        parts.molt
        parts.molt-push
        pkgs.curl
        pkgs.python3
        flutter.sdk
      ];
      run = ''
        : "''${ANDROID_HOME:?set ANDROID_HOME to an Android SDK}"
        FLUTTER_ROOT="$(flutter-root 2>/dev/null || dirname "$(dirname "$(readlink -f "$(command -v flutter)")")")"
        export FLUTTER_ROOT
        export JAVA_HOME='${pkgs.jdk17}'
        bash -euo pipefail ${script} "$@"
      '';
    };
in
{
  # The Android half's verifier against documents the signing tool has just
  # written with new keys, and against the committed ones the Mac reads too.
  android-verifier = check {
    tools = [
      pkgs.kotlin
      pkgs.jdk17
      parts.molt
    ];
    run = ''
      export CLASSPATH="${bouncycastle}:${junit}:${hamcrest}"
      export HOME=$TMPDIR
      cp -r ${../vectors} vectors
      chmod -R u+w vectors
      mkdir fresh
      molt keys keys > fresh/pin
      cp vectors/example.bin fresh/
      molt sign keys org.example.notes macos 41 1.4.0 fresh/example.bin
      mv fresh/update-macos.txt fresh/signed.txt
      kotlinc -no-reflect -classpath "$CLASSPATH" -d classes \
        ${kotlin}/main/kotlin/org/purplenoodlesoop/molt/Release.kt \
        ${kotlin}/test/kotlin/org/purplenoodlesoop/molt/ReleaseTest.kt
      for vectors in vectors fresh; do
        java -Dmolt.vectors=$PWD/$vectors \
          -cp "classes:$CLASSPATH:${pkgs.kotlin}/lib/kotlin-stdlib.jar" \
          org.junit.runner.JUnitCore org.purplenoodlesoop.molt.ReleaseTest
      done
    '';
  };

  test-installer = task {
    about = "Test the Mac's installer: what it accepts and all it refuses";
    on = "darwin";
    run = ''
      cd macos/installer
      /usr/bin/xcrun swift test
    '';
  };

  test-mac = task {
    about = "Build the example app, then let it update itself on this Mac, from a good release and from bad ones";
    on = "darwin";
    tools = [
      parts.molt
      parts.molt-push
      pkgs.curl
      pkgs.python3
      flutter.sdk
    ];
    run = ''
      FLUTTER_ROOT="$(flutter-root)"
      export FLUTTER_ROOT
      bash -euo pipefail test/mac.sh
    '';
  };

  test-android = onAndroid "Let the example app update itself" "test/android.sh";

  test-android-closed = onAndroid "Let one app wake another that is closed, with releases and with forged ones" "test/closed.sh";

  mac = job {
    system = "aarch64-darwin";
    machine = "xcode-27";
    runs = [
      "test-installer"
      "test-mac"
    ];
  };
}

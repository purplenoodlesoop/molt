{ pkgs, config, ... }:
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
in
{
  # The Android half's verifier against documents the signing tool has just
  # written with new keys, and against the committed ones the Mac reads too.
  flake.output.checks.android-verifier =
    pkgs.runCommand "molt-android-verifier"
      {
        nativeBuildInputs = [
          pkgs.kotlin
          pkgs.jdk17
          config.flake.packages.molt
        ];
        CLASSPATH = "${bouncycastle}:${junit}:${hamcrest}";
      }
      ''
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
        touch $out
      '';

  flake.output.checks.fmt = pkgs.runCommand "molt-fmt" { nativeBuildInputs = [ pkgs.nixfmt ]; } ''
    nixfmt --check ${../flake.nix} ${./.}/*.nix
    touch $out
  '';
}

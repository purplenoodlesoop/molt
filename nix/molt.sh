usage() {
  cat >&2 <<'TEXT'
molt keys DIRECTORY
  Make the two signing keys and print the line an app pins.

molt pin DIRECTORY
  Print that line again.

molt sign DIRECTORY APP PLATFORM BUILD VERSION FILE
  Write update-PLATFORM.txt beside FILE, signed with both keys.
  PLATFORM is macos or android; BUILD is the CFBundleVersion or versionCode
  that is in FILE.
TEXT
  exit 2
}

public() {
  openssl pkey -in "$1" -pubout -outform DER | tail -c "$2"
}

pin() {
  { printf 'molt/v1 keys\0'; public "$1/ed25519.pem" 32; public "$1/ml-dsa-65.pem" 1952; } |
    sha256sum | cut -d ' ' -f 1
}

signature() {
  printf '%s ' "$2"
  public "$1/$2.pem" "$3" | base64 -w 0
  printf ' '
  openssl pkeyutl -sign -rawin -inkey "$1/$2.pem" -in "$4" | base64 -w 0
  printf '\n'
}

refuse() {
  printf 'molt: %s\n' "$1" >&2
  exit 1
}

matches() {
  [[ "$2" =~ ^$3$ ]] || refuse "$1 cannot be '$2'"
}

case "${1:-} $#" in
  "keys 2")
    mkdir -p "$2"
    for algorithm in ed25519 ml-dsa-65; do
      [ ! -e "$2/$algorithm.pem" ] || refuse "$2 already holds a key"
    done
    umask 077
    openssl genpkey -algorithm ED25519 -out "$2/ed25519.pem"
    openssl genpkey -algorithm ML-DSA-65 -out "$2/ml-dsa-65.pem"
    pin "$2"
    ;;
  "pin 2")
    pin "$2"
    ;;
  "sign 7")
    keys="$2" app="$3" platform="$4" build="$5" version="$6" file="$7"
    name="$(basename "$file")"
    matches "the app" "$app" '[A-Za-z0-9._-]+'
    matches "the platform" "$platform" '(macos|android)'
    matches "the build" "$build" '[1-9][0-9]{0,17}'
    matches "the version" "$version" '[0-9A-Za-z.+-]+'
    matches "the file's name" "$name" '[A-Za-z0-9][A-Za-z0-9._-]*'
    out="$(dirname "$file")/update-$platform.txt"
    work="$(mktemp -d)"
    trap 'rm -rf "$work"' EXIT
    {
      printf 'app %s\nplatform %s\nbuild %s\n' "$app" "$platform" "$build"
      printf 'version %s\nfile %s\n' "$version" "$name"
      printf 'size %s\n' "$(stat -c %s "$file")"
      printf 'sha256 %s\n' "$(sha256sum "$file" | cut -d ' ' -f 1)"
    } > "$work/body"
    { printf 'molt/v1 release\0'; cat "$work/body"; } > "$work/message"
    {
      printf 'molt/v1 release\n'
      cat "$work/body"
      printf '\n'
      signature "$keys" ed25519 32 "$work/message"
      signature "$keys" ml-dsa-65 1952 "$work/message"
    } > "$work/document"
    mv "$work/document" "$out"
    printf '%s\n' "$out"
    ;;
  *)
    usage
    ;;
esac

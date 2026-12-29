# A sandboxed app updates itself on this Mac: build 1 is open when build 2 is
# published, hears of it, puts it in its own place and is opened again as build 2.
# Older and forged releases that a hostile service tells it of change nothing.
#
# macOS guards every app bundle that has been signed and opened, so this script
# never changes one: each build comes from a tree of its own and is signed by
# Xcode as its last step, and what gets spoilt is an archive.
#
# With MOLT_TEST_IDENTITY, a certificate's hash, and MOLT_TEST_TEAM, its team, the
# builds are signed with it instead of ad hoc.

work="$(mktemp -d /private/tmp/molt.XXXXXX)"
app=org.example.notes
platform=macos
suffix=.zip
place="$work/installed/notes.app"
stop_services() { :; }

running() {
  pgrep -f "^$place/Contents/MacOS/notes" || true
}

# shellcheck source=test/ending.sh
. test/ending.sh

finish() {
  trap '' INT TERM HUP
  stop_services
  end_app "$place" || { echo "$work is left, since it is in use" >&2; exit 1; }
  rm -rf "$work"
}
trap finish EXIT
trap 'exit 130' INT
trap 'exit 143' TERM HUP

installed() {
  /usr/bin/plutil -extract CFBundleVersion raw "$place/Contents/Info.plist"
}

mkdir -p "$work/installed" "$work/releases"
FLUTTER_XCODE_MOLT_KEY="$(molt keys "$work/keys")"
export FLUTTER_XCODE_MOLT_KEY
molt keys "$work/others" >/dev/null
# shellcheck source=test/services.sh
. test/services.sh
if [ -n "${MOLT_TEST_TEAM:-}" ]; then
  export FLUTTER_XCODE_DEVELOPMENT_TEAM="$MOLT_TEST_TEAM"
  export FLUTTER_XCODE_CODE_SIGN_IDENTITY="${MOLT_TEST_IDENTITY:?}"
  export FLUTTER_XCODE_CODE_SIGN_STYLE=Manual
  export FLUTTER_XCODE_ENABLE_HARDENED_RUNTIME=YES
fi

for build in 1 2 3; do
  tree="$work/trees/$build"
  mkdir -p "$tree"
  git ls-files -z | tar --null -T - -cf - | tar -xf - -C "$tree"
  (cd "$tree/example" && "$FLUTTER_ROOT/bin/flutter" build macos --release \
    --build-number="$build" --dart-define=EAGER=true \
    --dart-define=PUSH="http://127.0.0.1:$port/listen/$app/macos" \
    --dart-define=FILES="http://127.0.0.1:$files_port")
  /usr/bin/ditto -c -k --keepParent \
    "$tree/example/build/macos/Build/Products/Release/notes.app" "$work/releases/$build.zip"
done

/usr/bin/ditto -x -k "$work/releases/1.zip" "$work/installed"
serve_files
serve_push

/usr/bin/open -g "$place"
for _ in $(seq 60); do
  first="$(running)"
  [ -z "$first" ] || break
  sleep 0.5
done
echo "build $(installed) runs as $first"

# It has been open and listening for a while when the release comes.
sleep 5
prepare "$work/keys" 2
publish
becomes 2 20

for _ in $(seq 60); do
  second="$(running)"
  [ -z "$second" ] || [ "$second" = "$first" ] || break
  sleep 0.5
done
[ -n "$second" ] && [ "$second" != "$first" ] || { echo "it was not opened again" >&2; exit 1; }
/usr/bin/codesign --verify --deep --strict "$place"
/usr/bin/codesign -d --entitlements - --xml "$place" 2>/dev/null | grep -q com.apple.security.app-sandbox
echo "build 2 runs as $second"

prepare "$work/others" 3
! publish 2>/dev/null || { echo "the service took another's release" >&2; exit 1; }

# stays WHAT
stays() {
  whisper
  sleep 4
  if [ "$(installed)" != 2 ] || [ "$(running)" != "$second" ]; then
    echo "$1 was installed" >&2
    exit 1
  fi
  echo "refused: $1"
}

serve_hostile_push
prepare "$work/keys" 1
stays "an older release"
prepare "$work/others" 3
stays "a release signed by another"
prepare "$work/keys" 3
/usr/bin/sed -i '' 's/^build 3$/build 4/' "$stage/update-macos.txt"
stays "a document changed after it was signed"
asked="$(grep -c 'GET /notes.zip' "$work/requests")"
[ "$asked" = 1 ] || { echo "a file was fetched for a refused document" >&2; exit 1; }
prepare "$work/keys" 3
printf 'x' >> "$stage/notes.zip"
stays "a longer file"
prepare "$work/keys" 3
size="$(/usr/bin/stat -f %z "$stage/notes.zip")"
printf 'x' | dd of="$stage/notes.zip" bs=1 seek=$((size / 2)) conv=notrunc 2>/dev/null
stays "a file with one byte changed"
asked="$(grep -c 'GET /notes.zip' "$work/requests")"
[ "$asked" = 3 ] || { echo "the changed files were not even fetched" >&2; exit 1; }

# The service is back, and with it a good release.
serve_push
prepare "$work/keys" 3
publish
becomes 3 30

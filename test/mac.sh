# A sandboxed app updates itself on this Mac: build 1 finds build 2, puts it in
# its own place and is opened again as build 2. Older and forged releases that
# are offered next change nothing.

work="$(mktemp -d /private/tmp/molt.XXXXXX)"
app="$work/installed/notes.app"
feed="$work/feed"
stage="$work/stage"
port=48321
server=

running() {
  pgrep -f "^$app/Contents/MacOS/notes" || true
}

finish() {
  for process in $(running) $server; do
    kill "$process" 2>/dev/null || true
  done
  rm -rf "$work"
}
trap finish EXIT

installed() {
  /usr/bin/plutil -extract CFBundleVersion raw "$app/Contents/Info.plist"
}

(cd example && "$FLUTTER_ROOT/bin/flutter" build macos --release \
  --dart-define=EAGER=true --dart-define=FEED="http://127.0.0.1:$port/update-macos.txt")
built="$PWD/example/build/macos/Build/Products/Release/notes.app"
test -x "$built/Contents/XPCServices/org.example.notes.molt.xpc/Contents/MacOS/installer"

pin="$(molt keys "$work/keys")"
molt keys "$work/others" >/dev/null
mkdir -p "$work/installed" "$feed" "$stage"

# build NUMBER DESTINATION
build() {
  /usr/bin/ditto "$built" "$2"
  /usr/bin/plutil -replace CFBundleVersion -string "$1" "$2/Contents/Info.plist"
  /usr/bin/plutil -replace MoltKey -string "$pin" "$2/Contents/Info.plist"
  /usr/bin/codesign --force --sign - \
    --preserve-metadata=identifier,entitlements,flags "$2" 2>/dev/null
}

# prepare KEYS NUMBER: makes a release that nobody can see yet, so that it can be
# spoilt before the app finds it.
prepare() {
  rm -rf "$work/next"
  build "$2" "$work/next/notes.app"
  rm -f "$stage/notes.zip"
  /usr/bin/ditto -c -k --keepParent "$work/next/notes.app" "$stage/notes.zip"
  molt sign "$1" org.example.notes macos "$2" "1.$2" "$stage/notes.zip" >/dev/null
}

publish() {
  rm -f "$feed/update-macos.txt"
  cp "$stage/notes.zip" "$feed/"
  cp "$stage/update-macos.txt" "$work/document"
  mv "$work/document" "$feed/update-macos.txt"
}

build 1 "$app"
prepare "$work/keys" 2
publish
python3 -m http.server "$port" --bind 127.0.0.1 --directory "$feed" 2>"$work/requests" &
server=$!

/usr/bin/open -g "$app"
for _ in $(seq 300); do
  first="$(running)"
  [ -z "$first" ] || break
  sleep 0.1
done
echo "build $(installed) runs as $first"

for _ in $(seq 600); do
  second="$(running)"
  if [ "$(installed)" = 2 ] && [ -n "$second" ] && [ "$second" != "$first" ]; then
    break
  fi
  sleep 0.1
done
[ "$(installed)" = 2 ] || { echo "still build $(installed)" >&2; exit 1; }
[ -n "$second" ] && [ "$second" != "$first" ] || { echo "it was not opened again" >&2; exit 1; }
/usr/bin/codesign --verify --deep --strict "$app"
/usr/bin/codesign -d --entitlements - --xml "$app" 2>/dev/null | grep -q com.apple.security.app-sandbox
echo "build 2 runs as $second"

# stays WHAT
stays() {
  publish
  before="$(grep -c update-macos.txt "$work/requests")"
  for _ in $(seq 300); do
    [ "$(grep -c update-macos.txt "$work/requests")" -lt $((before + 2)) ] || break
    sleep 0.1
  done
  sleep 2
  if [ "$(installed)" != 2 ] || [ "$(running)" != "$second" ]; then
    echo "$1 was installed" >&2
    exit 1
  fi
  echo "refused: $1"
}

prepare "$work/keys" 1
stays "an older release"
prepare "$work/others" 3
stays "a release signed by another"
prepare "$work/keys" 3
printf 'x' >> "$stage/notes.zip"
stays "a longer file"
prepare "$work/keys" 3
size="$(/usr/bin/stat -f %z "$stage/notes.zip")"
printf 'x' | dd of="$stage/notes.zip" bs=1 seek=$((size / 2)) conv=notrunc 2>/dev/null
stays "a file with one byte changed"
prepare "$work/keys" 3
/usr/bin/sed -i '' 's/^build 3$/build 4/' "$stage/update-macos.txt"
stays "a document changed after it was signed"

prepare "$work/keys" 3
publish
for _ in $(seq 600); do
  [ "$(installed)" != 3 ] || break
  sleep 0.1
done
[ "$(installed)" = 3 ] || { echo "a good release after bad ones was not installed" >&2; exit 1; }
echo "build 3 is installed after all"

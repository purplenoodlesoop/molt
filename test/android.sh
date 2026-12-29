# The example app updates itself in a running emulator, in the way a phone does:
# build 1 finds build 2 and hands it to Android's package installer. Older and
# forged releases that are offered next change nothing.

work="$(mktemp -d)"
feed="$work/feed"
stage="$work/stage"
port=48322
app=org.example.notes
server=
phone=("$ANDROID_HOME/platform-tools/adb" -s "${1:?name the emulator, as adb devices does}")

finish() {
  "${phone[@]}" uninstall "$app" >/dev/null 2>&1 || true
  [ -z "$server" ] || kill "$server" 2>/dev/null || true
  rm -rf "$work"
}
trap finish EXIT

installed() {
  "${phone[@]}" shell dumpsys package "$app" | sed -n 's/^ *versionCode=\([0-9]*\).*/\1/p' | head -1
}

mkdir -p "$feed" "$stage"
MOLT_KEY="$(molt keys "$work/keys")"
export MOLT_KEY
molt keys "$work/others" >/dev/null
for build in 1 2 3; do
  (cd example && "$FLUTTER_ROOT/bin/flutter" build apk --release --target-platform android-arm64 \
    --build-number="$build" --dart-define=EAGER=true \
    --dart-define=FEED="http://10.0.2.2:$port/update-android.txt")
  cp example/build/app/outputs/flutter-apk/app-release.apk "$work/$build.apk"
done

# prepare KEYS NUMBER: makes a release that nobody can see yet, so that it can be
# spoilt before the app finds it.
prepare() {
  cp "$work/$2.apk" "$stage/notes.apk"
  molt sign "$1" "$app" android "$2" "1.$2" "$stage/notes.apk" >/dev/null
}

publish() {
  rm -f "$feed/update-android.txt"
  cp "$stage/notes.apk" "$feed/"
  cp "$stage/update-android.txt" "$work/document"
  mv "$work/document" "$feed/update-android.txt"
}

# becomes NUMBER
becomes() {
  for _ in $(seq 120); do
    [ "$(installed)" != "$1" ] || return 0
    sleep 0.5
  done
  echo "still build $(installed), not $1" >&2
  exit 1
}

open() {
  "${phone[@]}" shell am start -W -n "$app/.MainActivity" >/dev/null
}

# stays WHAT
stays() {
  publish
  open
  before="$(grep -c update-android.txt "$work/requests")"
  for _ in $(seq 120); do
    [ "$(grep -c update-android.txt "$work/requests")" -lt $((before + 2)) ] || break
    sleep 0.5
  done
  sleep 3
  [ "$(installed)" = 2 ] || { echo "$1 was installed" >&2; exit 1; }
  echo "refused: $1"
}

prepare "$work/keys" 2
publish
python3 -m http.server "$port" --bind 127.0.0.1 --directory "$feed" 2>"$work/requests" &
server=$!
"${phone[@]}" install -r "$work/1.apk" >/dev/null
"${phone[@]}" shell appops set "$app" REQUEST_INSTALL_PACKAGES allow
open
becomes 2
echo "build 2 is installed"

prepare "$work/keys" 1
stays "an older release"
prepare "$work/others" 3
stays "a release signed by another"
prepare "$work/keys" 3
printf 'x' >> "$stage/notes.apk"
stays "a longer file"
prepare "$work/keys" 3
sed -i.old 's/^build 3$/build 4/' "$stage/update-android.txt"
stays "a document changed after it was signed"

prepare "$work/keys" 3
publish
open
becomes 3
echo "build 3 is installed after all"

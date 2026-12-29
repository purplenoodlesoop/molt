# The example app updates itself in a running emulator, in the way a phone does:
# build 1 is open when build 2 is published, hears of it and hands it to Android's
# package installer. Older and forged releases that a hostile service tells it of
# change nothing.

work="$(mktemp -d)"
app=org.example.notes
platform=android
suffix=.apk
stop_services() { :; }
phone=("$ANDROID_HOME/platform-tools/adb" -s "${1:?name the emulator, as adb devices does}")

finish() {
  "${phone[@]}" uninstall "$app" >/dev/null 2>&1 || true
  stop_services
  rm -rf "$work"
}
trap finish EXIT

installed() {
  "${phone[@]}" shell dumpsys package "$app" | sed -n 's/^ *versionCode=\([0-9]*\).*/\1/p' | head -1
}

mkdir -p "$work/releases"
MOLT_KEY="$(molt keys "$work/keys")"
export MOLT_KEY
molt keys "$work/others" >/dev/null
# shellcheck source=test/services.sh
. test/services.sh
for build in 1 2 3; do
  (cd example && "$FLUTTER_ROOT/bin/flutter" build apk --release --target-platform android-arm64 \
    --build-number="$build" --dart-define=EAGER=true \
    --dart-define=PUSH="http://10.0.2.2:$port/listen/$app/android" \
    --dart-define=FILES="http://10.0.2.2:$files_port")
  cp example/build/app/outputs/flutter-apk/app-release.apk "$work/releases/$build.apk"
done

open() {
  "${phone[@]}" shell am start -W -n "$app/.MainActivity" >/dev/null
}

serve_files
serve_push
"${phone[@]}" install -r "$work/releases/1.apk" >/dev/null
"${phone[@]}" shell appops set "$app" REQUEST_INSTALL_PACKAGES allow
open
# It has been open and listening for a while when the release comes.
sleep 5
prepare "$work/keys" 2
publish
becomes 2 60

# stays WHAT
stays() {
  open
  whisper
  sleep 5
  [ "$(installed)" = 2 ] || { echo "$1 was installed" >&2; exit 1; }
  echo "refused: $1"
}

serve_hostile_push
prepare "$work/keys" 1
stays "an older release"
prepare "$work/others" 3
stays "a release signed by another"
prepare "$work/keys" 3
sed -i.old 's/^build 3$/build 4/' "$stage/update-android.txt"
stays "a document changed after it was signed"
prepare "$work/keys" 3
printf 'x' >> "$stage/notes.apk"
stays "a longer file"

# In the background it hears nothing, and all of it once it is in front again.
serve_push
"${phone[@]}" shell input keyevent KEYCODE_HOME
sleep 2
prepare "$work/keys" 3
publish
sleep 5
[ "$(installed)" = 2 ] || { echo "it was updated in the background" >&2; exit 1; }
open
becomes 3 60

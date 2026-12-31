# The example app updates itself in a running emulator, and from Android 12 on
# nobody touches it: a release is fetched while the app is in front, goes in once
# it is not, and the app's service runs again after it. Older and forged releases
# that a hostile service tells it of change nothing, and where Android wants the
# owner's yes, as Android 11 always does, it waits for them.

work="$(mktemp -d)"
app=org.example.notes
platform=android
suffix=.apk
stop_services() { :; }
phone=("$ANDROID_HOME/platform-tools/adb" -s "${1:?name the emulator, as adb devices does}")
case "$("${phone[@]}" shell getprop ro.product.cpu.abi)" in
  x86_64*) processor=android-x64 ;;
  *) processor=android-arm64 ;;
esac

finish() {
  "${phone[@]}" uninstall "$app" >/dev/null 2>&1 || true
  stop_services
  rm -rf "$work"
}
trap finish EXIT

fail() {
  echo "$1" >&2
  exit 1
}

installed() {
  "${phone[@]}" shell dumpsys package "$app" | sed -n 's/^ *versionCode=\([0-9]*\).*/\1/p' | head -1
}

mkdir -p "$work/releases"
MOLT_KEY="$(molt keys "$work/keys")"
export MOLT_KEY
molt keys "$work/others" >/dev/null
# shellcheck source=test/services.sh
. test/services.sh
for build in 1 2 3 4; do
  (cd example && "$FLUTTER_ROOT/bin/flutter" build apk --release --target-platform "$processor" \
    --build-number="$build" \
    --dart-define=PUSH="http://10.0.2.2:$port/listen/$app/android" \
    --dart-define=FILES="http://10.0.2.2:$files_port")
  cp example/build/app/outputs/flutter-apk/app-release.apk "$work/releases/$build.apk"
done

open() {
  "${phone[@]}" shell am start -W -n "$app/.MainActivity" >/dev/null
}

leave() {
  "${phone[@]}" shell input keyevent KEYCODE_HOME
}

in_front() {
  "${phone[@]}" shell dumpsys activity activities | grep -E ' (top)?ResumedActivity[=:]' | head -1
}

fetched() {
  grep -c 'GET /notes.apk' "$work/requests" || true
}

# fetches NUMBER: waits until so many files were asked for, in all.
fetches() {
  local since=$SECONDS
  until [ "$(fetched)" = "$1" ]; do
    [ $((SECONDS - since)) -lt 30 ] || fail "$(fetched) files were fetched, not $1"
    sleep 0.2
  done
}

# is_kept WHEN: the service runs, in front of nobody.
is_kept() {
  local since=$SECONDS
  until "${phone[@]}" shell dumpsys activity services "$app" | grep -q 'isForeground=true'; do
    [ $((SECONDS - since)) -lt 20 ] || fail "the service does not run $1"
    sleep 0.2
  done
  case "$(in_front)" in *"$app"*) fail "the app came to the front $1" ;; esac
  echo "the service runs $1"
}

# remains NUMBER WHY
remains() {
  sleep 6
  [ "$(installed)" = "$1" ] || fail "build $(installed) was installed: $2"
  echo "still build $1: $2"
}

# is_asked: a tap brings up Android's question.
is_asked() {
  case "$(in_front)" in *"$app"*) ;; *) fail "a question came unasked: $(in_front)" ;; esac
  "${phone[@]}" shell input tap 500 1000
  local since=$SECONDS
  until in_front | grep -q packageinstaller; do
    [ $((SECONDS - since)) -lt 20 ] || fail "no question came: $(in_front)"
    sleep 0.2
  done
  echo "whoever taps is asked"
}

android="$("${phone[@]}" shell getprop ro.build.version.sdk)"
serve_files
serve_push
"${phone[@]}" install -r "$work/releases/1.apk" >/dev/null
"${phone[@]}" shell appops set "$app" REQUEST_INSTALL_PACKAGES allow
open
# It has been open and listening for a while when the release comes.
sleep 5
prepare "$work/keys" 2
publish
if [ "$android" -lt 31 ]; then
  sleep 3
  leave
  remains 1 "this Android asks each time"
  [ "$(fetched)" = 0 ] || fail "a file was fetched for nobody"
  open
  sleep 3
  is_asked
  exit
fi
fetches 1
remains 1 "the owner looks at the app"
leave
becomes 2 60
is_kept "after an update that came when the owner left"

# stays WHAT
stays() {
  open
  whisper
  sleep 3
  leave
  remains 2 "$1 is refused"
}

serve_hostile_push
prepare "$work/keys" 1
stays "an older release"
prepare "$work/others" 3
stays "a release signed by another"
prepare "$work/keys" 3
sed -i.old 's/^build 3$/build 4/' "$stage/update-android.txt"
stays "a document changed after it was signed"
[ "$(fetched)" = 1 ] || fail "a file was fetched for a refused document"
prepare "$work/keys" 3
printf 'x' >> "$stage/notes.apk"
stays "a longer file"

# The service keeps the app running in the background, and there it listens.
serve_push
open
sleep 2
leave
sleep 5
prepare "$work/keys" 3
publish
becomes 3 60
is_kept "after an update that came in the background"

# Where another installer owns the app, as it can from Android 14 on, Android
# asks. That is found out once.
[ "$android" -ge 34 ] || exit 0
"${phone[@]}" uninstall "$app" >/dev/null
"${phone[@]}" push "$work/releases/3.apk" /data/local/tmp/notes.apk >/dev/null
"${phone[@]}" shell pm install --update-ownership -i com.android.shell /data/local/tmp/notes.apk >/dev/null
"${phone[@]}" shell rm /data/local/tmp/notes.apk
"${phone[@]}" shell appops set "$app" REQUEST_INSTALL_PACKAGES allow
# Android has a rule of its own against silent updates in a row.
sleep 65
open
sleep 5
before="$(fetched)"
prepare "$work/keys" 4
publish
fetches $((before + 1))
for _ in 1 2 3; do
  leave
  sleep 3
  open
  sleep 3
done
remains 3 "Android wants the owner's yes"
[ "$(fetched)" = $((before + 1)) ] || fail "the file was fetched again"
is_asked

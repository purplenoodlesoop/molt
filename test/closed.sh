# Two apps in a running emulator with Android 12 or later: one is awake, with a
# service that keeps it running, and the other is closed. A release of the closed
# one goes in with nobody opening it. What is older, forged or signed by another
# changes nothing, whoever brings it, and an app that was stopped in the settings
# stays stopped.

work="$(mktemp -d)"
app=org.example.tasks
awake=org.example.notes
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
  "${phone[@]}" uninstall "$awake" >/dev/null 2>&1 || true
  stop_services
  rm -rf "$work"
}
trap finish EXIT

fail() {
  echo "$1" >&2
  "${phone[@]}" logcat -d -s molt flutter AndroidRuntime JobScheduler | tail -n 60 >&2
  exit 1
}

mkdir -p "$work/releases"
MOLT_KEY="$(molt keys "$work/keys")"
export MOLT_KEY
molt keys "$work/others" >/dev/null
# shellcheck source=test/services.sh
. test/services.sh
export MOLT_LISTEN="http://10.0.2.2:$port/listen"
printf '{"%s":"%s","%s":"%s"}' "$app" "$MOLT_KEY" "$awake" "$MOLT_KEY" > "$work/apps.json"

# build ID NUMBER KEEPS WATCHES
build() {
  (cd example && NOTES_ID="$1" NOTES_KEEPS="$3" "$FLUTTER_ROOT/bin/flutter" build apk --release \
    --target-platform "$processor" --build-number="$2" --dart-define=WATCHES="$4" \
    --dart-define=PUSH="$MOLT_LISTEN/$1/android" --dart-define=FILES="http://10.0.2.2:$files_port")
  cp example/build/app/outputs/flutter-apk/app-release.apk "$5"
}
build "$awake" 1 true true "$work/awake.apk"
for number in 1 2 3 4 5; do
  build "$app" "$number" false false "$work/releases/$number.apk"
done

installed() {
  "${phone[@]}" shell dumpsys package "$app" | sed -n 's/^ *versionCode=\([0-9]*\).*/\1/p' | head -1
}

open() {
  "${phone[@]}" shell am start -W -n "$1/org.example.notes.MainActivity" >/dev/null
}

leave() {
  "${phone[@]}" shell input keyevent KEYCODE_HOME
  sleep 2
}

runs() {
  "${phone[@]}" shell pidof "$1" >/dev/null
}

# Android ends a process that nobody looks at in the same way when it needs the room.
close() {
  "${phone[@]}" shell am kill "$app"
  local since=$SECONDS
  while runs "$app"; do
    [ $((SECONDS - since)) -lt 20 ] || fail "$app does not end"
    sleep 0.5
    "${phone[@]}" shell am kill "$app"
  done
}

fetched() {
  grep -c 'GET /notes.apk' "$work/requests" || true
}

nobody_saw_it() {
  case "$("${phone[@]}" shell dumpsys activity activities | grep -E ' (top)?ResumedActivity[=:]')" in
    *"$app"*) fail "$app came to the front" ;;
  esac
  ! "${phone[@]}" shell dumpsys notification --noredact | grep -q "pkg=$app" || fail "$app shows a notification"
}

# remains NUMBER WHY
remains() {
  sleep 6
  [ "$(installed)" = "$1" ] || fail "build $(installed) was installed: $2"
  echo "still build $1: $2"
}

# Any app on the phone may send this, and here it is the shell.
hand() {
  # Command substitution drops trailing newlines. Keep the one in the signed document.
  local document
  document=$(cat "$1"; printf x)
  "${phone[@]}" shell "am broadcast -a org.purplenoodlesoop.molt.TOLD \
    -n $app/org.purplenoodlesoop.molt.Told --es document '${document%x}'" >/dev/null
}

"${phone[@]}" logcat -c
serve_files
serve_push
"${phone[@]}" install -r "$work/awake.apk" >/dev/null
"${phone[@]}" install -r "$work/releases/1.apk" >/dev/null
"${phone[@]}" shell appops set "$app" REQUEST_INSTALL_PACKAGES allow
open "$app"
sleep 3
leave
open "$awake"
sleep 3
leave
close

prepare "$work/keys" 2
publish
becomes 2 60
nobody_saw_it
[ "$(fetched)" = 1 ] || fail "$(fetched) files were fetched for one release"
echo "a closed app is replaced"

close
serve_hostile_push
# refuses WHAT
refuses() {
  whisper
  hand "$stage/update-android.txt"
  remains 2 "$1 is refused"
  [ "$(fetched)" = 1 ] || fail "a file was fetched for $1"
}
prepare "$work/keys" 1
refuses "an older release"
prepare "$work/others" 3
refuses "a release signed by another"
prepare "$work/keys" 3
sed -i.old 's/^build 3$/build 4/' "$stage/update-android.txt"
refuses "a document changed after it was signed"
hand /dev/null
remains 2 "nothing is refused"

serve_push
"${phone[@]}" shell am force-stop "$app"
prepare "$work/keys" 3
publish
remains 2 "its owner stopped it"
! runs "$app" || fail "an app that was stopped runs"
open "$app"
sleep 3
leave
becomes 3 60

# Android refuses silent updates of one app that follow each other within half a minute.
sleep 35
close
"${phone[@]}" shell am force-stop "$awake"
prepare "$work/keys" 4
publish
remains 3 "no app is awake"
open "$awake"
leave
becomes 4 60
nobody_saw_it
echo "an app that is awake again brings what it missed"

sleep 35
open "$app"
sleep 3
leave
# Frozen by now, with all that was open in it.
sleep 15
prepare "$work/keys" 5
publish
becomes 5 60
nobody_saw_it
echo "an app that was left a while ago is replaced"

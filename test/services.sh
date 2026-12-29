# What an app needs to update itself, on this machine: the push service, or a
# hostile one in its place, and the files. Uses work, keys, app and platform.

port=48321
files_port=48322
files="$work/files"
stage="$work/stage"
push=
files_server=

mkdir -p "$files" "$stage"
printf '{"%s":"%s"}' "$app" "$(molt pin "$work/keys")" > "$work/apps.json"

serve_files() {
  python3 -m http.server "$files_port" --bind 127.0.0.1 --directory "$files" 2>"$work/requests" &
  files_server=$!
}

stop_push() {
  [ -z "$push" ] || { kill "$push" && wait "$push"; } 2>/dev/null || true
}

serve_push() {
  stop_push
  molt-push --port "$port" --apps "$work/apps.json" --folder "$work/kept" 2>>"$work/push.log" &
  push=$!
  answers
}

serve_hostile_push() {
  stop_push
  python3 -I test/hostile.py "$port" 2>/dev/null &
  push=$!
  answers
}

answers() {
  until (exec 3<>"/dev/tcp/127.0.0.1/$port") 2>/dev/null; do sleep 0.1; done
}

stop_services() {
  stop_push
  [ -z "$files_server" ] || kill "$files_server" 2>/dev/null || true
}

# prepare KEYS NUMBER: makes a release that nobody can see yet, so that it can be
# spoilt before the app hears of it.
prepare() {
  rm -rf "${stage:?}"/*
  cp "$work/releases/$2$suffix" "$stage/notes$suffix"
  molt sign "$1" "$app" "$platform" "$2" "1.$2" "$stage/notes$suffix" >/dev/null
}

publish() {
  cp "$stage/notes$suffix" "$files/"
  molt publish "$stage/update-$platform.txt" "http://127.0.0.1:$port"
}

# Tells the app of it without asking whether it is right, once the app listens.
whisper() {
  cp "$stage/notes$suffix" "$files/"
  curl --silent --fail --retry 60 --retry-delay 1 --data-binary "@$stage/update-$platform.txt" \
    "http://127.0.0.1:$port/"
}

# becomes NUMBER SECONDS
becomes() {
  local since=$SECONDS
  until [ "$(installed)" = "$1" ]; do
    [ $((SECONDS - since)) -lt "$2" ] || { echo "still build $(installed), not $1" >&2; exit 1; }
    sleep 0.2
  done
  echo "build $1 is installed $((SECONDS - since)) s after it was published"
}

# How the Mac's test ends, however it does. After an install the installer's
# helper waits until the app has quit and opens it again, so a folder that is
# deleted too early leaves the person at this Mac with an app that cannot open.

# What will open the app at $1 again: the helper, and `open` once it became that.
reopening() {
  pgrep -f "( molt [0-9]+|^/usr/bin/open( -g)?) $1" || true
}

# The app at $1 and its installer.
copies() {
  pgrep -f "^$1/Contents/" || true
}

# end_app PLACE: returns once nothing of the app at PLACE runs and nothing will
# open it. The helper gives up after a minute, so it gets that long to do its
# work. A system that was asked to open an app takes a moment, which is why it
# has to be quiet for three seconds.
end_app() {
  local place="$1" since=$SECONDS quiet=0 found
  while [ "$quiet" -lt 15 ]; do
    if [ $((SECONDS - since)) -ge 90 ]; then
      echo "something of $place still runs: $(reopening "$place") $(copies "$place")" >&2
      return 1
    fi
    if [ -n "$(reopening "$place")" ]; then
      quiet=0
    else
      found="$(copies "$place")"
      if [ -n "$found" ]; then
        quiet=0
        # One that has not gone after ten seconds is not asked any more.
        if [ $((SECONDS - since)) -lt 10 ]; then
          xargs kill <<<"$found" 2>/dev/null || true
        else
          xargs kill -9 <<<"$found" 2>/dev/null || true
        fi
      else
        quiet=$((quiet + 1))
      fi
    fi
    sleep 0.2
  done
}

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

molt publish DOCUMENT SERVER
  Tell the push service at SERVER, https://updates.example.org, of the release
  in DOCUMENT, so that every open app hears of it. FILE has to be where the
  apps download it from by then.

molt notarize APP TEAM OUT.zip
  Let Apple notarize APP, a built .app, and write it with Apple's ticket as
  OUT.zip. It is signed with the Developer ID of TEAM, whose account Xcode has
  to know. Takes minutes, and a Mac.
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

# notarize APP TEAM WORK: leaves the app in WORK/notarized.
#
# Xcode notarizes with the account it is signed in to, so nobody has to keep a
# password for it, but it takes only an archive of its own. This makes one.
notarize() {
  local app="$1" team="$2" work="$3" name tries=0 key
  name="$(basename "$app" .app)"
  local archive="$work/$name.xcarchive" plist="$work/$name.xcarchive/Info.plist"
  mkdir -p "$archive/Products/Applications"
  /usr/bin/ditto "$app" "$archive/Products/Applications/$name.app"
  local put=(/usr/bin/plutil -insert)
  /usr/bin/plutil -create xml1 "$plist"
  "${put[@]}" ArchiveVersion -integer 2 "$plist"
  "${put[@]}" Name -string "$name" "$plist"
  "${put[@]}" SchemeName -string "$name" "$plist"
  "${put[@]}" CreationDate -date "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$plist"
  "${put[@]}" ApplicationProperties -dictionary "$plist"
  "${put[@]}" ApplicationProperties.ApplicationPath -string "Applications/$name.app" "$plist"
  "${put[@]}" ApplicationProperties.Team -string "$team" "$plist"
  "${put[@]}" ApplicationProperties.SigningIdentity -string "Developer ID Application" "$plist"
  for key in CFBundleIdentifier CFBundleShortVersionString CFBundleVersion; do
    "${put[@]}" "ApplicationProperties.$key" -string \
      "$(/usr/bin/plutil -extract "$key" raw "$app/Contents/Info.plist")" "$plist"
  done

  plist="$work/upload.plist"
  /usr/bin/plutil -create xml1 "$plist"
  "${put[@]}" method -string developer-id "$plist"
  "${put[@]}" destination -string upload "$plist"
  "${put[@]}" signingStyle -string automatic "$plist"
  "${put[@]}" teamID -string "$team" "$plist"
  if ! /usr/bin/xcodebuild -exportArchive -archivePath "$archive" -exportOptionsPlist "$plist" \
    -exportPath "$work/upload" -allowProvisioningUpdates >"$work/log" 2>&1; then
    cat "$work/log" >&2
    refuse "Xcode could not send $name to Apple"
  fi

  printf 'molt: Apple is looking at %s\n' "$name" >&2
  until /usr/bin/xcodebuild -exportNotarizedApp -archivePath "$archive" \
    -exportPath "$work/notarized" >"$work/log" 2>&1; do
    tries=$((tries + 1))
    if ! grep -q "is processing" "$work/log" || [ "$tries" -ge 180 ]; then
      cat "$work/log" >&2
      refuse "Apple did not notarize $name"
    fi
    sleep 20
  done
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
  "publish 3")
    [ -f "$2" ] || refuse "there is no document at $2"
    answer="$(
      curl --silent --show-error --max-time 60 --retry 5 --retry-connrefused \
        --header 'content-type: text/plain' --data-binary "@$2" "${3%/}/publish"
    )" || refuse "$3 did not answer"
    [ "$answer" = accepted ] ||
      refuse "$3 did not accept it: the pin it has for the app must be that of the keys, and the build newer than the last"
    ;;
  "notarize 4")
    [ -x /usr/bin/xcodebuild ] || refuse "this needs a Mac with Xcode"
    [ -d "$2/Contents" ] || refuse "there is no app at $2"
    matches "the team" "$3" '[A-Z0-9]{10}'
    work="$(mktemp -d)"
    trap 'rm -rf "$work"' EXIT
    notarize "$2" "$3" "$work"
    app="$work/notarized/$(basename "$2")"
    /usr/bin/xcrun stapler validate "$app" >&2
    /usr/sbin/spctl --assess --type execute "$app"
    /usr/bin/ditto -c -k --keepParent "$app" "$work/app.zip"
    mv "$work/app.zip" "$4"
    printf '%s\n' "$4"
    ;;
  *)
    usage
    ;;
esac

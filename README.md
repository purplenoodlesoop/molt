# molt

An app replaces itself with a newer release that its owner signed. For Flutter apps on the Mac and on Android.

It looks at one address for a signed document, downloads the file the document names, checks it, and installs it. On the Mac the app is replaced and opened again without anyone doing anything, in or out of the App Sandbox. On Android it goes to the package installer.

## What holds, whatever the server does

The server, the network and everything they send may be hostile. So may the app itself on a Mac, where a sandboxed app talks to an installer outside its sandbox.

1. Nothing is installed that the owner's two keys did not both sign: Ed25519 and ML-DSA-65. The app pins one digest over both.
2. Nothing is installed that is not newer than what is there. An old release, though rightly signed, is refused.
3. A release is for one app and one platform, and its build number is the one inside the file.
4. The bytes that were checked are the bytes that are installed. On the Mac the installer checks a copy of its own; on Android they are hashed on their way into the installer.
5. The Mac's installer can do one thing: put a newer signed release in the place of the app it sits in. The app cannot make it do another.
6. A refusal leaves the app as it was and does not say which check failed. The reason is in the system log, under `molt`.

What a hostile server can do: withhold a new release, and see when an app asks.

Whoever has the two private keys can replace the app on every device. A new release may pin new keys; the release that brings them is signed with the old ones.

## Making the keys, once

```sh
nix run .#molt -- keys /path/outside/any/repo
```

It prints the pin, 64 characters. Keep the directory where releases are signed, and a copy where it cannot be lost: without it no installed app takes another update.

## Putting it into an app

1. In `pubspec.yaml`:

   ```yaml
   molt:
     git: https://github.com/purplenoodlesoop/molt.git
   ```

2. Bind the store in the root scope, and say where the releases are:

   ```dart
   Scope(overrides: {
     updateFeed.overrideWith(Store.accum((_) => Feed(Uri.parse(
       "https://example.org/releases/latest/update-${Platform.operatingSystem}.txt",
     )))),
     update,
   })
   ```

   `context.state(update)` says where things stand, and `updateWanted` installs what is there. On the Mac that also happens by itself once nobody has touched it for ten minutes; override `updateUnattended` to decide otherwise. On Android it waits for `updateWanted`, because an install closes the app.

3. Android, inside `<application>` of the manifest:

   ```xml
   <meta-data android:name="molt.key" android:value="THE PIN"/>
   ```

4. Mac, in `Info.plist`, `MoltKey` with the pin; and at the end of the script phase that runs `macos_assemble.sh embed`:

   ```sh
   && cd .. && "$FLUTTER_ROOT/bin/dart" run molt:embed
   ```

   A sandboxed app also needs `com.apple.security.network.client`. `CFBundleVersion` has to be a whole number.

5. For people who download the Mac app with a browser, let Apple notarize it. This signs it with your Developer ID through the account Xcode knows, and works for any `.app`:

   ```sh
   molt notarize build/notes.app YOURTEAMID dist/notes-macos.zip
   ```

6. In the release task, after the APK or the zipped `.app` (`ditto -c -k --keepParent`) is built and signed as ever:

   ```sh
   molt sign "$MOLT_KEYS" org.example.notes macos "$build" "$version" dist/notes-macos.zip
   ```

   Upload the file and the `update-macos.txt` it writes, side by side. `$build` is the `CFBundleVersion`, or the `versionCode` that is really in the APK: with `--split-per-abi` Flutter adds 2000 to it for arm64.

`example/` is an app wired like this.

## Limits

- The Mac needs macOS 26 to check ML-DSA-65. On an older one every release is refused.
- The app has to be where its user may write, as in `/Applications` for an administrator.
- macOS lets only a program of the same team change a notarised app that has been opened; others need the App Management permission. The installer is signed with the app's own certificate, so sign releases with one.
- Android asks the owner to allow the app to install apps, once, and may ask again for each update. From Android 12 it can do without the second question.

## Tests

```sh
nix flake check              # finding, downloading, waiting, failing; Android's verifier on fresh documents
nix run .#test-installer     # the Mac's installer and all it refuses
nix run .#test-mac           # a sandboxed app updates itself on this Mac
                             # MOLT_TEST_IDENTITY and MOLT_TEST_TEAM sign it with a certificate
nix run .#test-android -- emulator-5554
```

## Licence

[MIT](LICENSE)

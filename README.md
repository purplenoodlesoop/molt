# molt

An app replaces itself with a newer release that its owner signed. For Flutter apps on the Mac and on Android.

While an app is open it listens to a small push service, which tells it of a new release the moment that one is published: a signed document that names a file. The app checks the document, downloads the file, checks that too, and installs it. On the Mac the app is replaced and opened again without anyone doing anything, in or out of the App Sandbox. On Android it goes to the package installer.

## What holds, whatever the server does

The server, the network and everything they send may be hostile. So may the app itself on a Mac, where a sandboxed app talks to an installer outside its sandbox.

1. Nothing is installed that the owner's two keys did not both sign: Ed25519 and ML-DSA-65. The app pins one digest over both.
2. Nothing is installed that is not newer than what is there. An old release, though rightly signed, is refused.
3. A release is for one app and one platform, and its build number is the one inside the file.
4. The bytes that were checked are the bytes that are installed. On the Mac the installer checks a copy of its own; on Android they are hashed on their way into the installer.
5. The Mac's installer can do one thing: put a newer signed release in the place of the app it sits in. The app cannot make it do another.
6. A refusal leaves the app as it was and does not say which check failed. The reason is in the system log, under `molt`.

A hostile push service can withhold a new release, or tell of an older one that the app then refuses. It sees which addresses listen for which app and for how long, because an open connection cannot hide that, and it decides when an app downloads a file, although only one that the owner signed as a newer release. Whoever has the files can withhold them and see who downloads them. None of them can make an app install anything that the owner did not sign.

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

2. Bind the store in the root scope, and say where the push service is and where the files of releases are:

   ```dart
   Scope(overrides: {
     updateFeed.overrideWith(Store.accum((_) => Feed(
       push: Uri.parse(
         "https://updates.example.org/listen/org.example.notes/${Platform.operatingSystem}",
       ),
       files: Uri.parse("https://example.org/releases/latest"),
     ))),
     update,
   })
   ```

   `context.state(update)` says where things stand, and `updateWanted` installs what is there. On the Mac that also happens by itself once nobody has touched it for ten minutes. An app that must not be cut off in the middle of something overrides `updateFree` with a `Store<bool>` that is false for as long as that lasts. On Android it waits for `updateWanted`, because an install closes the app.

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

   Upload the file to where the apps look for files, and once it can be downloaded there, tell the open apps of it with the `update-macos.txt` that `molt sign` wrote:

   ```sh
   molt publish dist/update-macos.txt https://updates.example.org
   ```

   Versions of molt before 0.2 look for `update-macos.txt` beside the file every half hour, so while such apps are around, upload it too. `$build` is the `CFBundleVersion`, or the `versionCode` that is really in the APK: with `--split-per-abi` Flutter adds 2000 to it for arm64.

`example/` is an app wired like this.

## How an app hears of a release

It opens one connection to the push service and keeps it. The service answers with the newest document that it has and then sends each newer one as soon as it has accepted it, so an app that was closed or offline has missed nothing once it is back. Nothing is asked at intervals. The only waits are those that are about time itself:

- When the connection breaks, the app opens it again after about two seconds, and after twice as long each further time, up to five minutes, less a part by chance so that not all apps return at once. It does not wait when the system says that the network is back or the Mac has woken, or when the app comes to the front.
- The service sends an empty line every 30 seconds, because a proxy such as Cloudflare's ends a connection that is silent for about 100. An app that hears nothing for 75 seconds takes the connection for dead.
- With a release at hand, an app on the Mac asks the system how long nobody has touched it and sleeps for what is left of the ten minutes. If somebody was there meanwhile it sleeps once more, which makes one question in ten minutes at most, and none without a release.
- An install that failed or that the app put off is tried again after ten minutes. One that was refused waits for another release.

On Android the connection is closed while the app is in the background, where it could only cost battery.

The connection is an HTTP response that does not end, in the form of [server-sent events](https://html.spec.whatwg.org/multipage/server-sent-events.html). News go in one direction only, so a WebSocket would add nothing, and proxies pass this type on without holding it back, over HTTP/1.1 and HTTP/2 alike. `curl -N` shows it.

## Running the push service

It is a program in [Kelp](https://github.com/purplenoodlesoop/kelp), in `server/`, which holds the newest document of each app and platform and nothing else. It takes a document only when the keys in it have the pin configured for the app, both signatures hold, and its build is newer than the last. That is why publishing needs no password: whoever cannot sign a release has nothing to publish, and the service has no secret to lose. A refusal says only that it is one, and the reason stands in the service's log.

```nix
{
  imports = [ molt.nixosModules.default ];

  services.molt-push = {
    enable = true;
    apps."org.example.notes" = "THE PIN";
  };

  services.nginx.recommendedProxySettings = true;
  services.nginx.virtualHosts."updates.example.org" = {
    enableACME = true;
    forceSSL = true;
    extraConfig = "access_log off;";
    locations."/".proxyPass = "http://127.0.0.1:8655";
  };
}
```

It listens on this machine alone, so that a reverse proxy does TLS. The proxy has to say in a header who asks, since each address may have 64 connections at once; `originHeader` names that header, `x-forwarded-for` unless you say otherwise and `cf-connecting-ip` behind Cloudflare. There may be 4096 connections in all. The service writes down which releases it accepted and never who listens, and it is for you to tell the proxy the same.

When a release brings new keys, change the pin once the apps have that release. What the old keys signed is gone from the service then.

## Limits

- The Mac needs macOS 26 to check ML-DSA-65. On an older one every release is refused.
- The app has to be where its user may write, as in `/Applications` for an administrator.
- macOS lets only a program of the same team change a notarised app that has been opened; others need the App Management permission. The installer is signed with the app's own certificate, so sign releases with one.
- Android asks the owner to allow the app to install apps, once, and may ask again for each update. From Android 12 it can do without the second question.

## Tests

```sh
nix flake check              # the push service and its module; listening, waiting, failing; Android's verifier
nix run .#test-installer     # the Mac's installer and all it refuses
nix run .#test-mac           # a sandboxed app hears of a release and updates itself on this Mac
                             # MOLT_TEST_IDENTITY and MOLT_TEST_TEAM sign it with a certificate
nix run .#test-android -- emulator-5554
```

## Licence

[MIT](LICENSE)

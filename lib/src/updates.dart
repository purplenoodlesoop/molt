import "dart:async";
import "dart:io";

import "package:caffeine/caffeine.dart";
import "package:molt/src/feed.dart";
import "package:molt/src/installer.dart";
import "package:molt/src/release.dart";
import "package:molt/src/update.dart";

/// Where this app's releases are. Every app overrides it with its own.
final updateFeed = Store<Feed>.accum(
  (_) => throw StateError("override updateFeed with where this app's are"),
);

final updateInstaller = Store<Installer>.accum((_) => const Installer());

/// Whether the app may be replaced now without being asked to. An app that
/// knows better than ten minutes without a touch overrides it.
final updateUnattended = Store<Future<bool> Function()>.accum(
  (ctx) => updateInstaller(ctx).unattended,
);

/// How often a release is looked for, and how often an app with one at hand
/// asks whether it is unattended.
final updatePace = Store<({Duration look, Duration ask})>.accum(
  (_) => (look: const Duration(minutes: 30), ask: const Duration(minutes: 1)),
);

/// Install the release at hand now.
final updateWanted = Event<void>();

final _looked = Event<void>();

/// Looks for a newer release from the moment it is created, and installs it
/// when asked to or when the app is unattended. Bind it to the root scope.
final update = Store<Update>.accum((ctx) {
  ctx
    ..on(_looked).restart((_) async* {
      final pace = updatePace(ctx);
      if (ctx.current case Current() || Available() || Failed()) {
        try {
          final document = await updateFeed(ctx).fetch();
          final release = await updateInstaller(ctx).read(document);
          yield (now) => switch (now) {
            Fetching() || Installing() => now,
            _ when release.newer => Update.available(release: release),
            _ => const Update.current(),
          };
        } on SocketException {
          yield (now) => now;
        } on TlsException {
          yield (now) => now;
        } on TimeoutException {
          yield (now) => now;
        } on Object catch (error) {
          yield (now) => now is Fetching || now is Installing
              ? now
              : Update.failed(error: error);
        }
      }
      final again = DateTime.now().add(pace.look);
      while (DateTime.now().isBefore(again)) {
        await Future<void>.delayed(pace.ask);
        yield (now) => now;
        if (ctx.current is Available && await updateUnattended(ctx)()) {
          updateWanted(ctx);
        }
      }
      _looked(ctx);
    })
    ..on(updateWanted).drop((_) async* {
      if (ctx.current case Available(:final release)) {
        final folder = await Directory.systemTemp.createTemp("molt-");
        try {
          await for (final step in _install(ctx, release, folder)) {
            yield step;
          }
        } on Object catch (error) {
          yield (_) => Update.failed(error: error);
        } finally {
          await folder.delete(recursive: true);
        }
      }
    });
  _looked(ctx);
  return const Update.current();
});

Stream<Edit<Update>> _install(
  StoreAcc<Update> ctx,
  Release release,
  Directory folder,
) async* {
  yield (_) => Update.fetching(release: release, progress: 0);
  final feed = updateFeed(ctx);
  final installer = updateInstaller(ctx);
  final document = await feed.fetch();
  final latest = await installer.read(document);
  final file = File("${folder.path}/release");
  await for (final progress in feed.download(latest, file)) {
    yield (_) => Update.fetching(release: latest, progress: progress);
  }
  yield (_) => Update.installing(release: latest);
  if (await installer.install(document, file)) {
    await installer.restart();
  } else {
    yield (_) => Update.available(release: latest);
  }
}

import "dart:async";
import "dart:io";

import "package:caffeine/caffeine.dart";
import "package:flutter/foundation.dart";
import "package:molt/src/installer.dart";
import "package:molt/src/line.dart";
import "package:molt/src/release.dart";
import "package:molt/src/update.dart";

/// Whether the app may be replaced without being asked, as far as it knows
/// itself: false while something goes on that must not be cut off. An app that
/// has such things overrides it with a store that follows them. That nobody is
/// at the machine is looked after here.
final updateFree = Store<bool>.accum((_) => true);

/// Install the release at hand now, or try again after it failed.
final updateWanted = Event<void>();

typedef _Offer = ({Release release, Uint8List document});

extension on _Offer {
  /// The service tells of the newest one again on each new connection.
  bool isSameAs(_Offer? other) => listEquals(document, other?.document);
}

final _offered = Event<_Offer?>();

/// The newest release that was told of, unless this app is it.
final _offer = Store<_Offer?>.accum((ctx) {
  ctx.on(_offered).set((offer) => offer);
  return null;
});

final _awaited = Event<Duration>();

/// Hears of each newer release as soon as it is published, from the moment that
/// this is created, and installs it when asked to or when the app is
/// unattended. Bind it to the root scope.
final update = Store<Update>.accum((ctx) {
  ctx
    ..on(told).queue((document) async* {
      try {
        final release = await updateInstaller(ctx).read(document);
        final before = _offer(ctx);
        final offer = release.newer
            ? (release: release, document: document)
            : null;
        await ctx.fire(_offered, offer).settled;
        yield (now) => switch (now) {
          Fetching() || Installing() => now,
          _ when release.newer => Update.available(release: release),
          _ => const Update.current(),
        };
        if (offer != null && !offer.isSameAs(before)) {
          _awaited(ctx, Duration.zero);
        }
      } on Object catch (error) {
        yield (now) => now.orFailed(error);
      }
    })
    ..on(unknown).set((error) => ctx.current.orFailed(error))
    ..on(updateWanted).drop((_) async* {
      if (_offer(ctx) case final offer?) {
        final folder = await Directory.systemTemp.createTemp("molt-");
        Object? failure;
        try {
          final (:release, :document) = offer;
          final file = File("${folder.path}/release");
          yield (_) => Update.fetching(release: release, progress: 0);
          final download = updateFeed(ctx).download(release, file);
          await for (final progress in download) {
            yield (_) => Update.fetching(release: release, progress: progress);
          }
          yield (_) => Update.installing(release: release);
          final installer = updateInstaller(ctx);
          if (await installer.install(document, file)) {
            await installer.restart();
            return;
          }
        } on Object catch (error) {
          failure = error;
        } finally {
          await folder.delete(recursive: true);
        }
        final latest = _offer(ctx) ?? offer;
        final isAnother = !latest.isSameAs(offer);
        yield (_) => failure == null || isAnother
            ? Update.available(release: latest.release)
            : Update.failed(error: failure);
        if (isAnother) {
          _awaited(ctx, Duration.zero);
        } else if (failure is! Refused) {
          _awaited(ctx, Installer.awayAfter);
        }
      }
    })
    ..on(updateFree).run((free) {
      if (free) {
        _awaited(ctx, Duration.zero);
      }
    })
    // Asks how long nobody has touched the machine and sleeps until that could
    // be long enough, so each time somebody is there it asks once in ten
    // minutes, and only while there is something to install.
    ..on(_awaited).restart((pause) async* {
      await Future<void>.delayed(pause);
      yield (now) => now;
      while (_offer(ctx) != null && updateFree(ctx)) {
        final idle = await updateInstaller(ctx).idle();
        yield (now) => now;
        if (idle == null) {
          return;
        }
        if (idle >= Installer.awayAfter) {
          updateWanted(ctx);
          return;
        }
        await Future<void>.delayed(Installer.awayAfter - idle);
        yield (now) => now;
      }
    });
  _offer(ctx);
  line(ctx);
  return const Update.current();
});

extension on Update {
  /// What went wrong is told only where nothing better is known.
  Update orFailed(Object error) => switch (this) {
    Current() || Failed() => Update.failed(error: error),
    Available() || Fetching() || Installing() => this,
  };
}

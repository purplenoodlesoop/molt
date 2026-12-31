import "dart:async";
import "dart:io";

import "package:caffeine/caffeine.dart";
import "package:flutter/foundation.dart";
import "package:flutter/widgets.dart";
import "package:molt/src/installer.dart";
import "package:molt/src/line.dart";
import "package:molt/src/release.dart";
import "package:molt/src/update.dart";

/// Whether the app may be replaced without being asked, as far as it knows
/// itself: false while something goes on that must not be cut off. An app that
/// has such things overrides it with a store that follows them. That nobody is
/// at the machine, or looks at the app on a phone, is looked after here.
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

final _setAside = Event<({_Offer offer, Duration? pause})>();

/// The release that did not go in and is left alone unless the owner wants it:
/// for a while, or until there is another.
final _aside = Store<_Offer?>.accum((ctx) {
  ctx.on(_setAside).restart((failed) async* {
    yield (_) => failed.offer;
    if (failed.pause case final pause?) {
      await Future<void>.delayed(pause);
      yield (_) => null;
      _due(ctx);
    }
  });
  return null;
});

/// The release at hand may go in unasked, as far as whoever says so knows.
final _due = Event<void>();
final _step = Event<void>();

/// Hears of each newer release as soon as it is published, from the moment that
/// this is created, and installs it when asked to or when the app is
/// unattended. Bind it to the root scope.
final update = Store<Update>.accum((ctx) {
  // The owner may ask while a release is downloaded unasked.
  var isWanted = false;
  ({_Offer offer, Directory folder, File file})? fetched;
  // Ends with the go that is under way.
  Completer<void>? going;
  var isRefused = false;

  Future<void> discard() async {
    final folder = fetched?.folder;
    fetched = null;
    await folder?.delete(recursive: true);
  }

  Stream<Edit<Update>> fetch(_Offer offer) async* {
    if (offer.isSameAs(fetched?.offer)) {
      return;
    }
    await discard();
    final (:release, :document) = offer;
    final folder = await Directory.systemTemp.createTemp("molt-");
    try {
      final file = File("${folder.path}/release");
      yield (_) => Update.fetching(release: release, progress: 0);
      await for (final progress in updateFeed(ctx).download(release, file)) {
        yield (_) => Update.fetching(release: release, progress: progress);
      }
      fetched = (offer: offer, folder: folder, file: file);
    } finally {
      if (fetched?.folder != folder) {
        await folder.delete(recursive: true);
      }
    }
  }

  /// Whether the release at hand may go in now with nobody asked.
  Future<bool> isFree(_Offer offer) async =>
      updateFree(ctx) &&
      await updateInstaller(ctx).silence(offer.release) == Silence.now;

  /// One go at [offer]: the file, unless it is there, and the installer, unless
  /// it has to wait for its moment.
  Stream<Edit<Update>> go(_Offer offer) async* {
    final (:release, :document) = offer;
    final installer = updateInstaller(ctx);
    Object? failure;
    // The file is kept for the moment when it may go in.
    var isKept = false;
    var waits = false;
    try {
      await for (final step in fetch(offer)) {
        yield step;
      }
      final file = fetched?.file;
      if (file == null) {
        return;
      }
      final asked = isWanted;
      isWanted = false;
      isKept = !asked;
      if (asked || await isFree(offer)) {
        yield (_) => Update.installing(release: release);
        final install = asked ? installer.install : installer.installSilently;
        if (await install(document, file)) {
          await discard();
          await installer.restart();
          return;
        }
      }
      waits = !asked;
    } on Object catch (error) {
      isWanted = isWanted && error is NeedsYes;
      failure = error;
    }
    isRefused = failure is Refused || failure is NeedsYes;
    if (!isKept || failure is Refused) {
      await discard();
    }
    final latest = _offer(ctx) ?? offer;
    final isAnother = !latest.isSameAs(offer);
    yield (_) => failure == null || failure is NeedsYes || isAnother
        ? Update.available(release: latest.release)
        : Update.failed(error: failure);
    if (isAnother) {
      _due(ctx);
    } else if (!waits) {
      _setAside(ctx, (
        offer: offer,
        pause: isRefused ? null : Installer.awayAfter,
      ));
    }
  }

  /// As if the service had told of it, except that somebody waits for the end.
  Future<bool> take(Uint8List document) async {
    await told(ctx, document).settled;
    final offer = _offer(ctx);
    if (offer == null ||
        await updateInstaller(ctx).silence(offer.release) == Silence.never) {
      return true;
    }
    await _step(ctx).settled;
    await going?.future;
    return isRefused;
  }

  ctx
    ..on(brought).run((news) => news.decided.complete(take(news.document)))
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
          _due(ctx);
        }
      } on Object catch (error) {
        yield (now) => now.orFailed(error);
      }
    })
    ..on(unknown).set((error) => ctx.current.orFailed(error))
    ..on(updateWanted).parallel((_) async* {
      isWanted = true;
      await _step(ctx).settled;
    })
    ..on(_step).drop((_) async* {
      final now = going = Completer();
      try {
        do {
          if (_offer(ctx) case final offer?) {
            yield* go(offer);
          } else {
            isWanted = false;
          }
        } while (isWanted);
      } finally {
        going = null;
        now.complete();
      }
    })
    ..on(updateFree).run((free) {
      if (free) {
        _due(ctx);
      }
    })
    ..on(silenceChanged).run((_) => _due(ctx))
    // Where the system replaces an app silently, the file is fetched at once
    // and waits for the app to leave the front. Elsewhere this asks how long
    // nobody has touched the machine and sleeps until that could be long
    // enough, so each time somebody is there it asks once in ten minutes, and
    // only while there is something to install.
    ..on(_due).restart((_) async* {
      while (true) {
        final offer = _offer(ctx);
        if (offer == null || offer.isSameAs(_aside(ctx))) {
          return;
        }
        final installer = updateInstaller(ctx);
        final silence = await installer.silence(offer.release);
        yield (now) => now;
        if (silence != Silence.never) {
          _step(ctx);
          return;
        }
        if (!updateFree(ctx)) {
          return;
        }
        final idle = await installer.idle();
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
    })
    ..on(ctx.dispose).run((_) => unawaited(discard()));
  _offer(ctx);
  _aside(ctx);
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

/// What `updateUnseen` of an app's main.dart does, which Android runs without a
/// window when a sister brought a release while the app was closed. [overrides]
/// say no more than where the app's releases are; nothing else of it is there.
void installUnseen(Set<StoreOverride> overrides) {
  WidgetsFlutterBinding.ensureInitialized();
  Scope(overrides: {...overrides, update}).read(update);
}

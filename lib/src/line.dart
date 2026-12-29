import "dart:async";
import "dart:io";
import "dart:math";
import "dart:typed_data";

import "package:caffeine/caffeine.dart";
import "package:flutter/widgets.dart";
import "package:molt/src/feed.dart";
import "package:molt/src/installer.dart";

/// Where this app hears of its releases. Every app overrides it with its own.
final updateFeed = Store<Feed>.accum(
  (_) => throw StateError("override updateFeed with where this app's are"),
);

final updateInstaller = Store<Installer>.accum((_) => const Installer());

/// The push service sent a document.
final told = Event<Uint8List>();

/// The push service does not know this app.
final unknown = Event<NotServed>();

/// [Installer.silence] may be another one now.
final silenceChanged = Event<void>();

final _opened = Event<int>();
final _heard = Event<void>();
final _broke = Event<Object>();
final _networkReturned = Event<void>();
final _resumed = Event<void>();
final _paused = Event<void>();

/// The line to the push service. It is open whenever it can be: when it breaks
/// it is opened again after a wait that grows, and at once when the network
/// returns or the app comes to the front. While a phone has the app in the
/// background there is none, unless a service keeps the app running there.
final line = Store<Line>.accum((ctx) {
  Line open(int failures) {
    final now = DateTime.now();
    final connection = Object();
    return Open._(
      connection: connection,
      failures: failures,
      since: now,
      heard: now,
      subscription: updateFeed(ctx).listen().listen(
        (document) {
          _heard(ctx);
          if (document != null) {
            told(ctx, document);
          }
        },
        onError: (Object error) {
          if (error is NotServed && error.status == HttpStatus.notFound) {
            unknown(ctx, error);
          }
          _broke(ctx, connection);
        },
        onDone: () => _broke(ctx, connection),
        cancelOnError: true,
      ),
    );
  }

  Line reopen({required Duration ifSilentFor, required Duration ifOpenFor}) {
    final now = DateTime.now();
    if (ctx.current case Open(:final heard, :final since)
        when now.difference(heard) < ifSilentFor &&
            now.difference(since) < ifOpenFor) {
      return ctx.current;
    }
    ctx.current._end();
    return open(ctx.current.failures);
  }

  final lifecycle = AppLifecycleListener(
    onResume: () => _resumed(ctx),
    onPause: () => _paused(ctx),
  );
  final installer = updateInstaller(ctx)
    ..onNews(
      (news) => switch (news) {
        News.network => _networkReturned(ctx),
        News.silence => silenceChanged(ctx),
      },
    );
  ctx
    ..on(
      _opened,
    ).set((failures) => ctx.current is Waiting ? open(failures) : ctx.current)
    ..on(_heard).set(
      (_) => switch (ctx.current) {
        final Open now => now._hearing(DateTime.now()),
        final now => now,
      },
    )
    ..on(_broke).set((connection) {
      final now = ctx.current;
      if (now is! Open || now.connection != connection) {
        return now;
      }
      final lasted = DateTime.now().difference(now.since) > _lasting;
      final failures = lasted ? 0 : now.failures;
      return Waiting._(
        failures: failures + 1,
        timer: Timer(wait(failures), () => _opened(ctx, failures + 1)),
      );
    })
    // What was open before the network changed may be dead without a word.
    ..on(_networkReturned).set(
      (_) => ctx.current is Away
          ? ctx.current
          : reopen(ifSilentFor: _lasting, ifOpenFor: _settling),
    )
    ..on(
      _resumed,
    ).set((_) => reopen(ifSilentFor: _suspicious, ifOpenFor: _always))
    ..on(_paused).restart((_) async* {
      final livesOn = await installer.livesOn();
      final state = WidgetsBinding.instance.lifecycleState;
      if (!livesOn && state == AppLifecycleState.paused) {
        yield (now) {
          now._end();
          return const Away._();
        };
      }
    })
    ..on(ctx.dispose).run((_) {
      lifecycle.dispose();
      installer.onNews(null);
      ctx.current._end();
    });
  return open(0);
});

const _settling = Duration(seconds: 1);
const _suspicious = Duration(seconds: 45);
const _lasting = Duration(minutes: 1);
const _always = Duration(days: 365);
const _longest = Duration(minutes: 5);

final _random = Random();

/// Before trying once more after so many failures: 2 seconds, then twice as
/// long each time, up to five minutes, and up to half of it less by chance, so
/// that not everybody comes back at the same moment.
Duration wait(int failures) {
  final whole = min(2000 << min(failures, 20), _longest.inMilliseconds);
  return Duration(
    milliseconds: (whole * (1 - _random.nextDouble() / 2)).round(),
  );
}

sealed class Line {
  const Line({required this.failures});

  /// How often in a row it broke soon after it was opened.
  final int failures;

  void _end();
}

final class Open extends Line {
  const Open._({
    required super.failures,
    required this.connection,
    required this.since,
    required this.heard,
    required StreamSubscription<Uint8List?> subscription,
  }) : _subscription = subscription;

  /// Tells it from the one before it.
  final Object connection;
  final DateTime since;
  final DateTime heard;
  final StreamSubscription<Uint8List?> _subscription;

  Open _hearing(DateTime now) => Open._(
    failures: failures,
    connection: connection,
    since: since,
    heard: now,
    subscription: _subscription,
  );

  @override
  void _end() => unawaited(_subscription.cancel());
}

final class Waiting extends Line {
  const Waiting._({required super.failures, required Timer timer})
    : _timer = timer;

  final Timer _timer;

  @override
  void _end() => _timer.cancel();
}

/// The app is not in use.
final class Away extends Line {
  const Away._() : super(failures: 0);

  @override
  void _end() {}
}

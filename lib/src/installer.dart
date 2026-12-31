import "dart:async";
import "dart:io";

import "package:flutter/services.dart";
import "package:molt/src/release.dart";

/// The document or the file did not hold what the pinned key vouches for, or is
/// no newer than what is installed. Which of these it was is not said.
class Refused implements Exception {
  const Refused();

  @override
  String toString() =>
      "The update was refused: it is not a newer release "
      "signed with this app's key.";
}

/// The system does not install this release without the owner's yes.
class NeedsYes implements Exception {
  const NeedsYes();

  @override
  String toString() => "The system wants the owner to agree to this update.";
}

/// Whether the system would put a release in this app's place with nobody
/// asked and nobody interrupted.
enum Silence {
  /// Not here: the owner has to ask for it, or to be away from their machine.
  never,

  /// Once the app is no longer in front.
  later,
  now,
}

/// What the native half tells of by itself.
enum News {
  /// The system has a way to the network again, or another one than before.
  network,

  /// [Installer.silence] may be another one now.
  silence,

  /// [Installer.sisters] may be others now.
  sisters,
}

/// The native half: it alone decides what is signed, what is newer and what is
/// put in the app's place.
class Installer {
  const Installer();

  static const _channel = MethodChannel("molt");

  /// Nobody is at a machine that has not been touched for so long.
  static const awayAfter = Duration(minutes: 10);

  Future<Release> read(Uint8List document) async {
    final said = await _channel.invokeMapMethod<String, Object?>(
      "read",
      document,
    );
    return switch (said) {
      {
        "build": final int build,
        "version": final String version,
        "file": final String file,
        "size": final int size,
        "newer": final bool newer,
      } =>
        Release(
          build: build,
          version: version,
          file: file,
          size: size,
          newer: newer,
        ),
      _ => throw const Refused(),
    };
  }

  /// Checks everything again, then puts the new app in this one's place. False
  /// when the owner said no to Android's question.
  Future<bool> install(Uint8List document, File file) =>
      _install(document, file, silently: false);

  /// The same without a question and never while the app is in front: false
  /// when it came to the front meanwhile. Throws [NeedsYes] when the system
  /// insists on its question, which is then not shown.
  Future<bool> installSilently(Uint8List document, File file) =>
      _install(document, file, silently: true);

  Future<bool> _install(
    Uint8List document,
    File file, {
    required bool silently,
  }) async {
    try {
      final done = await _channel.invokeMethod<bool>("install", {
        "document": document,
        "path": file.path,
        "silently": silently,
      });
      return done ?? false;
    } on PlatformException catch (error) {
      throw switch (error.code) {
        "refused" => const Refused(),
        "yes" => const NeedsYes(),
        _ => error,
      };
    }
  }

  /// Quits, so that the new app opens. Android does the first by itself, and
  /// does not do the second.
  Future<void> restart() => _channel.invokeMethod<void>("restart");

  /// How long nobody has touched the machine. Null on a phone, which goes by
  /// [silence] instead.
  Future<Duration?> idle() async {
    final seconds = await _channel.invokeMethod<double>("idle");
    return seconds == null
        ? null
        : Duration(milliseconds: (seconds * 1000).round());
  }

  Future<bool> unattended() async {
    final idle = await this.idle();
    return idle != null && idle >= awayAfter;
  }

  /// Whether [release] could be installed silently. Where an app's Dart runs
  /// more than once, as in its activity and in a service, only one of them is
  /// told anything but never, so that a release is downloaded once.
  Future<Silence> silence(Release release) async {
    final said = await _channel.invokeMethod<String>("silence", release.build);
    return Silence.values.asNameMap()[said] ?? Silence.never;
  }

  /// Whether the app goes on running when it leaves the front, because it has a
  /// foreground service.
  Future<bool> livesOn() async =>
      await _channel.invokeMethod<bool>("livesOn") ?? false;

  /// The apps beside this one on the phone that announced [service] as where
  /// they listen.
  Future<List<String>> sisters(Uri service) async =>
      await _channel.invokeListMethod<String>("sisters", "$service") ??
      const [];

  /// Wakes the sister that [document] is for, which looks at it itself.
  Future<void> bring(Uint8List document) =>
      _channel.invokeMethod<void>("bring", document);

  /// [told] is what to do with a document that a sister brought. It answers
  /// whether nothing is left to do with it, for now or for good.
  void onNews(
    void Function(News)? heard, {
    Future<bool> Function(Uint8List document)? told,
  }) {
    _channel.setMethodCallHandler(
      heard == null
          ? null
          : (call) async {
              if (call.method == "told") {
                return await told?.call(call.arguments as Uint8List) ?? true;
              }
              if (News.values.asNameMap()[call.method] case final news?) {
                heard(news);
              }
            },
    );
    if (told != null) {
      unawaited(_hears());
    }
  }

  static Future<void> _hears() async {
    try {
      await _channel.invokeMethod<void>("hears");
    } on MissingPluginException {
      // Only Android has sisters.
    }
  }
}

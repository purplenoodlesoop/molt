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
  Future<bool> install(Uint8List document, File file) async {
    try {
      final done = await _channel.invokeMethod<bool>("install", {
        "document": document,
        "path": file.path,
      });
      return done ?? false;
    } on PlatformException catch (error) {
      throw error.code == "refused" ? const Refused() : error;
    }
  }

  /// Quits, so that the new app opens. Android does both by itself.
  Future<void> restart() => _channel.invokeMethod<void>("restart");

  /// How long nobody has touched the machine. Null on a phone, where an install
  /// closes the app and nothing opens it again, so that it is never unattended.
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

  /// Calls [returned] whenever the system has a way to the network again, or
  /// another one than before.
  void onNetwork(void Function()? returned) => _channel.setMethodCallHandler(
    returned == null
        ? null
        : (call) async {
            if (call.method == "network") {
              returned();
            }
          },
  );
}

import "package:freezed_annotation/freezed_annotation.dart";

part "release.freezed.dart";

/// A release whose signatures the platform has checked against the key pinned
/// in the app. Only `Installer.read` makes one from what a server sent.
@freezed
abstract class Release with _$Release {
  const factory Release({
    required int build,
    required String version,
    required String file,
    required int size,

    /// Larger than the build that is installed.
    required bool newer,
  }) = _Release;
}

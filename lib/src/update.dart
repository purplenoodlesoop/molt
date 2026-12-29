import "package:freezed_annotation/freezed_annotation.dart";
import "package:molt/src/release.dart";

part "update.freezed.dart";

/// Where the app stands against the newest release.
@freezed
sealed class Update with _$Update {
  const factory Update.current() = Current;
  const factory Update.available({required Release release}) = Available;
  const factory Update.fetching({
    required Release release,
    required double progress,
  }) = Fetching;
  const factory Update.installing({required Release release}) = Installing;
  const factory Update.failed({required Object error}) = Failed;
}

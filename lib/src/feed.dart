import "dart:convert";
import "dart:io";
import "dart:typed_data";

import "package:molt/src/release.dart";

/// Where an app hears of its releases, and where their files are. Nothing that
/// comes from there is trusted; the installer checks all of it.
class Feed {
  /// [push] is the push service's address for this app and platform,
  /// `https://updates.example.org/listen/org.example.notes/macos`, and [files]
  /// the folder that the files of releases are in.
  const Feed({required this.push, required this.files});

  final Uri push;
  final Uri files;

  static const _patience = Duration(seconds: 30);

  /// The service says something every 30 seconds.
  static const _longestSilence = Duration(seconds: 75);
  static const _largestEvent = 32 * 1024;

  /// The newest document and then each newer one, as soon as the service has
  /// it, over one connection that is open for as long as somebody listens. The
  /// stream ends with it. A null says no more than that the connection holds.
  Stream<Uint8List?> listen() {
    final client = HttpClient()..connectionTimeout = _patience;
    return _told(client).untilCancelled(() => client.close(force: true));
  }

  Stream<Uint8List?> _told(HttpClient client) async* {
    try {
      final request = await client.getUrl(push);
      request.headers
        ..set(HttpHeaders.acceptHeader, "text/event-stream")
        ..set(HttpHeaders.acceptEncodingHeader, "identity");
      final response = await _answered(request);
      var begun = "";
      await for (final chunk in response.timeout(_longestSilence)) {
        final events = "$begun${latin1.decode(chunk)}".split("\n\n");
        begun = events.removeLast();
        if (begun.length > _largestEvent) {
          throw HttpException("sent an endless event", uri: push);
        }
        for (final event in events) {
          yield _document(event);
        }
      }
    } finally {
      client.close(force: true);
    }
  }

  static Uint8List? _document(String event) {
    final lines = [
      for (final line in event.split("\n"))
        if (line.startsWith("data: ")) line.substring("data: ".length),
    ];
    return lines.isEmpty ? null : latin1.encode(lines.join("\n"));
  }

  /// Writes the release's file to [to] and tells how much of it is there.
  Stream<double> download(Release release, File to) async* {
    final from = files.replace(
      pathSegments: [
        ...files.pathSegments.where((part) => part.isNotEmpty),
        release.file,
      ],
    );
    final client = HttpClient()..connectionTimeout = _patience;
    final sink = to.openWrite();
    try {
      final response = await _answered(await client.getUrl(from));
      var written = 0;
      await for (final chunk in response.timeout(_patience)) {
        written += chunk.length;
        if (written > release.size) {
          throw HttpException(
            "sent more than ${release.size} bytes",
            uri: from,
          );
        }
        sink.add(chunk);
        await sink.flush();
        yield written / release.size;
      }
    } finally {
      client.close(force: true);
      await sink.close();
    }
  }

  static Future<HttpClientResponse> _answered(HttpClientRequest request) async {
    final response = await request.close().timeout(_patience);
    if (response.statusCode != HttpStatus.ok) {
      throw NotServed(response.statusCode, request.uri);
    }
    return response;
  }
}

/// A server answered, but not with what was asked for.
class NotServed extends HttpException {
  NotServed(this.status, Uri uri) : super("answered $status", uri: uri);

  final int status;
}

extension<T> on Stream<T> {
  /// An `async*` stream that waits for something ends only once that comes, so
  /// [end] has to make it come.
  Stream<T> untilCancelled(void Function() end) => Stream.multi((out) {
    listen(out.addSync, onError: out.addErrorSync, onDone: out.closeSync);
    out.onCancel = end;
  });
}

import "dart:io";
import "dart:typed_data";

import "package:molt/src/release.dart";

/// Where releases are: a signed document at a fixed address, and beside it the
/// file it names. Nothing here is trusted; the installer checks all of it.
class Feed {
  const Feed(this.document);

  final Uri document;

  static const _patience = Duration(seconds: 30);
  static const _largestDocument = 16 * 1024;

  Future<Uint8List> fetch() async {
    final bytes = BytesBuilder(copy: false);
    await _get(document, atMost: _largestDocument).forEach(bytes.add);
    return bytes.takeBytes();
  }

  /// Writes the release's file to [to] and tells how much of it is there.
  Stream<double> download(Release release, File to) async* {
    final sink = to.openWrite();
    try {
      var written = 0;
      final chunks = _get(document.resolve(release.file), atMost: release.size);
      await for (final chunk in chunks) {
        sink.add(chunk);
        await sink.flush();
        written += chunk.length;
        yield written / release.size;
      }
    } finally {
      await sink.close();
    }
  }

  static Stream<List<int>> _get(Uri uri, {required int atMost}) async* {
    final client = HttpClient()..connectionTimeout = _patience;
    try {
      final request = await client.getUrl(uri);
      final response = await request.close().timeout(_patience);
      if (response.statusCode != HttpStatus.ok) {
        throw HttpException("answered ${response.statusCode}", uri: uri);
      }
      var received = 0;
      await for (final chunk in response.timeout(_patience)) {
        received += chunk.length;
        if (received > atMost) {
          throw HttpException("sent more than $atMost bytes", uri: uri);
        }
        yield chunk;
      }
    } finally {
      client.close(force: true);
    }
  }
}

import "dart:async";
import "dart:convert";
import "dart:io";

import "package:caffeine/caffeine.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";
import "package:molt/molt.dart";

const _archive = "the whole of the next version";
const _signed = "a signed document";

/// The native half, with what it does written down.
class _Native {
  _Native() : _restarts = 0, _refuses = false, _agreed = true {
    _messenger.setMockMethodCallHandler(_channel, (call) async {
      switch (call.method) {
        case "read":
          return utf8.decode(call.arguments as Uint8List) == _signed
              ? release
              : null;
        case "install":
          final given = call.arguments as Map<Object?, Object?>;
          installed.add(File("${given["path"]}").readAsStringSync());
          return _refuses ? throw PlatformException(code: "refused") : _agreed;
        case "restart":
          _restarts++;
          return null;
        case "idle":
          return idle;
        default:
          throw MissingPluginException();
      }
    });
    addTearDown(() => _messenger.setMockMethodCallHandler(_channel, null));
  }

  static const _channel = MethodChannel("molt");
  static final _messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  final installed = <String>[];
  int _restarts;
  bool _refuses;
  bool _agreed;
  double? idle = 0;
  Map<String, Object?> release = {
    "build": 2,
    "version": "1.2",
    "file": "notes.zip",
    "size": _archive.length,
    "newer": true,
  };
}

class _Server {
  _Server._(this._http, this.files) {
    unawaited(_http.forEach(_answer));
  }

  static Future<_Server> start(Map<String, String> files) async {
    final http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => http.close(force: true));
    return _Server._(http, files);
  }

  final HttpServer _http;
  final Map<String, String> files;

  Future<void> stop() => _http.close(force: true);

  Feed get feed => Feed(
    Uri.parse("http://${_http.address.host}:${_http.port}/latest/update.txt"),
  );

  Future<void> _answer(HttpRequest request) async {
    final body = files[request.uri.path];
    if (body == null) {
      request.response.statusCode = HttpStatus.notFound;
    } else {
      request.response.write(body);
    }
    await request.response.close();
  }
}

Scope _open(Feed feed) {
  final scope = Scope(
    overrides: {
      updateFeed.overrideWith(Store.accum((_) => feed)),
      updatePace.overrideWith(
        Store.accum(
          (_) => (
            look: const Duration(milliseconds: 200),
            ask: const Duration(milliseconds: 20),
          ),
        ),
      ),
      update,
    },
  );
  addTearDown(scope.dispose);
  return scope;
}

Future<Update> _until(Scope scope, bool Function(Update) wanted) async {
  final now = scope.read(update);
  return wanted(now)
      ? now
      : scope
            .stream(update)
            .firstWhere(wanted)
            .timeout(const Duration(seconds: 20));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _Native native;
  late _Server server;

  setUp(() async {
    HttpOverrides.global = null;
    native = _Native();
    server = await _Server.start({
      "/latest/update.txt": _signed,
      "/latest/notes.zip": _archive,
    });
  });

  test("a newer release waits until it is wanted, then is installed", () async {
    final scope = _open(server.feed);
    await _until(scope, (update) => update is Available);
    expect(native.installed, isEmpty);
    await updateWanted(scope).settled;
    expect(native.installed, [_archive]);
    expect(native._restarts, 1);
  });

  test("an app nobody is at installs it by itself", () async {
    native.idle = 3600;
    final scope = _open(server.feed);
    await _until(scope, (update) => update is Installing);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(native.installed, [_archive]);
    expect(native._restarts, 1);
  });

  test("a release that is not newer is not offered", () async {
    native
      ..release = {...native.release, "newer": false}
      ..idle = 3600;
    final scope = _open(server.feed);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    await updateWanted(scope).settled;
    expect(scope.read(update), const Update.current());
    expect(native.installed, isEmpty);
  });

  test("a document the platform _refuses is an error, not an offer", () async {
    server.files["/latest/update.txt"] = "forged";
    final scope = _open(server.feed);
    final failed = await _until(scope, (update) => update is Failed);
    expect((failed as Failed).error, isA<Refused>());
    await updateWanted(scope).settled;
    expect(native.installed, isEmpty);
  });

  test("a refused install leaves the app running and says so", () async {
    native._refuses = true;
    final scope = _open(server.feed);
    await _until(scope, (update) => update is Available);
    updateWanted(scope);
    final failed = await _until(scope, (update) => update is Failed);
    expect((failed as Failed).error, isA<Refused>());
    expect(native._restarts, 0);
  });

  test("a file longer than announced is given up on", () async {
    server.files["/latest/notes.zip"] = "$_archive and more";
    final scope = _open(server.feed);
    await _until(scope, (update) => update is Available);
    updateWanted(scope);
    await _until(scope, (update) => update is Failed);
    expect(native.installed, isEmpty);
  });

  test("a no to Android's question leaves the release on offer", () async {
    native._agreed = false;
    final scope = _open(server.feed);
    await _until(scope, (update) => update is Available);
    await updateWanted(scope).settled;
    expect(scope.read(update), isA<Available>());
    expect(native._restarts, 0);
  });

  test("a feed that is not there is an error", () async {
    server.files.clear();
    final scope = _open(server.feed);
    await _until(scope, (update) => update is Failed);
  });

  test("being offline is no error", () async {
    final feed = server.feed;
    await server.stop();
    final scope = _open(feed);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(scope.read(update), const Update.current());
  });
}

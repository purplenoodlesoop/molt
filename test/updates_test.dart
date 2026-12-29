import "dart:async";
import "dart:convert";
import "dart:io";

import "package:caffeine/caffeine.dart";
import "package:flutter/services.dart";
import "package:flutter/widgets.dart";
import "package:flutter_test/flutter_test.dart";
import "package:molt/molt.dart";
import "package:molt/src/line.dart";

const _channel = MethodChannel("molt");

/// What the fake platform takes for the signed document of a build. As a real
/// one, it has an empty line in it and ends with a line's end.
String _signed(int build) => "build $build\n\nsigned\n";

String _archive(int build) => "the whole of build $build";

/// The native half of an app with build 1, with what it does written down.
class _Native {
  _Native() {
    _messenger.setMockMethodCallHandler(_channel, (call) async {
      switch (call.method) {
        case "read":
          return _read(utf8.decode(call.arguments as Uint8List));
        case "install":
          final given = call.arguments as Map<Object?, Object?>;
          installed.add(File("${given["path"]}").readAsStringSync());
          return _refuses ? throw PlatformException(code: "refused") : _agreed;
        case "restart":
          _restarts++;
          return null;
        case "idle":
          _asked++;
          return idle;
        default:
          throw MissingPluginException();
      }
    });
    addTearDown(() => _messenger.setMockMethodCallHandler(_channel, null));
  }

  static final _messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  static Map<String, Object>? _read(String document) {
    final build = int.parse(RegExp(r"\d+").stringMatch(document) ?? "0");
    return document == _signed(build)
        ? {
            "build": build,
            "version": "1.$build",
            "file": "$build.zip",
            "size": _archive(build).length,
            "newer": build > 1,
          }
        : null;
  }

  /// The system says that there is a way to the network again.
  static Future<void> networkReturns() => _messenger.handlePlatformMessage(
    _channel.name,
    _channel.codec.encodeMethodCall(const MethodCall("network")),
    (_) {},
  );

  final installed = <String>[];
  var _restarts = 0;
  var _asked = 0;
  var _refuses = false;
  var _agreed = true;
  double? idle = 0;
}

/// The push service and the place of the files in one.
class _Server {
  _Server._(this._http) {
    unawaited(_http.forEach(_answer));
  }

  static Future<_Server> start({int port = 0}) async {
    final http = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
    addTearDown(() => http.close(force: true));
    return _Server._(http);
  }

  final HttpServer _http;
  final _open = <HttpResponse>[];
  String? _newest;
  var _came = 0;
  var _knowsTheApp = true;

  int get port => _http.port;

  Future<void> stop() => _http.close(force: true);

  Feed get feed {
    final here = Uri.parse("http://${_http.address.host}:$port");
    return Feed(push: here.resolve("listen"), files: here.resolve("files"));
  }

  void publish(String document) {
    _newest = document;
    _open.forEach(_tell);
  }

  void _tell(HttpResponse listener) {
    final lines = [
      for (final line in _newest?.split("\n") ?? <String>[]) "data: $line\n",
    ];
    listener.write(lines.isEmpty ? ":\n\n" : "${lines.join()}\n");
    unawaited(listener.flush());
  }

  Future<void> _answer(HttpRequest request) async {
    final response = request.response..bufferOutput = false;
    switch (request.uri.pathSegments) {
      case ["listen"] when _knowsTheApp:
        _came++;
        _open.add(response);
        _tell(response);
        return;
      case ["files", final file]:
        response.write(_archive(int.parse(file.replaceAll(".zip", ""))));
      default:
        response.statusCode = HttpStatus.notFound;
    }
    await response.close();
  }
}

/// A feed that says what a test says, for those with a clock of their own.
class _Said extends Feed {
  _Said() : super(push: Uri(), files: Uri());

  final _all = StreamController<Uint8List?>.broadcast();

  void say(int build) => _all.add(utf8.encode(_signed(build)));

  @override
  Stream<Uint8List?> listen() => _all.stream;

  @override
  Stream<double> download(Release release, File to) {
    to.writeAsStringSync(_archive(release.build));
    return Stream.value(1);
  }
}

final _busy = Event<void>();
final _done = Event<void>();
final _free = Store<bool>.accum((ctx) {
  ctx
    ..on(_busy).set((_) => false)
    ..on(_done).set((_) => true);
  return true;
});

Scope _start(Feed feed) => Scope(
  overrides: {
    updateFeed.overrideWith(Store.accum((_) => feed)),
    updateFree.overrideWith(_free),
    update,
  },
);

Scope _open(Feed feed) {
  final scope = _start(feed);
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

bool Function(Update) _offers(int build) =>
    (update) => update is Available && update.release.build == build;

/// The files are real, and their time is not that of a widget's test.
Future<void> _pumpUntil(WidgetTester tester, bool Function() holds) async {
  for (var i = 0; i < 200 && !holds(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 5)),
    );
    await tester.pump(const Duration(milliseconds: 1));
  }
  expect(holds(), isTrue);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _Native native;
  late _Server server;

  setUp(() async {
    HttpOverrides.global = null;
    native = _Native();
    server = await _Server.start();
  });

  test("a release is offered when published, installed when wanted", () async {
    server.publish(_signed(1));
    final scope = _open(server.feed);
    await scope.read(updateInstaller).idle();
    expect(scope.read(update), const Update.current());
    server.publish(_signed(2));
    await _until(scope, _offers(2));
    server.publish(_signed(3));
    await _until(scope, _offers(3));
    expect(native.installed, isEmpty);
    expect(server._came, 1);
    await updateWanted(scope).settled;
    expect(native.installed, [_archive(3)]);
    expect(native._restarts, 1);
    expect(scope.read(update), isA<Installing>());
  });

  test("a document the platform refuses is an error, not an offer", () async {
    server.publish("forged");
    final scope = _open(server.feed);
    final failed = await _until(scope, (update) => update is Failed);
    expect((failed as Failed).error, isA<Refused>());
    await updateWanted(scope).settled;
    expect(native.installed, isEmpty);
    server.publish(_signed(2));
    await _until(scope, _offers(2));
  });

  test("a refused install says so, and may be tried again", () async {
    native._refuses = true;
    server.publish(_signed(2));
    final scope = _open(server.feed);
    await _until(scope, _offers(2));
    await updateWanted(scope).settled;
    final failed = scope.read(update);
    expect((failed as Failed).error, isA<Refused>());
    expect(native._restarts, 0);
    native._refuses = false;
    await updateWanted(scope).settled;
    expect(native._restarts, 1);
  });

  test("a no to Android's question leaves the release on offer", () async {
    native._agreed = false;
    server.publish(_signed(2));
    final scope = _open(server.feed);
    await _until(scope, _offers(2));
    await updateWanted(scope).settled;
    expect(scope.read(update), isA<Available>());
    expect(native._restarts, 0);
  });

  test("a line that breaks is opened again, and nothing is missed", () async {
    server.publish(_signed(1));
    final port = server.port;
    final scope = _open(server.feed);
    await _until(scope, (update) => update is Current);
    await server.stop();
    final later = await _Server.start(port: port);
    later.publish(_signed(2));
    await _until(scope, _offers(2));
  });

  test("when the network returns nobody waits", () async {
    final feed = server.feed;
    final port = server.port;
    await server.stop();
    final scope = _open(feed);
    while (scope.read(line) is! Waiting) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(scope.read(update), const Update.current());
    final later = await _Server.start(port: port);
    later.publish(_signed(2));
    final asked = Stopwatch()..start();
    await _Native.networkReturns();
    await _until(scope, _offers(2));
    expect(asked.elapsed, lessThan(const Duration(milliseconds: 900)));
  });

  test("a service that does not know the app is an error", () async {
    server._knowsTheApp = false;
    final scope = _open(server.feed);
    final failed = await _until(scope, (update) => update is Failed);
    expect((failed as Failed).error, isA<NotServed>());
  });

  test("the wait grows to five minutes and is never the same", () {
    for (final (failures, longest) in [(0, 2), (1, 4), (5, 64), (99, 300)]) {
      for (var i = 0; i < 100; i++) {
        final seconds = wait(failures).inMilliseconds / 1000;
        expect(seconds, inInclusiveRange(longest / 2, longest));
      }
    }
  });

  testWidgets("an app in the background has no line", (tester) async {
    final feed = _Said();
    final scope = _start(feed);
    await tester.pump();
    expect(feed._all.hasListener, isTrue);
    [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ].forEach(tester.binding.handleAppLifecycleStateChanged);
    await tester.pump();
    expect(feed._all.hasListener, isFalse);
    [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ].forEach(tester.binding.handleAppLifecycleStateChanged);
    await tester.pump();
    expect(feed._all.hasListener, isTrue);
    scope.dispose();
    await tester.pump();
    expect(feed._all.hasListener, isFalse);
  });

  testWidgets("it installs once nobody was there for ten minutes, "
      "and asks no sooner", (tester) async {
    final feed = _Said();
    final scope = _start(feed);
    native.idle = 0;
    feed.say(2);
    await tester.pumpAndSettle();
    expect(native._asked, 1);
    await tester.pump(const Duration(minutes: 9, seconds: 59));
    expect(native._asked, 1);
    native.idle = 540;
    await tester.pump(const Duration(seconds: 1));
    expect(native._asked, 2);
    native.idle = 600;
    await tester.pump(const Duration(minutes: 1));
    await _pumpUntil(tester, () => native._restarts == 1);
    scope.dispose();
    await tester.pump(Installer.awayAfter);
  });

  testWidgets("an app that is busy is left alone, and one that said no is "
      "asked again after ten minutes", (tester) async {
    final feed = _Said();
    final scope = _start(feed);
    native
      ..idle = 3600
      .._agreed = false;
    _busy(scope);
    await tester.pump();
    feed.say(2);
    await tester.pump(const Duration(hours: 1));
    expect(native.installed, isEmpty);
    _done(scope);
    await _pumpUntil(
      tester,
      () => native.installed.length == 1 && scope.read(update) is Available,
    );
    await tester.pump(const Duration(minutes: 9));
    expect(scope.read(update), isA<Available>());
    await tester.pump(const Duration(minutes: 1));
    await _pumpUntil(tester, () => native.installed.length == 2);
    await _pumpUntil(tester, () => scope.read(update) is Available);
    scope.dispose();
    await tester.pump(Installer.awayAfter);
  });
}

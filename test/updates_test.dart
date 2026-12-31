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
          silently.add(given["silently"] == true);
          return switch (_fails) {
            final code? => throw PlatformException(code: code),
            null => _agreed,
          };
        case "restart":
          _restarts++;
          return null;
        case "idle":
          _asked++;
          return idle;
        case "silence":
          return silence.name;
        case "livesOn":
          return _livesOn;
        case "hears":
          return null;
        case "sisters":
          _service = "${call.arguments}";
          return _sisters;
        case "bring":
          _brought.add(utf8.decode(call.arguments as Uint8List));
          return null;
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

  static Future<void> tells(News news) => _messenger.handlePlatformMessage(
    _channel.name,
    _channel.codec.encodeMethodCall(MethodCall(news.name)),
    (_) {},
  );

  /// The owner goes to another app.
  Future<void> leavesTheFront() {
    silence = Silence.now;
    return tells(News.silence);
  }

  /// A sister brings a document.
  Future<bool> hands(int build) {
    final decided = Completer<bool>();
    unawaited(
      _messenger.handlePlatformMessage(
        _channel.name,
        _channel.codec.encodeMethodCall(
          MethodCall("told", utf8.encode(_signed(build))),
        ),
        (answer) => decided.complete(
          _channel.codec.decodeEnvelope(answer ?? ByteData(0)) == true,
        ),
      ),
    );
    return decided.future;
  }

  List<String> _sisters = const [];
  String? _service;
  final _brought = <String>[];
  final installed = <String>[];
  final silently = <bool>[];
  var _restarts = 0;
  var _asked = 0;
  String? _fails;
  var _livesOn = false;
  Silence silence = Silence.never;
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
  var _knowsSeveral = true;
  final _asked = <String>[];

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
      case ["listen", final apps, "android"]
          when _knowsSeveral || !apps.contains(","):
        _asked.add(apps);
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
  final downloads = <int>[];

  /// Holds each download back until it is there.
  Future<void>? _slowness;

  void say(int build) => _all.add(utf8.encode(_signed(build)));

  @override
  Stream<Uint8List?> listen() => _all.stream;

  @override
  Stream<double> download(Release release, File to) async* {
    downloads.add(release.build);
    await _slowness;
    to.writeAsStringSync(_archive(release.build));
    yield 1;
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

Scope _awake(_Server server) {
  final scope = Scope(
    overrides: {
      updateFeed.overrideWith(
        Store.accum(
          (_) => Feed(
            push: server.feed.push.resolve("listen/org.example.notes/android"),
            files: server.feed.files,
          ),
        ),
      ),
      updateSisters.overrideWith(Store.accum((_) => true)),
      update,
    },
  );
  addTearDown(scope.dispose);
  return scope;
}

Future<void> _untilTrue(bool Function() holds) async {
  for (var i = 0; i < 1000 && !holds(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  expect(holds(), isTrue);
}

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

const _leave = [
  AppLifecycleState.inactive,
  AppLifecycleState.hidden,
  AppLifecycleState.paused,
];

const _comeBack = [
  AppLifecycleState.hidden,
  AppLifecycleState.inactive,
  AppLifecycleState.resumed,
];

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
    native._fails = "refused";
    server.publish(_signed(2));
    final scope = _open(server.feed);
    await _until(scope, _offers(2));
    await updateWanted(scope).settled;
    final failed = scope.read(update);
    expect((failed as Failed).error, isA<Refused>());
    expect(native._restarts, 0);
    native._fails = null;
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
    await _Native.tells(News.network);
    await _until(scope, _offers(2));
    expect(asked.elapsed, lessThan(const Duration(milliseconds: 900)));
  });

  test("a service that does not know the app is an error", () async {
    server._knowsTheApp = false;
    final scope = _open(server.feed);
    final failed = await _until(scope, (update) => update is Failed);
    expect((failed as Failed).error, isA<NotServed>());
  });

  test("an app that is awake listens for its sisters and brings them what is "
      "theirs", () async {
    native._sisters = ["org.example.tasks"];
    final scope = _awake(server)..read(update);
    await _untilTrue(() => server._asked.isNotEmpty);
    expect(server._asked, ["org.example.notes,org.example.tasks"]);
    expect(native._service, server.feed.push.toString());
    const theirs = "molt/v1 release\napp org.example.tasks\nbuild 7\n";
    server.publish(theirs);
    await _untilTrue(() => native._brought.isNotEmpty);
    expect(native._brought, [theirs]);
    expect(scope.read(update), const Update.current());
    server.publish(_signed(2));
    await _until(scope, _offers(2));
    native._sisters = ["org.example.tasks", "org.example.words"];
    await _Native.tells(News.sisters);
    await _untilTrue(() => server._asked.length == 2);
    expect(
      server._asked.last,
      "org.example.notes,org.example.tasks,org.example.words",
    );
  });

  test(
    "a service that knows no sisters still tells the app of its own",
    () async {
      native._sisters = ["org.example.tasks"];
      server
        .._knowsSeveral = false
        ..publish(_signed(2));
      final scope = _awake(server);
      await _until(scope, _offers(2));
      expect(server._asked, ["org.example.notes"]);
    },
  );

  test(
    "what a sister brings goes in at once, unless something goes on",
    () async {
      native.silence = Silence.now;
      final scope = _open(server.feed);
      await _until(scope, (update) => update is Current);
      expect(await native.hands(1), isTrue);
      expect(native.installed, isEmpty);
      _busy(scope);
      expect(await native.hands(2), isFalse);
      expect(native.installed, isEmpty);
      _done(scope);
      await _untilTrue(() => native.installed.length == 1);
      expect(native.silently, [true]);
    },
  );

  test("what the system does not let in unasked is left", () async {
    final scope = _open(server.feed);
    await _until(scope, (update) => update is Current);
    expect(await native.hands(2), isTrue);
    native
      ..silence = Silence.now
      .._fails = "refused";
    expect(await native.hands(3), isTrue);
    native._fails = "failed";
    expect(await native.hands(4), isFalse);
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
    _leave.forEach(tester.binding.handleAppLifecycleStateChanged);
    await tester.pump();
    expect(feed._all.hasListener, isFalse);
    _comeBack.forEach(tester.binding.handleAppLifecycleStateChanged);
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

  testWidgets("an app that a service keeps running keeps its line in the "
      "background", (tester) async {
    native._livesOn = true;
    final feed = _Said();
    final scope = _start(feed);
    await tester.pump();
    _leave.forEach(tester.binding.handleAppLifecycleStateChanged);
    await tester.pump();
    expect(feed._all.hasListener, isTrue);
    _comeBack.forEach(tester.binding.handleAppLifecycleStateChanged);
    scope.dispose();
    await tester.pump();
  });

  group("where the system installs silently", () {
    late _Said feed;
    late Scope scope;

    /// Within the test, whose clock the store is to go by.
    void begin(Silence silence, {String? fails}) {
      native
        ..idle = null
        ..silence = silence
        .._fails = fails;
      feed = _Said();
      scope = _start(feed);
    }

    /// Every wait of the store ends, so that the test may.
    Future<void> end(WidgetTester tester) async {
      scope.dispose();
      await tester.pump(Installer.awayAfter);
    }

    Future<void> settle(WidgetTester tester) => tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );

    /// It is on offer, and nothing goes on behind that.
    Future<void> isOffered(WidgetTester tester) => _pumpUntil(
      tester,
      () => scope.read(update) is Available && feed.downloads.isNotEmpty,
    );

    testWidgets("a release is fetched at once and goes in when the owner "
        "leaves the app, not before", (tester) async {
      begin(Silence.later);
      feed.say(2);
      await isOffered(tester);
      await tester.pump(const Duration(hours: 1));
      await settle(tester);
      expect(native.installed, isEmpty);
      await native.leavesTheFront();
      await _pumpUntil(tester, () => native.installed.isNotEmpty);
      expect(native.silently, [true]);
      expect(feed.downloads, [2]);
      await end(tester);
    });

    testWidgets("an app that is busy is not replaced behind the owner's back "
        "either", (tester) async {
      begin(Silence.later);
      _busy(scope);
      feed.say(2);
      await isOffered(tester);
      await native.leavesTheFront();
      await settle(tester);
      await tester.pump();
      expect(native.installed, isEmpty);
      _done(scope);
      await _pumpUntil(tester, () => native.installed.isNotEmpty);
      expect(feed.downloads, [2]);
      await end(tester);
    });

    testWidgets("what the system asks about waits for the owner, and is not "
        "fetched again", (tester) async {
      begin(Silence.now, fails: "yes");
      feed.say(2);
      await _pumpUntil(tester, () => native.installed.isNotEmpty);
      await isOffered(tester);
      for (var hour = 0; hour < 3; hour++) {
        await native.leavesTheFront();
        await settle(tester);
        await tester.pump(const Duration(hours: 1));
      }
      expect(native.installed, hasLength(1));
      native._fails = null;
      updateWanted(scope);
      await _pumpUntil(tester, () => native.installed.length == 2);
      expect(native.silently, [true, false]);
      expect(feed.downloads, [2]);
      await end(tester);
    });

    testWidgets("one that failed is tried again after ten minutes, not each "
        "time that the owner leaves", (tester) async {
      begin(Silence.now, fails: "failed");
      feed.say(2);
      await _pumpUntil(tester, () => scope.read(update) is Failed);
      await native.leavesTheFront();
      await settle(tester);
      await tester.pump(const Duration(minutes: 9));
      expect(native.installed, hasLength(1));
      await tester.pump(const Duration(minutes: 1));
      await _pumpUntil(tester, () => native.installed.length == 2);
      expect(feed.downloads, [2]);
      await _pumpUntil(tester, () => scope.read(update) is Failed);
      await end(tester);
    });

    testWidgets("a refused one waits for another release", (tester) async {
      begin(Silence.now, fails: "refused");
      feed.say(2);
      await _pumpUntil(tester, () => scope.read(update) is Failed);
      await native.leavesTheFront();
      await settle(tester);
      await tester.pump(const Duration(hours: 1));
      expect(native.installed, hasLength(1));
      native._fails = null;
      feed.say(3);
      await _pumpUntil(tester, () => native.installed.length == 2);
      expect(native.installed.last, _archive(3));
      await end(tester);
    });

    testWidgets("who asks for it during the download gets it in front", (
      tester,
    ) async {
      begin(Silence.later);
      final slow = Completer<void>();
      feed
        .._slowness = slow.future
        ..say(2);
      await _pumpUntil(tester, () => scope.read(update) is Fetching);
      updateWanted(scope);
      slow.complete();
      await _pumpUntil(tester, () => native.installed.isNotEmpty);
      expect(native.silently, [false]);
      expect(feed.downloads, [2]);
      await end(tester);
    });
  });
}

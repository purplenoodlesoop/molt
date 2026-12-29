import "dart:io";
import "dart:isolate";

/// Builds the installer and puts it into the app being built. Run it as the
/// last script phase of an Xcode target, whose settings it reads from the
/// environment; Xcode then seals it together with the app.
Future<void> main() async {
  final library = await Isolate.resolvePackageUri(
    Uri.parse("package:molt/molt.dart"),
  );
  if (library == null) {
    throw StateError("run this as `dart run molt:embed`");
  }
  final sources = Directory.fromUri(
    library.resolve("../macos/installer/Sources/Installer"),
  );
  final settings = _Settings(Platform.environment);
  final service = Directory(
    "${settings.need("TARGET_BUILD_DIR")}/${settings.need("CONTENTS_FOLDER_PATH")}"
    "/XPCServices/${settings.identifier}.xpc",
  );
  if (service.existsSync()) {
    await service.delete(recursive: true);
  }
  await Directory("${service.path}/Contents/MacOS").create(recursive: true);
  await File(
    "${service.path}/Contents/Info.plist",
  ).writeAsString(settings.plist);

  final work = await Directory.systemTemp.createTemp("molt-embed-");
  try {
    final built = [
      for (final architecture in settings.need("ARCHS").split(" "))
        (architecture: architecture, path: "${work.path}/$architecture"),
    ];
    for (final (:architecture, :path) in built) {
      await _run([
        "/usr/bin/xcrun", "--sdk", "macosx", "swiftc", "-O", //
        "-target", "$architecture-apple-macos${settings.oldest}",
        "-module-name", "Installer", "-o", path,
        for (final file in sources.listSync())
          if (file.path.endsWith(".swift")) file.path,
      ]);
    }
    await _run([
      "/usr/bin/lipo", "-create", //
      "-output", "${service.path}/Contents/MacOS/installer",
      for (final (:path, architecture: _) in built) path,
    ]);
  } finally {
    await work.delete(recursive: true);
  }
  await _run([
    "/usr/bin/codesign", "--force", "--sign", settings.signer, //
    ...settings.signingFlags,
    service.path,
  ]);
}

Future<void> _run(List<String> command) async {
  final process = await Process.start(
    command.first,
    command.skip(1).toList(),
    mode: ProcessStartMode.inheritStdio,
  );
  final code = await process.exitCode;
  if (code != 0) {
    stderr.writeln("error: ${command.first} ended with $code");
    exit(code);
  }
}

extension type _Settings(Map<String, String> _environment) {
  String need(String name) =>
      _environment[name] ??
      (throw StateError("$name is not set: run this from an Xcode phase"));

  String get identifier => "${need("PRODUCT_BUNDLE_IDENTIFIER")}.molt";

  String get oldest => need("MACOSX_DEPLOYMENT_TARGET");

  String get signer {
    final identity = _environment["EXPANDED_CODE_SIGN_IDENTITY"] ?? "";
    return identity.isEmpty ? "-" : identity;
  }

  List<String> get signingFlags {
    final others = (_environment["OTHER_CODE_SIGN_FLAGS"] ?? "").split(" ");
    return [
      if (_environment["ENABLE_HARDENED_RUNTIME"] == "YES") ...[
        "--options",
        "runtime",
      ],
      others.firstWhere(
        (flag) => flag.startsWith("--timestamp"),
        orElse: () => "--timestamp=none",
      ),
    ];
  }

  String get plist =>
      '''
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleIdentifier</key>
	<string>$identifier</string>
	<key>CFBundleName</key>
	<string>installer</string>
	<key>CFBundleExecutable</key>
	<string>installer</string>
	<key>CFBundlePackageType</key>
	<string>XPC!</string>
	<key>CFBundleShortVersionString</key>
	<string>1.0</string>
	<key>CFBundleVersion</key>
	<string>1</string>
	<key>LSMinimumSystemVersion</key>
	<string>$oldest</string>
	<key>XPCService</key>
	<dict>
		<key>ServiceType</key>
		<string>Application</string>
	</dict>
</dict>
</plist>
''';
}

import CryptoKit
import XCTest

@testable import Installer

@available(macOS 26, *)
private struct Owner {
  let classical = Curve25519.Signing.PrivateKey()
  let quantum = try! MLDSA65.PrivateKey()

  private var keys: (Data, Data) {
    (classical.publicKey.rawRepresentation, quantum.publicKey.rawRepresentation)
  }

  var pin: String { Release.digest(Data("molt/v1 keys\0".utf8) + keys.0 + keys.1) }

  func sign(app: String = "org.example.notes", platform: String = "macos", build: Int, _ archive: Data)
    -> Data
  {
    let body = """
      app \(app)
      platform \(platform)
      build \(build)
      version 1.\(build)
      file notes.zip
      size \(archive.count)
      sha256 \(Release.digest(archive))

      """
    let message = Data("molt/v1 release\0\(body)".utf8)
    let first = try! classical.signature(for: message).base64EncodedString()
    let second = try! quantum.signature(for: message).base64EncodedString()
    return Data(
      """
      molt/v1 release
      \(body)
      ed25519 \(keys.0.base64EncodedString()) \(first)
      ml-dsa-65 \(keys.1.base64EncodedString()) \(second)

      """.utf8)
  }
}

@available(macOS 26, *)
final class InstallerTests: XCTestCase {
  private let owner = Owner()
  private var folder: URL!

  override func setUpWithError() throws {
    folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
  }

  override func tearDownWithError() throws {
    try FileManager.default.removeItem(at: folder)
  }

  private static let vectors = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("vectors")

  private func vector(_ name: String) throws -> Data {
    try Data(contentsOf: Self.vectors.appendingPathComponent(name))
  }

  private func vectorPin() throws -> String {
    try String(decoding: vector("pin"), as: UTF8.self).trimmingCharacters(in: .newlines)
  }

  func testReadsWhatTheSigningToolWrites() throws {
    let release = try Release(document: vector("signed.txt"), pin: vectorPin())
    XCTAssertEqual(release.app, "org.example.notes")
    XCTAssertEqual(release.build, 41)
    XCTAssertEqual(release.file, "example.bin")
    XCTAssertEqual(release.sha256, Release.digest(try vector("example.bin")))
  }

  func testRefusesADocumentWithAnyByteChanged() throws {
    let signed = try vector("signed.txt")
    let pin = try vectorPin()
    let places = Set((0..<200).map { $0 * signed.count / 200 } + Array(0..<220))
    for place in places {
      var changed = signed
      changed[place] = changed[place] == 0x41 ? 0x42 : 0x41
      XCTAssertThrowsError(try Release(document: changed, pin: pin), "byte \(place)")
    }
    XCTAssertThrowsError(try Release(document: signed + Data("\n".utf8), pin: pin))
    XCTAssertThrowsError(try Release(document: signed.dropLast(), pin: pin))
  }

  func testRefusesKeysOfAnother() throws {
    XCTAssertThrowsError(try Release(document: vector("other-keys.txt"), pin: vectorPin()))
  }

  func testRefusesWhenOnlyOneSignatureHolds() throws {
    let lines = String(decoding: owner.sign(build: 2, Data("a".utf8)), as: UTF8.self)
      .components(separatedBy: "\n")
    let others = String(decoding: owner.sign(build: 3, Data("a".utf8)), as: UTF8.self)
      .components(separatedBy: "\n")
    for line in [9, 10] {
      var mixed = lines
      mixed[line] = others[line]
      XCTAssertThrowsError(
        try Release(document: Data(mixed.joined(separator: "\n").utf8), pin: owner.pin))
    }
  }

  private func makeApp(build: Int, identifier: String = "org.example.notes", in name: String) throws
    -> URL
  {
    let app = folder.appendingPathComponent(name).appendingPathComponent("Notes.app")
    let code = app.appendingPathComponent("Contents/MacOS")
    try FileManager.default.createDirectory(at: code, withIntermediateDirectories: true)
    let info: [String: Any] = [
      "CFBundleIdentifier": identifier, "CFBundleVersion": String(build),
      "CFBundleExecutable": "notes", "CFBundlePackageType": "APPL", "MoltKey": owner.pin,
    ]
    try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
      .write(to: app.appendingPathComponent("Contents/Info.plist"))
    try FileManager.default.copyItem(
      at: URL(fileURLWithPath: "/usr/bin/true"), to: code.appendingPathComponent("notes"))
    try run("/usr/bin/codesign", "--force", "--sign", "-", app.path)
    return app
  }

  private func run(_ tool: String, _ arguments: String...) throws {
    let process = try Process.run(URL(fileURLWithPath: tool), arguments: arguments)
    process.waitUntilExit()
    XCTAssertEqual(process.terminationStatus, 0, tool)
  }

  private func pack(_ app: URL) throws -> Data {
    let zip = folder.appendingPathComponent(UUID().uuidString)
    try run("/usr/bin/ditto", "-c", "-k", "--keepParent", app.path, zip.path)
    return try Data(contentsOf: zip)
  }

  private func install(_ document: Data, _ archive: Data, over app: URL) throws {
    let file = folder.appendingPathComponent(UUID().uuidString)
    try archive.write(to: file)
    try Replacement(app: AppBundle(url: app))
      .install(document, from: FileHandle(forReadingFrom: file))
  }

  func testReplacesTheApp() throws {
    let app = try makeApp(build: 1, in: "installed")
    let archive = try pack(makeApp(build: 2, in: "next"))
    try install(owner.sign(build: 2, archive), archive, over: app)
    XCTAssertEqual(try AppBundle(url: app).build(), 2)
    try AppBundle(url: app).checkSeal()
  }

  func testLeavesTheAppAloneWhenItRefuses() throws {
    let app = try makeApp(build: 5, in: "installed")
    let next = try makeApp(build: 6, in: "next")
    let archive = try pack(next)
    let older = try pack(makeApp(build: 4, in: "older"))
    let same = try pack(makeApp(build: 5, in: "same"))
    let stranger = try pack(makeApp(build: 6, identifier: "org.example.other", in: "stranger"))
    var tampered = archive
    tampered[archive.count / 2] ^= 1
    try Data("changed".utf8).write(to: next.appendingPathComponent("Contents/MacOS/notes"))
    let broken = try pack(next)

    let refused: [(String, Data, Data)] = [
      ("older", owner.sign(build: 4, older), older),
      ("same", owner.sign(build: 5, same), same),
      ("tampered", owner.sign(build: 6, archive), tampered),
      ("longer", owner.sign(build: 6, archive), archive + Data([0])),
      ("shorter", owner.sign(build: 6, archive), archive.dropLast()),
      ("signed by another", Owner().sign(build: 6, archive), archive),
      ("another platform's", owner.sign(platform: "android", build: 6, archive), archive),
      ("another app's", owner.sign(app: "org.example.other", build: 6, stranger), stranger),
      ("another app inside", owner.sign(build: 6, stranger), stranger),
      ("an older app inside", owner.sign(build: 6, older), older),
      ("a broken seal", owner.sign(build: 6, broken), broken),
    ]
    for (what, document, given) in refused {
      XCTAssertThrowsError(try install(document, given, over: app), what) {
        XCTAssert($0 is Refused, "\(what): \($0)")
      }
      XCTAssertEqual(try AppBundle(url: app).build(), 5, what)
    }
  }
}

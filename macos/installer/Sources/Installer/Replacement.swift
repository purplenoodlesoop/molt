import CryptoKit
import Foundation

struct Failure: Error {
  let message: String
}

/// Puts releases in the place of one app.
struct Replacement {
  let app: AppBundle

  /// A release of this app, for this platform, signed with the pinned key.
  func read(_ document: Data) throws -> Release {
    let release = try Release(document: document, pin: app.pin())
    guard release.platform == "macos", try release.app == app.identifier()
    else { throw Refused(reason: "a release of something else") }
    return release
  }

  func isNewer(_ release: Release) throws -> Bool {
    try release.build > app.build()
  }

  /// The archive is copied first and only the copy is looked at, so nobody can
  /// change it between the check and the use. The two bundles then trade places
  /// in one step: there is always a whole app where the app is.
  func install(_ document: Data, from archive: FileHandle) throws {
    let release = try read(document)
    guard try isNewer(release) else { throw Refused(reason: "not newer than what is installed") }
    let files = FileManager.default
    let desk = try files.url(
      for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: app.url, create: true)
    defer { try? files.removeItem(at: desk) }

    let copy = desk.appendingPathComponent("archive")
    try Self.copy(archive, to: copy, as: release)
    let unpacked = desk.appendingPathComponent("unpacked")
    try Self.run("/usr/bin/ditto", ["-x", "-k", copy.path, unpacked.path])
    let found = try files.contentsOfDirectory(at: unpacked, includingPropertiesForKeys: nil)
      .filter { $0.pathExtension == "app" }
    guard found.count == 1 else { throw Refused(reason: "not one app in the archive") }

    let next = AppBundle(url: found[0])
    guard try next.identifier() == release.app, try next.build() == release.build
    else { throw Refused(reason: "the app inside is not the one described") }
    try next.checkSeal()

    guard renamex_np(next.url.path, app.url.path, UInt32(RENAME_SWAP)) == 0 else {
      throw Failure(
        message: "\(app.url.path) could not be replaced: \(String(cString: strerror(errno)))")
    }
  }

  private static func copy(_ archive: FileHandle, to copy: URL, as release: Release) throws {
    guard FileManager.default.createFile(atPath: copy.path, contents: nil)
    else { throw Failure(message: "no room to unpack the update") }
    let out = try FileHandle(forWritingTo: copy)
    defer { try? out.close() }
    var hash = SHA256()
    var size: Int64 = 0
    while let chunk = try archive.read(upToCount: 1 << 20), !chunk.isEmpty {
      size += Int64(chunk.count)
      guard size <= release.size else { break }
      hash.update(data: chunk)
      try out.write(contentsOf: chunk)
    }
    guard size == release.size, Release.hex(hash.finalize()) == release.sha256
    else { throw Refused(reason: "the file is not the one described") }
  }

  private static func run(_ tool: String, _ arguments: [String]) throws {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: tool)
    process.arguments = arguments
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    try process.run()
    process.waitUntilExit()
    guard process.terminationStatus == 0
    else { throw Failure(message: "\(tool) ended with \(process.terminationStatus)") }
  }
}

import CryptoKit
import Foundation

struct Refused: Error {
  let reason: String
}

/// A release its owner signed, twice: with Ed25519 and with ML-DSA-65. A
/// document is accepted only in its one exact form, and only when both keys
/// together have the digest pinned in the app and both signatures hold.
struct Release: Equatable {
  let app: String
  let platform: String
  let build: Int64
  let version: String
  let file: String
  let size: Int64
  let sha256: String

  private static let form = try! NSRegularExpression(
    pattern: #"\Amolt/v1 release\n"#
      + #"(app ([A-Za-z0-9._-]+)\n"#
      + #"platform (macos|android)\n"#
      + #"build ([1-9][0-9]{0,17})\n"#
      + #"version ([0-9A-Za-z.+-]+)\n"#
      + #"file ([A-Za-z0-9][A-Za-z0-9._-]*)\n"#
      + #"size ([1-9][0-9]{0,11})\n"#
      + #"sha256 ([0-9a-f]{64})\n)\n"#
      + #"ed25519 ([A-Za-z0-9+/=]+) ([A-Za-z0-9+/=]+)\n"#
      + #"ml-dsa-65 ([A-Za-z0-9+/=]+) ([A-Za-z0-9+/=]+)\n\z"#)

  init(document: Data, pin: String) throws {
    guard document.count <= 16 * 1024, let text = String(data: document, encoding: .ascii),
      let match = Self.form.firstMatch(in: text, range: NSRange(text.startIndex..., in: text))
    else { throw Refused(reason: "malformed document") }
    let part = (1..<match.numberOfRanges).map { String(text[Range(match.range(at: $0), in: text)!]) }
    let decoded = part[8...].compactMap { Data(base64Encoded: $0) }
    guard decoded.count == 4, let build = Int64(part[3]), let size = Int64(part[6])
    else { throw Refused(reason: "malformed document") }

    let (classicalKey, classicalSignature) = (decoded[0], decoded[1])
    let (quantumKey, quantumSignature) = (decoded[2], decoded[3])
    guard classicalKey.count == 32, quantumKey.count == 1952,
      Self.digest(Data("molt/v1 keys\0".utf8) + classicalKey + quantumKey) == pin
    else { throw Refused(reason: "keys are not the pinned ones") }

    let message = Data("molt/v1 release\0\(part[0])".utf8)
    guard #available(macOS 26, *) else {
      throw Refused(reason: "this macOS cannot check ML-DSA-65")
    }
    let classical = try Curve25519.Signing.PublicKey(rawRepresentation: classicalKey)
    let quantum = try MLDSA65.PublicKey(rawRepresentation: quantumKey)
    guard classical.isValidSignature(classicalSignature, for: message),
      quantum.isValidSignature(quantumSignature, for: message)
    else { throw Refused(reason: "bad signature") }

    app = part[1]
    platform = part[2]
    self.build = build
    version = part[4]
    file = part[5]
    self.size = size
    sha256 = part[7]
  }

  static func digest(_ data: Data) -> String {
    hex(SHA256.hash(data: data))
  }

  static func hex(_ digest: SHA256.Digest) -> String {
    digest.map { String(format: "%02x", $0) }.joined()
  }
}

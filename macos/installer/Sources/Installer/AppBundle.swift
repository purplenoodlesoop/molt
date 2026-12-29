import Foundation
import Security

/// An app on disk. Its Info.plist is read afresh each time, since a bundle can
/// be replaced under a process that is running from it.
struct AppBundle {
  let url: URL

  private func info() throws -> [String: Any] {
    let plist = try Data(contentsOf: url.appendingPathComponent("Contents/Info.plist"))
    let read = try PropertyListSerialization.propertyList(from: plist, format: nil)
    return read as? [String: Any] ?? [:]
  }

  func identifier() throws -> String {
    guard let identifier = try info()["CFBundleIdentifier"] as? String
    else { throw Refused(reason: "\(url.lastPathComponent) has no identifier") }
    return identifier
  }

  func build() throws -> Int64 {
    guard let text = try info()["CFBundleVersion"] as? String, let build = Int64(text)
    else { throw Refused(reason: "\(url.lastPathComponent) has no whole build number") }
    return build
  }

  func pin() throws -> String {
    guard let pin = try info()["MoltKey"] as? String,
      pin.range(of: #"\A[0-9a-f]{64}\z"#, options: .regularExpression) != nil
    else { throw Refused(reason: "\(url.lastPathComponent) pins no key") }
    return pin
  }

  /// Whether every file is as it was when the bundle was signed.
  func checkSeal() throws {
    var code: SecStaticCode?
    let flags = SecCSFlags(
      rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate)
    guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code,
      SecStaticCodeCheckValidity(code, flags, nil) == errSecSuccess
    else { throw Refused(reason: "\(url.lastPathComponent) is damaged") }
  }
}

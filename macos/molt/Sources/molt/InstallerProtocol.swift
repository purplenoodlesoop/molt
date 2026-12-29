import Foundation

/// What the app may ask of the installer inside its bundle. The installer runs
/// outside the app's sandbox, so it trusts nothing it is given here: it does
/// nothing but put a newer, signed release of this very app in its place.
@objc(MoltInstallerProtocol)
public protocol InstallerProtocol {
  /// What the document says, or nil when it is refused.
  func read(_ document: Data, reply: @escaping ([String: Any]?) -> Void)

  /// Puts the release in the app's place, to be opened once the app has quit.
  /// The app is opened behind the others unless `inFront`.
  func install(
    _ document: Data, archive: FileHandle, inFront: Bool, reply: @escaping (InstallFailure?) -> Void
  )
}

/// Refused says nothing of why; anything else is a fault worth reading.
@objc(MoltInstallFailure)
public final class InstallFailure: NSObject, NSSecureCoding {
  public static let supportsSecureCoding = true
  public let refused: Bool
  public let message: String

  public init(refused: Bool, message: String) {
    self.refused = refused
    self.message = message
  }

  public required init?(coder: NSCoder) {
    refused = coder.decodeBool(forKey: "refused")
    message = coder.decodeObject(of: NSString.self, forKey: "message") as String? ?? ""
  }

  public func encode(with coder: NSCoder) {
    coder.encode(refused, forKey: "refused")
    coder.encode(message as NSString, forKey: "message")
  }
}

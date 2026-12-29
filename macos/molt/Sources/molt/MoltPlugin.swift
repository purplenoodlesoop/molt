import Cocoa
import FlutterMacOS

public final class MoltPlugin: NSObject, FlutterPlugin {
  private var connection: NSXPCConnection?

  public static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(name: "molt", binaryMessenger: registrar.messenger)
    registrar.addMethodCallDelegate(MoltPlugin(), channel: channel)
  }

  public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "read":
      guard let document = call.arguments as? FlutterStandardTypedData else {
        return result(Self.misused)
      }
      installer(result)?.read(document.data) { said in
        DispatchQueue.main.async { result(said) }
      }
    case "install":
      guard let given = call.arguments as? [String: Any],
        let document = given["document"] as? FlutterStandardTypedData,
        let path = given["path"] as? String,
        let archive = FileHandle(forReadingAtPath: path)
      else { return result(Self.misused) }
      installer(result)?.install(document.data, archive: archive, inFront: NSApp.isActive) {
        failure in
        DispatchQueue.main.async {
          result(
            failure.map {
              FlutterError(
                code: $0.refused ? "refused" : "failed", message: $0.message, details: nil)
            } ?? true)
        }
      }
    case "restart":
      result(nil)
      DispatchQueue.main.async { NSApp.terminate(nil) }
    case "idle":
      let anything = CGEventType(rawValue: ~0)!
      result(CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anything))
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private static let misused = FlutterError(code: "failed", message: "bad arguments", details: nil)

  private func installer(_ result: @escaping FlutterResult) -> InstallerProtocol? {
    let current = connection ?? connect()
    return current.remoteObjectProxyWithErrorHandler { error in
      DispatchQueue.main.async {
        result(FlutterError(code: "failed", message: error.localizedDescription, details: nil))
      }
    } as? InstallerProtocol
  }

  private func connect() -> NSXPCConnection {
    let identifier = "\(Bundle.main.bundleIdentifier ?? "").molt"
    let made = NSXPCConnection(serviceName: identifier)
    made.remoteObjectInterface = NSXPCInterface(with: InstallerProtocol.self)
    made.invalidationHandler = { [weak self] in
      DispatchQueue.main.async { self?.connection = nil }
    }
    made.resume()
    connection = made
    return made
  }
}

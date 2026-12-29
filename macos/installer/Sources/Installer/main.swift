import Foundation

/// The installer is at Some.app/Contents/XPCServices/its.xpc.
let app = Bundle.main.bundleURL
  .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
let service = Service(app: app)
let listener = NSXPCListener.service()
listener.delegate = service
listener.resume()

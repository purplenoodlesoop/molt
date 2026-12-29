import Foundation
import os

final class Service: NSObject, NSXPCListenerDelegate, InstallerProtocol {
  private let log = Logger(subsystem: "molt", category: "installer")
  private let work = DispatchQueue(label: "molt")
  private let replacement: Replacement

  init(app: URL) {
    replacement = Replacement(app: AppBundle(url: app))
  }

  func listener(_ listener: NSXPCListener, shouldAcceptNewConnection new: NSXPCConnection) -> Bool {
    new.exportedInterface = NSXPCInterface(with: InstallerProtocol.self)
    new.exportedObject = self
    new.resume()
    return true
  }

  func read(_ document: Data, reply: @escaping ([String: Any]?) -> Void) {
    work.async { [self] in
      do {
        let release = try replacement.read(document)
        reply([
          "build": release.build,
          "version": release.version,
          "file": release.file,
          "size": release.size,
          "newer": try replacement.isNewer(release),
        ])
      } catch {
        note(error)
        reply(nil)
      }
    }
  }

  func install(
    _ document: Data, archive: FileHandle, inFront: Bool, reply: @escaping (InstallFailure?) -> Void
  ) {
    guard let caller = NSXPCConnection.current()?.processIdentifier else { return }
    work.async { [self] in
      do {
        try replacement.install(document, from: archive)
        try Reopening.schedule(replacement.app.url, after: caller, inFront: inFront)
        reply(nil)
      } catch let failure as Failure {
        note(failure)
        reply(InstallFailure(refused: false, message: failure.message))
      } catch {
        note(error)
        reply(InstallFailure(refused: true, message: "refused"))
      }
    }
  }

  private func note(_ error: Error) {
    log.error("\(String(describing: error), privacy: .public)")
  }
}

import Foundation

/// Opens the app again once the process that asked has quit. In a session of
/// its own, since the installer ends with the app it belongs to. An app that is
/// still there after a minute has kept itself open, and is left alone.
enum Reopening {
  private static let script = """
    tries=0
    while kill -0 "$1" 2>/dev/null; do
      tries=$((tries + 1))
      [ "$tries" -le 300 ] || exit 0
      sleep 0.2
    done
    app="$2"
    shift 2
    exec /usr/bin/open "$@" "$app"
    """

  static func schedule(_ app: URL, after process: pid_t, inFront: Bool) throws {
    var attributes: posix_spawnattr_t?
    posix_spawnattr_init(&attributes)
    defer { posix_spawnattr_destroy(&attributes) }
    posix_spawnattr_setflags(
      &attributes, Int16(POSIX_SPAWN_SETSID | POSIX_SPAWN_CLOEXEC_DEFAULT))
    let arguments =
      ["/bin/sh", "-c", script, "molt", String(process), app.path] + (inFront ? [] : ["-g"])
    var words = arguments.map { strdup($0) }
    defer { words.forEach { free($0) } }
    words.append(nil)
    var child: pid_t = 0
    let failed = posix_spawn(&child, "/bin/sh", nil, &attributes, words, environ)
    guard failed == 0
    else { throw Failure(message: "the app cannot be opened again: \(String(cString: strerror(failed)))") }
  }
}

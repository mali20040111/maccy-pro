import AppKit
import Darwin
import Foundation

@main enum InstallMaccy {
  static let identifier = "org.p0deje.Maccy"
  static let executable = "Maccy"
  static let registration = "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"

  static func process(at url: URL, strictOthers: Bool = false) throws -> NSRunningApplication? {
    let target = url.resolvingSymlinksInPath().standardizedFileURL
    let binary = target.appendingPathComponent("Contents/MacOS/\(executable)")
    let all = NSRunningApplication.runningApplications(withBundleIdentifier: identifier).filter { !$0.isTerminated }
    let matches = all.filter {
      $0.bundleURL?.resolvingSymlinksInPath().standardizedFileURL.path == target.path &&
      $0.executableURL?.resolvingSymlinksInPath().standardizedFileURL.path == binary.path
    }
    guard matches.count <= 1, !strictOthers || all.count == matches.count else {
      throw InstallError("Multiple or foreign Maccy processes; refusing to operate on another copy")
    }
    return matches.first
  }

  static func stop(_ url: URL) throws {
    guard let app = try process(at: url) else { return }
    // Do not send application Quit: Maccy may be configured to erase history on Quit.
    let pid = app.processIdentifier
    guard pid > 1, !app.isTerminated, try process(at: url)?.processIdentifier == pid,
          Darwin.kill(pid, SIGTERM) == 0 || errno == ESRCH else { throw InstallError("Could not stop the installed process") }
    let until = ProcessInfo.processInfo.systemUptime + 6
    repeat {
      if try process(at: url) == nil { return }
      RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))
    } while ProcessInfo.processInfo.systemUptime < until
    throw InstallError("Timed out waiting for the installed process to exit (not force-killed)")
  }

  static func launch(_ url: URL) throws {
    try InstallFS.run("/usr/bin/open", ["-g", url.path])
    let until = ProcessInfo.processInfo.systemUptime + 15
    var observed: (pid_t, Double)?
    repeat {
      let now = ProcessInfo.processInfo.systemUptime
      if let app = try process(at: url, strictOthers: true), app.isFinishedLaunching {
        if let (pid, since) = observed, app.processIdentifier == pid {
          if now - since >= 1.5 { return }
        } else { observed = (app.processIdentifier, now) }
      } else { observed = nil }
      RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))
    } while ProcessInfo.processInfo.systemUptime < until
    throw InstallError("New process did not finish launching and stay alive at the installed path")
  }

  static func reg(_ arg: String, _ url: URL) {
    guard access(registration, X_OK) == 0 else { return }
    do { try InstallFS.run(registration, [arg, url.path]) }
    catch { fputs("Warning: LaunchServices: \(error)\n", stderr) }
  }

  static func main() {
    guard CommandLine.arguments.count == 2 else { fputs("Usage: install-maccy BUILT_MACCY_APP\n", stderr); exit(2) }
    let source = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
    let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    let built = repo.appendingPathComponent(".build/DerivedData/Build/Products/Release/Maccy.app")
    guard source.standardizedFileURL.path == built.standardizedFileURL.path else {
      fputs("Refusing cleanup of a source outside this checkout's built product.\n", stderr); exit(2)
    }
    let hooks = InstallHooks(copy: { try InstallFS.run("/usr/bin/ditto", [$0.path, $1.path]) },
                             running: { try process(at: $0) != nil }, stop: stop, launchAndVerify: launch,
                             register: { reg("-f", $0) }, unregister: { reg("-u", $0) })
    do {
      let destination = URL(fileURLWithPath: "/Applications/Maccy.app")
      _ = try process(at: destination, strictOthers: true)
      try MaccyInstallTransaction(source: source, destination: destination, identifier: identifier,
                                  executable: executable, hooks: hooks).install()
    } catch { fputs("\(error)\n", stderr); exit(1) }
  }
}

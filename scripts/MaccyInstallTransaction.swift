import AppKit
import Darwin
import Foundation

struct InstallError: Error, CustomStringConvertible {
  let description: String
  init(_ message: String) { description = message }
}

enum InstallFS {
  struct FileID: Equatable {
    let dev: dev_t
    let ino: ino_t
  }
  struct BundleID: Equatable {
    let file: FileID
    let cdhash: String
  }

  static func directoryID(_ url: URL) throws -> FileID? {
    var info = stat()
    if lstat(url.path, &info) != 0 {
      if errno == ENOENT { return nil }
      throw InstallError("Cannot inspect \(url.path): \(String(cString: strerror(errno)))")
    }
    guard (info.st_mode & S_IFMT) == S_IFDIR else { throw InstallError("Not a plain directory: \(url.path)") }
    return FileID(dev: info.st_dev, ino: info.st_ino)
  }

  @discardableResult
  static func run(_ executable: String, _ args: [String]) throws -> String {
    let proc = Process(), pipe = Pipe()
    proc.executableURL = URL(fileURLWithPath: executable)
    proc.arguments = args
    proc.standardOutput = pipe; proc.standardError = pipe
    try proc.run()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    proc.waitUntilExit()
    let output = String(decoding: data, as: UTF8.self)
    guard proc.terminationStatus == 0 else { throw InstallError("\(executable) failed (\(proc.terminationStatus)): \(output)") }
    return output
  }

  static func privateDir(in parent: URL) throws -> URL {
    let dir = parent.appendingPathComponent(".maccy-install-\(UUID().uuidString).noindex")
    guard mkdir(dir.path, 0o700) == 0 else { throw InstallError("Cannot create private staging folder in \(parent.path): \(String(cString: strerror(errno)))") }
    return dir
  }

  static func move(_ from: URL, _ to: URL, swap: Bool = false) throws {
    // EXCL protects intervening files; SWAP leaves either complete version at
    // the final path. Never fall back to delete-before-copy on unsupported volumes.
    guard renamex_np(from.path, to.path, UInt32(swap ? RENAME_SWAP : RENAME_EXCL)) == 0 else {
      throw InstallError("Cannot \(swap ? "exchange" : "move") \(from.path) and \(to.path): \(String(cString: strerror(errno)))")
    }
  }
}

struct InstallHooks {
  var copy: (URL, URL) throws -> Void
  var running: (URL) throws -> Bool
  var stop: (URL) throws -> Void
  var launchAndVerify: (URL) throws -> Void
  var register: (URL) -> Void
  var unregister: (URL) -> Void
}

struct MaccyInstallTransaction {
  let source: URL
  let destination: URL
  let identifier: String
  let executable: String
  let hooks: InstallHooks
  var notice: (String) -> Void = { print($0) }

  private func inspect(_ app: URL) throws -> InstallFS.BundleID {
    guard let file = try InstallFS.directoryID(app) else { throw InstallError("Bundle missing: \(app.path)") }
    let plist = app.appendingPathComponent("Contents/Info.plist")
    guard let info = try PropertyListSerialization.propertyList(from: Data(contentsOf: plist), format: nil) as? [String: Any],
          info["CFBundleIdentifier"] as? String == identifier, info["CFBundleExecutable"] as? String == executable,
          info["CFBundlePackageType"] as? String == "APPL" else { throw InstallError("Unexpected app at \(app.path)") }
    let bin = app.appendingPathComponent("Contents/MacOS").appendingPathComponent(executable)
    var status = stat()
    guard lstat(bin.path, &status) == 0, status.st_mode & S_IFMT == S_IFREG, access(bin.path, X_OK) == 0 else {
      throw InstallError("Bundle does not contain its expected regular executable: \(app.path)")
    }
    try InstallFS.run("/usr/bin/codesign", ["--verify", "--deep", "--strict", app.path])
    let signature = try InstallFS.run("/usr/bin/codesign", ["-dvvv", app.path])
    let lines = signature.split(separator: "\n")
    guard lines.contains(Substring("Identifier=\(identifier)")) else { throw InstallError("Unexpected signed code identifier: \(app.path)") }
    guard let hashLine = lines.first(where: { $0.hasPrefix("CDHash=") }) else {
      throw InstallError("Missing signed code hash: \(app.path)")
    }
    return .init(file: file, cdhash: String(hashLine.dropFirst("CDHash=".count)))
  }

  private func checkSigningContinuity(old: URL, new: URL) throws {
    let oldDetails = try InstallFS.run("/usr/bin/codesign", ["-dvvv", old.path])
    if oldDetails.split(separator: "\n").contains("Signature=adhoc") { return }
    let lines = try InstallFS.run("/usr/bin/codesign", ["-d", "-r-", old.path]).split(separator: "\n")
    let prefix = "designated => "
    guard let req = lines.first(where: { $0.hasPrefix(prefix) }) else { throw InstallError("Cannot read current signing requirement") }
    try InstallFS.run("/usr/bin/codesign", ["--verify", "--strict", "-R="+String(req.dropFirst(prefix.count)), new.path])
  }

  private func verify(_ url: URL, _ identity: InstallFS.BundleID) throws {
    guard try inspect(url) == identity else { throw InstallError("Bundle changed during installation: \(url.path)") }
  }

  // Verify the directory entries again after any blocking process or codesign
  // checks. renamex_np has no inode compare-and-swap against unrelated movers.
  private func requireEntries(_ first: URL, _ firstID: InstallFS.FileID?, _ second: URL, _ secondID: InstallFS.FileID?) throws {
    guard try InstallFS.directoryID(first) == firstID, try InstallFS.directoryID(second) == secondID else {
      throw InstallError("Install or staging directory entry changed before exchange")
    }
  }

  // A differently built source or unexpected file in the private directory
  // belongs to someone else. Avoid recursive deletion of any enclosing folder.
  private func removeOwned(_ app: URL, as expected: InstallFS.BundleID) throws {
    try verify(app, expected)
    let quarantine = try InstallFS.privateDir(in: app.deletingLastPathComponent())
    defer { _ = rmdir(quarantine.path) }
    let retiring = quarantine.appendingPathComponent("verified.app")
    try InstallFS.move(app, retiring)
    do { try verify(retiring, expected) } catch {
      try? InstallFS.move(retiring, app)
      throw InstallError("Cleanup identity changed; retained at \(app.path) or \(retiring.path)")
    }
    try FileManager.default.removeItem(at: retiring)
  }

  private func cleanupOwnedSource(_ sourceID: InstallFS.BundleID, reRegisterDestination: Bool) {
    do {
      try verify(source, sourceID)
      hooks.unregister(source)
      try removeOwned(source, as: sourceID)
    } catch { notice("Warning: retained build: \(error)") }
    if reRegisterDestination { hooks.register(destination) }
  }

  private func cleanupStagedCandidate(_ staged: URL, expectedFile: InstallFS.FileID?) {
    do {
      guard let current = try InstallFS.directoryID(staged) else { return }
      if let expectedFile, current != expectedFile {
        notice("Warning: retained altered staging at \(staged.path)")
        return
      }
      hooks.unregister(staged)
      try FileManager.default.removeItem(at: staged)
    } catch {
      notice("Warning: retained staging: \(error)")
    }
  }

  func install() throws {
    let parent = destination.deletingLastPathComponent()
    let canonical = source.resolvingSymlinksInPath().standardizedFileURL.path
    let target = destination.resolvingSymlinksInPath().standardizedFileURL.path
    guard canonical != target, !canonical.hasPrefix(target+"/"), !target.hasPrefix(canonical+"/") else {
      throw InstallError("Build and installation must be separate")
    }
    let sourceID = try inspect(source)
    let fd = open(parent.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
    guard fd >= 0 else { throw InstallError("Cannot open installation directory") }; defer { _ = close(fd) }
    guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { throw InstallError("Another install is active; retry later") }
    let old: InstallFS.BundleID?
    do {
      old = try InstallFS.directoryID(destination) != nil ? inspect(destination) : nil
    } catch {
      cleanupOwnedSource(sourceID, reRegisterDestination: false)
      throw error
    }
    let dir = try InstallFS.privateDir(in: parent)
    let staged = dir.appendingPathComponent("Maccy.app")
    defer { _ = rmdir(dir.path) } // empty only; no sibling cleanup
    var stagedFile: InstallFS.FileID?
    var recoveryIncomplete = false
    do {
      try hooks.copy(source, staged)
      let new = try inspect(staged)
      stagedFile = new.file
      guard new.cdhash == sourceID.cdhash else { throw InstallError("Staged contents differ from the signed build") }
      try verify(source, sourceID)
      if let old { try verify(destination, old); try checkSigningContinuity(old: destination, new: staged) }
      notice("Verified staging: \(staged.path). After exchange this path holds the previous app until launch verification.")
      let wasRunning = try hooks.running(destination)
      guard old != nil || !wasRunning else { throw InstallError("An app is running without its installed bundle") }
      var exchanged = false
      do {
        if wasRunning { try hooks.stop(destination) }
        guard try !hooks.running(destination) else { throw InstallError("Installed app is still running") }
        if let old { try verify(destination, old) }
        try verify(staged, new)
        try requireEntries(staged, new.file, destination, old?.file)
        try InstallFS.move(staged, destination, swap: old != nil)
        exchanged = true
        try verify(destination, new)
        if let old { try verify(staged, old) }
        hooks.register(destination)
        try hooks.launchAndVerify(destination)
        try verify(destination, new)
      } catch let failure {
        // Preserve the only valid rollback copy even if recovery itself fails.
        do {
          if exchanged {
            // A damaged candidate still deserves rollback. Move it aside intact
            // when its directory is ours; never displace a new third-party inode.
            guard try InstallFS.directoryID(destination) == new.file else { throw InstallError("Installed path was replaced by someone else") }
            if let old { try verify(staged, old) }
            if try hooks.running(destination) { try hooks.stop(destination) }
            guard try !hooks.running(destination) else { throw InstallError("Candidate still running") }
            if old == nil { hooks.unregister(destination) }
            if let old { try verify(staged, old) }
            try requireEntries(destination, new.file, staged, old?.file)
            try InstallFS.move(destination, staged, swap: old != nil)
          }
          if let old {
            try verify(destination, old)
            if exchanged { hooks.register(destination) }
            if wasRunning, try !hooks.running(destination) { try hooks.launchAndVerify(destination) }
          }
        } catch let recovery {
          recoveryIncomplete = true
          throw InstallError("Install failed: \(failure). Automatic recovery incomplete: \(recovery). Inspect \(destination.path) and \(dir.path); no backup cleanup was attempted.")
        }
        throw InstallError("Install failed: \(failure). \(old == nil ? "No prior installation was removed." : "Prior installation preserved.")")
      }
      // Register the final copy after any duplicate build registration was removed;
      // cleanup failure is nonfatal.
      if let old {
        do { try removeOwned(staged, as: old) } catch { notice("Warning: retained backup: \(error)") }
      }
      cleanupOwnedSource(sourceID, reRegisterDestination: true)
      notice("Installed and verified \(destination.path)")
    } catch {
      if recoveryIncomplete {
        notice("Failed install: built source is retained at \(source.path). Staging (if nonempty): \(dir.path).")
      } else {
        cleanupStagedCandidate(staged, expectedFile: stagedFile)
        let destinationIntact = old.map { (try? verify(destination, $0)) != nil } ?? false
        cleanupOwnedSource(sourceID, reRegisterDestination: destinationIntact)
      }
      throw error
    }
  }
}

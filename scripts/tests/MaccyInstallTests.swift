import Foundation

// All I/O is under a private temporary directory. Signatures, ditto and APFS
// exchanges are real; process and LaunchServices actions are injected, never global.
struct FixtureError: Error, CustomStringConvertible {
  let description: String
  init(_ message: String) { description = message }
}
func require(_ ok: @autoclosure () throws -> Bool, _ message: String) throws {
  if try !ok() { throw FixtureError(message) }
}

let bundleID = "org.maccy.tests.install-transaction"
let exe = "InstallFixture"
let fm = FileManager.default
func version(_ url: URL) throws -> String {
  try String(contentsOf: url.appendingPathComponent("Contents/Resources/revision"), encoding: .utf8)
}
func exists(_ url: URL) -> Bool { fm.fileExists(atPath: url.path) }
func copy(_ from: URL, _ to: URL) throws { try InstallFS.run("/usr/bin/ditto", [from.path, to.path]) }
func assertFailure(_ word: String, _ run: () throws -> Void) throws {
  do { try run() } catch {
    try require(String(describing: error).contains(word), "Expected \(word), got \(error)")
    return
  }
  throw FixtureError("Expected failure: \(word)")
}

final class Fixture {
  let root, oldTemplate, newTemplate, src, dst, unrelated: URL
  var beforeCopy: (() throws -> Void)?
  var copyOverride: ((URL, URL) throws -> Void)?
  var beforeLaunch: ((URL, String) throws -> Void)?
  var beforeStop: ((URL) throws -> Void)?
  var failStop = false
  var running: Bool, events: [String] = [], notes: [String] = []
  var staging: URL?
  init(base: URL, oldTemplate: URL, newTemplate: URL, occupied: Bool = true, running: Bool = true) throws {
    self.running = running
    self.oldTemplate = oldTemplate; self.newTemplate = newTemplate
    root = base.appendingPathComponent(UUID().uuidString)
    let build = root.appendingPathComponent("Build/Products/Release"), apps = root.appendingPathComponent("Applications")
    try fm.createDirectory(at: build, withIntermediateDirectories: true)
    try fm.createDirectory(at: apps, withIntermediateDirectories: true)
    src = build.appendingPathComponent("Maccy.app"); dst = apps.appendingPathComponent("Maccy.app")
    unrelated = apps.appendingPathComponent("notes")
    try "do not delete".write(to: unrelated, atomically: false, encoding: .utf8)
    try copy(newTemplate, src)
    if occupied { try copy(oldTemplate, dst) }
  }
  func run() throws {
    let hooks = InstallHooks(copy: { src, staged in
      self.events.append("copy"); self.staging = staged
      try self.beforeCopy?()
      if let mock = self.copyOverride { try mock(src, staged) } else { try copy(src, staged) }
    }, running: { _ in self.running }, stop: { u in
      self.events.append("stop")
      try self.beforeStop?(u)
      if self.failStop { throw FixtureError("stop refused") }
      self.running = false
    }, launchAndVerify: { u in
      let rev = try version(u)
      self.events.append("launch:\(rev)")
      self.running = true
      try self.beforeLaunch?(u, rev)
    }, register: { _ in self.events.append("register") }, unregister: { url in
      self.events.append(url == self.src ? "unregister-source" : "unregister-other")
    })
    try MaccyInstallTransaction(source: src, destination: dst, identifier: bundleID, executable: exe, hooks: hooks,
                                notice: { self.notes.append($0) }).install()
  }
}

@main enum InstallTests {
  static func main() throws {
    let base = fm.temporaryDirectory.appendingPathComponent("maccy-transaction-tests-\(UUID().uuidString)")
    try fm.createDirectory(at: base, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: base) }
    let code = base.appendingPathComponent("fixture.c"), binary = base.appendingPathComponent("fixture")
    try "int main(void){return 0;}".write(to: code, atomically: false, encoding: .utf8)
    try InstallFS.run("/usr/bin/xcrun", ["clang", code.path, "-o", binary.path])
    func template(_ name: String) throws -> URL {
      let root = base.appendingPathComponent("\(name).app"), contents = root.appendingPathComponent("Contents")
      let macos = contents.appendingPathComponent("MacOS"), resources = contents.appendingPathComponent("Resources")
      try fm.createDirectory(at: macos, withIntermediateDirectories: true)
      try fm.createDirectory(at: resources, withIntermediateDirectories: true)
      try fm.copyItem(at: binary, to: macos.appendingPathComponent(exe))
      let helpers = contents.appendingPathComponent("Helpers")
      let nested = helpers.appendingPathComponent("InstallNestedHelper")
      try fm.createDirectory(at: helpers, withIntermediateDirectories: false)
      try fm.copyItem(at: binary, to: nested)
      try InstallFS.run("/usr/bin/codesign", ["--force","--sign","-","--identifier",bundleID + ".nested",nested.path])
      try name.write(to: resources.appendingPathComponent("revision"), atomically: false, encoding: .utf8)
      let info = ["CFBundleIdentifier":bundleID,"CFBundlePackageType":"APPL","CFBundleExecutable":exe,
                  "CFBundleVersion":name == "old" ? "1" : "2","CFBundleName":name]
      let plist = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
      try plist.write(to: contents.appendingPathComponent("Info.plist"))
      try InstallFS.run("/usr/bin/codesign", ["--force","--sign","-",root.path])
      return root
    }
    let old = try template("old"), new = try template("new")
    var count = 0
    func test(_ name: String, occupied: Bool = true, running: Bool = true, _ body: (Fixture) throws -> Void) throws {
      let f = try Fixture(base: base, oldTemplate: old, newTemplate: new, occupied: occupied, running: running)
      do {
        try body(f); try require(try String(contentsOf: f.unrelated, encoding: .utf8) == "do not delete", "unexpected sibling cleanup")
      } catch { throw FixtureError("\(name): \(error)") }
      count += 1; print("PASS \(name)")
    }
    try test("replacement during candidate stop is not displaced by rollback") { f in
      let saved = f.root.appendingPathComponent("preserved-candidate.app")
      var replacement: InstallFS.FileID?
      f.beforeLaunch = { _,revision in if revision == "new" { throw FixtureError("launch failed") } }
      f.beforeStop = { target in
        guard try version(target) == "new" else { return }
        try InstallFS.move(target, saved)
        try copy(old, target)
        replacement = try InstallFS.directoryID(target)
      }
      try assertFailure("Automatic recovery incomplete", f.run)
      try require(try replacement != nil && InstallFS.directoryID(f.dst) == replacement && version(f.staging!) == "old" && exists(f.src), "foreign app displaced or original backup lost")
    }
    try test("copy failure leaves previous signed app and its running state untouched and cleans verified build") { f in
      let id = try InstallFS.directoryID(f.dst)
      f.copyOverride = { _,_ in throw FixtureError("injected copy failure") }
      try assertFailure("injected copy failure", f.run)
      try require(try InstallFS.directoryID(f.dst) == id && version(f.dst) == "old" && f.running && !exists(f.src) && !exists(f.staging!), "old lost or duplicate build left")
      try require(f.events == ["copy","unregister-source","register"], "stopped old prematurely or skipped cleanup")
    }
    try test("tampered staging is rejected before process stop and leaves no duplicate app") { f in
      f.copyOverride = { src, stage in try copy(src, stage); try "bad".write(to: stage.appendingPathComponent("Contents/Resources/revision"), atomically: false, encoding: .utf8) }
      try assertFailure("codesign", f.run)
      try require(try version(f.dst) == "old" && f.running && !exists(f.src) && !exists(f.staging!) && !exists(f.staging!.deletingLastPathComponent()), "invalid stage published or duplicates left")
      try require(f.events == ["copy","unregister-other","unregister-source","register"], "unexpected lifecycle")
    }
    try test("staged bundle with damaged nested signed helper is rejected before process stop and cleaned") { f in
      f.copyOverride = { src, stage in
        try copy(src, stage)
        try Data("bad".utf8).write(to: stage.appendingPathComponent("Contents/Helpers/InstallNestedHelper"))
      }
      try assertFailure("codesign", f.run)
      try require(try version(f.dst) == "old" && f.running && !exists(f.src) && !exists(f.staging!) && !exists(f.staging!.deletingLastPathComponent()), "damaged helper published or duplicates left")
      try require(f.events == ["copy","unregister-other","unregister-source","register"], "unexpected lifecycle")
    }
    try test("successful upgrade verifies both signatures and launch before own cleanup") { f in
      f.copyOverride = { src, stage in try copy(src, stage); try "keep".write(to: stage.deletingLastPathComponent().appendingPathComponent("late-note"), atomically: false, encoding: .utf8) }
      f.beforeLaunch = { target,_ in
        try require(exists(f.src), "built source removed before launch")
        try require(try version(f.staging!) == "old" && version(target) == "new", "backup not available")
        try InstallFS.run("/usr/bin/codesign", ["--verify","--deep","--strict",target.path])
      }
      try f.run()
      try require(!exists(f.src) && !exists(f.staging!) && f.running, "owned success cleanup / process wrong")
      try require(exists(f.staging!.deletingLastPathComponent().appendingPathComponent("late-note")), "unexpected staged sibling deletion")
      try require(f.events == ["copy","stop","register","launch:new","unregister-source","register"], "wrong application lifecycle")
    }
    for previouslyRunning in [true,false] {
      try test("late launch verification failure restores exact original, running state \(previouslyRunning), and cleans duplicate bundles", running: previouslyRunning) { f in
        let id = try InstallFS.directoryID(f.dst)
        f.beforeLaunch = { _,rev in if rev == "new" { throw FixtureError("launch health check failed") } }
        try assertFailure("Prior installation preserved", f.run)
        try require(try InstallFS.directoryID(f.dst) == id && version(f.dst) == "old" && !exists(f.src), "old identity lost or build left")
        try require(f.running == previouslyRunning && f.events.contains("launch:old") == previouslyRunning, "running state not restored")
        try require(!exists(f.staging!) && !exists(f.staging!.deletingLastPathComponent()) && f.events.contains("unregister-source"), "failed staging or build left behind")
      }
    }
    try test("first installation success", occupied: false, running: false) { f in
      try f.run(); try require(try version(f.dst) == "new" && !exists(f.src) && f.running && !f.events.contains("stop"), "initial install failed")
    }
    try test("first installation launch failure leaves no installed or duplicate app", occupied: false, running: false) { f in
      f.beforeLaunch = { _,_ in throw FixtureError("bad boot") }; try assertFailure("No prior installation",f.run)
      try require(!exists(f.dst) && !exists(f.src) && !f.running && !exists(f.staging!) && !exists(f.staging!.deletingLastPathComponent()), "bad first install or duplicate left in place")
    }
    try test("app at installed path replaced by user during staging is not displaced") { f in
      f.copyOverride = { src, stage in
        try copy(src,stage)
        try InstallFS.move(f.dst, f.root.appendingPathComponent("saved-original.app"))
        try copy(new, f.dst)
      }
      try assertFailure("Bundle changed", f.run)
      try require(try version(f.dst) == "new" && !exists(f.src) && !exists(f.staging!) && !f.events.contains("stop"), "changed path clobbered or duplicate left")
    }
    try test("foreign installation at failure time is never overwritten by rollback") { f in
      f.beforeLaunch = { dest,_ in
        try InstallFS.move(dest, f.root.appendingPathComponent("candidate.app"))
        try copy(new,dest)
        throw FixtureError("launch failed after outside replacement")
      }
      try assertFailure("Automatic recovery incomplete",f.run)
      try require(try version(f.dst) == "new" && version(f.staging!) == "old" && exists(f.src), "displaced foreign app or destroyed only backup")
    }
    try test("candidate contents damaged on start restore original and clean failed candidate") { f in
      f.beforeLaunch = { dest,rev in
        if rev == "new" { try "damaged".write(to: dest.appendingPathComponent("Contents/Resources/revision"), atomically: false, encoding: .utf8) }
      }
      try assertFailure("Prior installation preserved", f.run)
      try require(try version(f.dst) == "old" && !exists(f.staging!) && !exists(f.src) && f.running, "old app lost or failed candidate left")
    }
    try test("rollback relaunch failure still keeps valid old installation and both candidates") { f in
      f.beforeLaunch = { _,_ in throw FixtureError("launch blocked") }
      try assertFailure("Automatic recovery incomplete",f.run)
      try require(try version(f.dst) == "old" && exists(f.src) && version(f.staging!) == "new", "broken rollback removed files")
    }
    try test("stop failure does not replace the original and cleans owned candidate") { f in
      f.failStop = true; try assertFailure("stop refused",f.run)
      try require(try version(f.dst) == "old" && !exists(f.src) && !exists(f.staging!) && f.running, "stop failure replaced original or left duplicates")
    }
    try test("replacement build generated before clean rollback is not deleted") { f in
      f.beforeLaunch = { _,rev in
        if rev == "new" {
          try InstallFS.move(f.src, f.root.appendingPathComponent("published.app"))
          try copy(old, f.src)
          throw FixtureError("launch failed")
        }
      }
      try assertFailure("Prior installation preserved", f.run)
      try require(try version(f.dst) == "old" && version(f.src) == "old" && !exists(f.staging!) && !f.events.contains("unregister-source"), "unrelated build cleaned during rollback")
    }
    try test("replacement build generated during launch not deleted") { f in
      f.beforeLaunch = { _,_ in try InstallFS.move(f.src,f.root.appendingPathComponent("published.app")); try copy(old,f.src) }
      try f.run(); try require(try version(f.dst) == "new" && version(f.src) == "old" && !f.events.contains("unregister-source"), "unrelated build cleaned")
    }
    try test("altered rollback bundle retained during success cleanup") { f in
      f.beforeLaunch = { _,_ in try "keep".write(to: f.staging!.appendingPathComponent("Contents/Resources/late-note"), atomically: false, encoding: .utf8) }
      try f.run(); try require(exists(f.staging!.appendingPathComponent("Contents/Resources/late-note")), "unrelated nested file removed")
    }
    try test("symlink destination never followed", occupied: false, running:false) { f in
      try fm.createSymbolicLink(at: f.dst, withDestinationURL: old)
      try assertFailure("Not a plain directory",f.run)
      try require(try version(old) == "old" && !exists(f.src) && f.events == ["unregister-source"], "symlink changed or build left")
    }
    try test("parallel install refused before the second can stage") { f in
      f.beforeCopy = {
        f.beforeCopy = nil
        try assertFailure("Another install is active",f.run)
      }
      try f.run(); try require(f.events.filter { $0=="copy" }.count == 1 && f.running, "concurrent mutation")
    }
    print("\(count) isolated installation checks passed")
  }
}

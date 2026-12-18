import AppKit
import ApplicationServices

/// A paste target captured *before* the nonactivating picker becomes key.
/// Always records the frontmost application; optionally captures the focused AX window
/// when Accessibility permission is granted so switching windows within the same app
/// also aborts automatic paste without breaking Electron/Chromium/WeChat targets.
@MainActor
struct PasteDestination {
  let application: NSRunningApplication
  let window: AXUIElement?

  static func capture() -> Self? {
    guard let app = NSWorkspace.shared.frontmostApplication,
          app != .current,
          !app.isTerminated else {
      return nil
    }
    return Self(application: app, window: focusedWindow(of: app))
  }

  var isFrontmost: Bool {
    !application.isTerminated && NSWorkspace.shared.frontmostApplication == application
  }

  var isCurrent: Bool {
    guard isFrontmost else { return false }
    return matchesRecordedWindow
  }

  // No captured AX window means an app-only target. Once captured, a timeout or
  // permission loss must not silently downgrade the window fence.
  static func matchesWindow(_ recorded: AXUIElement?, current: () -> AXUIElement?) -> Bool {
    guard let recorded else { return true }
    guard let current = current() else { return false }
    return CFEqual(recorded, current)
  }

  private var matchesRecordedWindow: Bool {
    Self.matchesWindow(window) { Self.focusedWindow(of: application) }
  }

  var mayRestoreFocus: Bool {
    guard !application.isTerminated, let front = NSWorkspace.shared.frontmostApplication,
          front == application || front == .current else { return false }
    return matchesRecordedWindow
  }

  func restoreFocusIfNeeded() {
    guard !application.isTerminated, let front = NSWorkspace.shared.frontmostApplication else { return }
    if front == .current {
      application.activate()
    } else if front == application && NSApp.isActive {
      NSApp.hide(nil)
    }
  }

  private static func focusedWindow(of app: NSRunningApplication) -> AXUIElement? {
    guard AXIsProcessTrusted() else { return nil }
    let root = AXUIElementCreateApplication(app.processIdentifier)
    AXUIElementSetMessagingTimeout(root, 0.08)
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(root, kAXFocusedWindowAttribute as CFString, &value) == .success,
          let value,
          CFGetTypeID(value) == AXUIElementGetTypeID() else {
      return nil
    }
    return (value as! AXUIElement) // swiftlint:disable:this force_cast
  }
}

/// Cancellable automatic paste runner that owns both clipboard writes and delayed ⌘V dispatch.
/// Aborts immediately if cancelled, if another writer changes the pasteboard, or if the user
/// switches away from the captured target application/window.
@MainActor
enum AutomaticPaste {
  static func run<Item>(
    items: [Item],
    initialGeneration: Int,
    currentGeneration: @MainActor () -> Int,
    isTargetCurrent: @MainActor () -> Bool,
    isTargetFrontmost: @MainActor () -> Bool = { true },
    mayActivateTarget: @MainActor () -> Bool = { true },
    activateTarget: @MainActor () -> Void = {},
    copy: @MainActor (Item) -> Int,
    send: @MainActor () -> Void,
    ingestionDelay: @MainActor (Item) -> Int,
    sleep: @MainActor (Int) async throws -> Void = { try await Task.sleep(for: .milliseconds($0)) }
  ) async {
    var expected = initialGeneration
    func mayContinue() -> Bool {
      !Task.isCancelled && currentGeneration() == expected && isTargetCurrent()
    }

    do {
      guard !items.isEmpty, !Task.isCancelled, currentGeneration() == expected, mayActivateTarget() else { return }
      activateTarget()
      // Wait briefly for panel dismissal & target activation to settle (up to 240ms in 30ms steps).
      for _ in 0..<8 {
        if Task.isCancelled || currentGeneration() != expected { return }
        if isTargetFrontmost() { break }
        try await sleep(30)
      }
      try await sleep(40)

      for (index, item) in items.enumerated() {
        guard mayContinue() else { return }
        expected = copy(item)
        try await sleep(120)
        guard mayContinue() else { return }
        send()
        if index + 1 < items.count {
          // Preserve the 320ms/450ms write-to-write intervals for Electron/WeChat ingestion.
          try await sleep(max(0, ingestionDelay(item) - 120))
        }
      }
    } catch {
      return
    }
  }
}

/// Observes application switches and target window changes during an automatic paste.
/// Once the user switches away to another app or window, the fence stays invalidated
/// even if focus later returns.
@MainActor
final class PasteFocusFence: NSObject {
  private let destination: PasteDestination
  private var observer: AXObserver?
  private(set) var invalidated = false

  init(_ destination: PasteDestination) {
    self.destination = destination
    super.init()
    NSWorkspace.shared.notificationCenter.addObserver(
      self,
      selector: #selector(applicationActivated(_:)),
      name: NSWorkspace.didActivateApplicationNotification,
      object: nil
    )

    guard AXIsProcessTrusted(), destination.window != nil else { return }
    var created: AXObserver?
    let pid = destination.application.processIdentifier
    let result = AXObserverCreate(pid, { _, _, _, context in
      guard let context else { return }
      MainActor.assumeIsolated {
        let fence = Unmanaged<PasteFocusFence>.fromOpaque(context).takeUnretainedValue()
        if !fence.destination.isCurrent {
          fence.invalidated = true
        }
      }
    }, &created)
    guard result == .success, let created else { return }
    observer = created
    let root = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(root, 0.08)
    let context = Unmanaged.passUnretained(self).toOpaque()
    AXObserverAddNotification(created, root, kAXFocusedWindowChangedNotification as CFString, context)
    CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(created), .commonModes)
  }

  @objc private func applicationActivated(_ notification: Notification) {
    guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else {
      return
    }
    if app != destination.application && app != .current {
      invalidated = true
    }
  }

  func stop() {
    NSWorkspace.shared.notificationCenter.removeObserver(self)
    if let observer {
      CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
    }
    observer = nil
  }
}

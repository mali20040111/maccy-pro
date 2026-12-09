import AppKit
import ApplicationServices

struct Accessibility {
  static var isAllowed: Bool {
    AXIsProcessTrusted()
  }

  private static let settingsURL = URL(
    string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
  )

  static func check() {
    guard !isAllowed else {
      return
    }
    let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
    _ = AXIsProcessTrustedWithOptions(options)
  }

  static func openSettings() {
    check()
    if let url = settingsURL {
      NSWorkspace.shared.open(url)
    }
  }
}

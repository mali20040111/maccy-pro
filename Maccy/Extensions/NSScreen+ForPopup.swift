import AppKit.NSScreen
import Defaults

extension NSScreen {
  static var forPopup: NSScreen? {
    let desiredScreen = Defaults[.popupScreen]
    let availableScreens = NSScreen.screens
    guard desiredScreen > 0, desiredScreen <= availableScreens.count else { return NSScreen.main }
    return availableScreens[desiredScreen - 1]
  }
}

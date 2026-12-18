import AppKit.NSRunningApplication
import Defaults
import KeyboardShortcuts
import Observation

enum PopupState {
  // Default; shortcut will toggle the popup
  case toggle
  // In this mode, every additional press of the main key
  // will cycle to the next item in the paste history list.
  // Releasing the modifier keys will accept selection and close the popup
  case cycle
  // Transition state when the shortcut is first pressed and
  // we don't know whether we are in "toggle" or "cycle" mode.
  case opening
}

@Observable
class Popup {
  static let verticalSeparatorPadding = 6.0
  static let horizontalSeparatorPadding = 6.0
  static let verticalPadding: CGFloat = 5
  static let horizontalPadding: CGFloat = 5

  // Radius used for items inset by the padding. Ensures they visually have the same curvature
  // as the menu.
  static let cornerRadius: CGFloat = if #available(macOS 26.0, *) {
    7
  } else {
    4
  }

  static let itemHeight: CGFloat = if #available(macOS 26.0, *) {
    24
  } else {
    22
  }

  private var eventsMonitor: Any?

  private var state: PopupState = .toggle

  init() {
    #if DEBUG
    guard !History.isRunningUnitTests else { return }
    #endif
    KeyboardShortcuts.onKeyDown(for: .popup, action: handleFirstKeyDown)
    initEventsMonitor()
  }

  isolated deinit {
    deinitEventsMonitor()
  }

  func initEventsMonitor() {
    guard eventsMonitor == nil else { return }

    self.eventsMonitor = NSEvent.addLocalMonitorForEvents(
      matching: [.flagsChanged, .keyDown],
      handler: handleEvent
    )
  }

  func deinitEventsMonitor() {
    guard let eventsMonitor else { return }
    NSEvent.removeMonitor(eventsMonitor)
    self.eventsMonitor = nil
  }

  func open(at popupPosition: PopupPosition = Defaults[.popupPosition]) {
    AppState.shared.appDelegate?.panel.open(at: popupPosition)
  }

  func reset() {
    state = .toggle
    KeyboardShortcuts.enable(.popup)
  }

  func close() {
    AppState.shared.appDelegate?.panel.close()  // close() calls reset
  }

  func isClosed() -> Bool {
    AppState.shared.appDelegate?.panel.isPresented != true
  }

  /// Schedule only for the picker session that received the event, never for its successor.
  @MainActor
  func afterPickerEvent(_ action: @escaping @MainActor () -> Void) {
    guard let panel = AppState.shared.appDelegate?.panel, let session = panel.presentationID else { return }
    Task { @MainActor [weak panel] in
      guard panel?.presentationID == session else { return }
      action()
    }
  }

  private func handleFirstKeyDown() {
    guard !AppState.shared.isEditingItem else { return }

    if isClosed() {
      open()
      state = .opening
      KeyboardShortcuts.disable(.popup)  // Handle events via eventsMonitor. Re-enable on popup close
      return
    }

    // Panel was not opened via shortcut. Assume toggle mode and close it.
    close()
  }

  private func handleEvent(_ event: NSEvent) -> NSEvent? {
    guard !AppState.shared.isEditingItem else { return event }

    switch event.type {
    case .keyDown:
      return handleKeyDown(event)
    case .flagsChanged:
      return handleFlagsChanged(event)
    default:
      return event
    }
  }

  private func handleKeyDown(_ event: NSEvent) -> NSEvent? {
    // Intercept Return, Esc (when confirming clear), and Clear History shortcuts reliably
    // at AppKit level before the search TextField's field editor can swallow them.
    if !isClosed(),
       let panel = AppState.shared.appDelegate?.panel,
       event.window == panel,
       panel.attachedSheet == nil,
       NSApp.alertWindow == nil {
      if AppState.shared.pendingClearConfirmation != nil {
        if event.keyCode == 36 || event.keyCode == 76 {
          Task { @MainActor in
            AppState.shared.confirmPendingClearHistory()
          }
          return nil
        }
        if event.keyCode == 53 { // Escape
          Task { @MainActor in
            AppState.shared.cancelPendingClearHistory()
          }
          return nil
        }
      }

      if event.keyCode == 36 || event.keyCode == 76 {
        let isComposingIME = (AppState.shared.activeFirstResponder as? NSTextInputClient)?.hasMarkedText() ?? false
        if !isComposingIME {
          let modifierFlags = event.modifierFlags
            .intersection(.deviceIndependentFlagsMask)
            .subtracting([.capsLock, .numericPad, .function])
          afterPickerEvent {
            AppState.shared.select(flags: modifierFlags)
          }
          return nil
        }
      }

      switch KeyChord(event) {
      case .clearHistory:
        Task { @MainActor in
          AppState.shared.requestClearHistory(includePinned: false)
        }
        return nil
      case .clearHistoryAll:
        Task { @MainActor in
          AppState.shared.requestClearHistory(includePinned: true)
        }
        return nil
      default:
        break
      }
    }

    if isHotKeyCode(Int(event.keyCode)) {
      if let item = History.shared.pressedShortcutItem {
        AppState.shared.navigator.select(item: item)
        let modifierFlags = NSEvent.ModifierFlags.currentModifierFlags
        afterPickerEvent {
          AppState.shared.history.select(item, flags: modifierFlags)
        }
        return nil
      }

      if state == .opening {
        state = .cycle
        // Next 'if' will highlight next item and then return nil
      }

      if state == .cycle {
        AppState.shared.navigator.highlightNext(allowCycle: true)
        return nil
      }

      if state == .toggle && isHotKeyModifiers(event.modifierFlags) {
        close()
        return nil
      }
    }

    return event
  }

  private func handleFlagsChanged(_ event: NSEvent) -> NSEvent? {
    // If we are in cycle mode, releasing modifiers triggers a selection
    if state == .cycle && allModifiersReleased(event) {
      let modifierFlags = NSEvent.ModifierFlags.currentModifierFlags
      afterPickerEvent {
        AppState.shared.select(flags: modifierFlags)
      }
      return nil
    }

    // Otherwise if in opening mode, enter toggle mode
    if state == .opening && allModifiersReleased(event) {
      state = .toggle
      return event
    }

    return event
  }

  private func isHotKeyCode(_ keyCode: Int) -> Bool {
    guard let shortcut = KeyboardShortcuts.Name.popup.shortcut else {
      return false
    }

    return shortcut.key?.rawValue == keyCode
  }

  private func isHotKeyModifiers(_ modifiers: NSEvent.ModifierFlags) -> Bool {
    guard let shortcut = KeyboardShortcuts.Name.popup.shortcut else {
      return false
    }

    return modifiers.intersection(.deviceIndependentFlagsMask) ==
      shortcut.modifiers.intersection(.deviceIndependentFlagsMask)
  }

  private func allModifiersReleased(_ event: NSEvent) -> Bool {
    return event.modifierFlags.isDisjoint(with: .deviceIndependentFlagsMask)
  }
}

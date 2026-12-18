import Foundation
import AppKit
import Defaults

@Observable
class PasteStack: Identifiable, Hashable {
  private static var listener: Any?

  static func initializeIfNeeded() {
    guard listener == nil else { return }
    #if DEBUG
    // Synthetic suite drives handlePasteStack() without observing user keystrokes.
    guard !History.isRunningUnitTests else { return }
    #endif
    Accessibility.check()

    var pasteDown: Bool = false
    listener = NSEvent.addGlobalMonitorForEvents(matching: [.keyUp, .keyDown]) { event in
      switch event.type {
      case .keyDown:
        if event.keyCode == KeyChord.pasteKey.QWERTYKeyCode
           && event.modifierFlags.intersection(.deviceIndependentFlagsMask) == [.command] {
          pasteDown = true
        }
      case .keyUp:
        if pasteDown && event.keyCode == KeyChord.pasteKey.QWERTYKeyCode {
          pasteDown = false
          AppState.shared.history.handlePasteStack()
        }
      default:
        break
      }
    }
  }

  var id: UUID = UUID()
  var items: [HistoryItemDecorator] = []
  var stagedGeneration: Int?
  var isStagingNext = false
  let removeFormatting: Bool

  init(items: [HistoryItemDecorator], modifierFlags: NSEvent.ModifierFlags) {
    self.items = items
    removeFormatting = modifierFlags.isEmpty ? Defaults[.removeFormattingByDefault] : HistoryItemAction(modifierFlags) == .pasteWithoutFormatting
  }

  static func == (lhs: PasteStack, rhs: PasteStack) -> Bool {
    return lhs.id == rhs.id
      && lhs.items == rhs.items
      && lhs.removeFormatting == rhs.removeFormatting
  }

  func hash(into hasher: inout Hasher) {
    hasher.combine(id)
    hasher.combine(items)
    hasher.combine(removeFormatting)
  }

}

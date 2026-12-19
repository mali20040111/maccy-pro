import AppKit
import Defaults
import Foundation
import Settings
import SwiftUI

@Observable
class AppState: Sendable {
  static let shared = AppState(history: History.shared, footer: Footer())

  let multiSelectionEnabled = true

  var appDelegate: AppDelegate?
  var popup: Popup
  var history: History
  var footer: Footer
  var navigator: NavigationManager

  enum ClearConfirmationMode: Equatable {
    case unpinned
    case all
  }

  struct EditingSession: Identifiable, Equatable {
    let id = UUID()
  }

  var isPreviewVisible = Defaults[.openPreviewAutomatically]
  var editingItem: HistoryItemDecorator?
  var editingSession: EditingSession?
  var isEditingItem: Bool { editingItem != nil }
  var isContextMenuOpen: Bool = false
  var pendingClearConfirmation: ClearConfirmationMode?
  var failedClearHistory: ClearConfirmationMode?
  var suppressPopupAutoClose: Bool {
    navigator.isDragAndDropInProgress || isEditingItem || isContextMenuOpen
  }

  @MainActor
  func beginEditing(_ item: HistoryItemDecorator) {
    editingItem = item
    editingSession = EditingSession()
  }

  @MainActor
  func replaceEditingItem(with item: HistoryItemDecorator) {
    guard editingItem != nil else { return }
    editingItem = item
  }

  @MainActor
  func finishEditing() {
    editingItem = nil
    editingSession = nil
  }

  @MainActor
  var activeFirstResponder: NSResponder? {
    appDelegate?.panel.firstResponder ?? NSApp.keyWindow?.firstResponder
  }

  var menuIconText: String {
    var title = history.firstUnpinnedItem?.text.shortened(to: 100)
      .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    title.unicodeScalars.removeAll(where: CharacterSet.newlines.contains)
    return title.shortened(to: 20)
  }

  private let about = About()
  private var settingsWindowController: SettingsWindowController?

  init(history: History, footer: Footer) {
    self.history = history
    self.footer = footer
    popup = Popup()
    navigator = NavigationManager(history: history, footer: footer)
  }

  @MainActor
  func select(flags modifierFlags: NSEvent.ModifierFlags) {
    if !navigator.selection.isEmpty {
      if navigator.isMultiSelectInProgress {
        let selectedItems = navigator.selection.items
        navigator.isManualMultiSelect = false
        if modifierFlags.contains(.command) {
          let stackFlags = modifierFlags.subtracting(.command)
          history.startPasteStack(items: selectedItems, flags: stackFlags)
        } else {
          history.pasteAllSequentially(items: selectedItems)
        }
      } else {
        history.select(navigator.selection.first, flags: modifierFlags)
      }
    } else if let item = footer.selectedItem {
      if item.title == "clear" {
        requestClearHistory(includePinned: false)
      } else if item.title == "clear_all" {
        requestClearHistory(includePinned: true)
      } else {
        item.action()
      }
    } else if !history.searchQuery.isEmpty {
      Clipboard.shared.copyInMaccy(history.searchQuery)
      history.searchQuery = ""
    }
  }

  @MainActor
  func togglePin() {
    withTransaction(Transaction()) {
      navigator.selection.forEach { _, item in
        history.togglePin(item)
      }
    }
  }

  @MainActor
  func removePasteStack() {
    history.interruptPasteStack()
    navigator.highlightFirst()
  }

  @MainActor
  func deleteSelection() {
    guard navigator.leadHistoryItem != nil else { return }
    do {
      try withTransaction(Transaction()) {
        try history.deleteBatch(navigator.selection.items)
      }
    } catch {
      history.logger.error("Could not delete selected clipboard history")
    }
  }

  @MainActor
  func requestClearHistory(includePinned: Bool) {
    failedClearHistory = nil
    if Defaults[.suppressClearAlert] {
      performClearHistory(includePinned: includePinned)
      return
    }
    pendingClearConfirmation = includePinned ? .all : .unpinned
  }

  @MainActor
  func confirmPendingClearHistory() {
    guard let mode = pendingClearConfirmation else { return }
    pendingClearConfirmation = nil
    performClearHistory(includePinned: mode == .all)
  }

  @MainActor
  func cancelPendingClearHistory() {
    pendingClearConfirmation = nil
  }

  @MainActor
  func performClearHistory(includePinned: Bool) {
    failedClearHistory = nil
    do {
      try history.clear(includePinned: includePinned)
    } catch {
      failedClearHistory = includePinned ? .all : .unpinned
    }
  }

  func openAbout() {
    about.openAbout(nil)
  }

  @MainActor
  func openPreferences() { // swiftlint:disable:this function_body_length
    if settingsWindowController == nil {
      let generalTitle = NSLocalizedString("Title", tableName: "GeneralSettings", comment: "")
      let storageTitle = NSLocalizedString("Title", tableName: "StorageSettings", comment: "")
      let appearanceTitle = NSLocalizedString("Title", tableName: "AppearanceSettings", comment: "")
      let ignoreTitle = NSLocalizedString("Title", tableName: "IgnoreSettings", comment: "")
      let advancedTitle = NSLocalizedString("Title", tableName: "AdvancedSettings", comment: "")
      let toolbarTitles = [generalTitle, storageTitle, appearanceTitle, ignoreTitle, advancedTitle]
      let titleAttributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: NSFont.systemFontSize)]
      let titleWidth = toolbarTitles.reduce(CGFloat.zero) {
        $0 + ($1 as NSString).size(withAttributes: titleAttributes).width
      }
      let toolbarItemSpacing: CGFloat = 24
      let toolbarEdgeSpacing: CGFloat = 40
      let toolbarWidth = titleWidth + CGFloat(toolbarTitles.count) * toolbarItemSpacing + toolbarEdgeSpacing
      let minimumWidth = max(500, ceil(toolbarWidth))
      settingsWindowController = SettingsWindowController(
        panes: [
          Settings.Pane(
            identifier: Settings.PaneIdentifier.general,
            title: generalTitle,
            toolbarIcon: NSImage.gearshape!
          ) {
            GeneralSettingsPane()
              .frame(minWidth: minimumWidth)
          },
          Settings.Pane(
            identifier: Settings.PaneIdentifier.storage,
            title: storageTitle,
            toolbarIcon: NSImage.externaldrive!
          ) {
            StorageSettingsPane()
              .frame(minWidth: minimumWidth)
          },
          Settings.Pane(
            identifier: Settings.PaneIdentifier.appearance,
            title: appearanceTitle,
            toolbarIcon: NSImage.paintpalette!
          ) {
            AppearanceSettingsPane()
              .frame(minWidth: minimumWidth)
          },
          Settings.Pane(
            identifier: Settings.PaneIdentifier.ignore,
            title: ignoreTitle,
            toolbarIcon: NSImage.nosign!
          ) {
            IgnoreSettingsPane()
              .frame(minWidth: minimumWidth)
          },
          Settings.Pane(
            identifier: Settings.PaneIdentifier.advanced,
            title: advancedTitle,
            toolbarIcon: NSImage.gearshape2!
          ) {
            AdvancedSettingsPane()
              .frame(minWidth: minimumWidth)
          }
        ]
      )
    }
    settingsWindowController?.show()
    settingsWindowController?.window?.orderFrontRegardless()
  }

  func quit() {
    NSApp.terminate(self)
  }
}

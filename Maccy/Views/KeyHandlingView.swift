import Sauce
import Defaults
import SwiftUI

struct KeyHandlingView<Content: View>: View {
  @Binding var searchQuery: String
  @FocusState.Binding var searchFocused: Bool
  @ViewBuilder let content: () -> Content

  @Environment(AppState.self) private var appState

  private func triggerFooterAction(_ title: String) -> KeyPress.Result {
    guard let item = appState.footer.items.first(where: { $0.title == title }),
          item.confirmation != nil,
          let suppressConfirmation = item.suppressConfirmation else {
      return .ignored
    }
    if suppressConfirmation.wrappedValue {
      item.action()
    } else {
      item.showConfirmation = true
    }
    return .handled
  }

  private func navigate(_ action: () -> Void, requiresMultiSelect: Bool = false) -> KeyPress.Result {
    guard NSApp.characterPickerWindow == nil else { return .ignored }
    if requiresMultiSelect && !appState.multiSelectionEnabled { return .ignored }
    action()
    return .handled
  }

  var body: some View {
    content()
      .onKeyPress { _ in
        guard !appState.isEditingItem else { return .ignored }

        if searchFocused,
           let inputClient = appState.activeFirstResponder as? NSTextInputClient,
           inputClient.hasMarkedText() {
          return .ignored
        }

        switch KeyChord(NSApp.currentEvent) {
        case .clearHistory:
          return triggerFooterAction("clear")
        case .clearHistoryAll:
          return triggerFooterAction("clear_all")
        case .clearSearch:
          searchQuery = ""
          return .handled
        case .copyCurrentItem:
          if searchFocused,
             let editor = appState.activeFirstResponder as? NSTextView,
             editor.selectedRange().length > 0 {
            return .ignored
          }
          if appState.navigator.selection.count > 1 {
            appState.history.copySelectedItems(appState.navigator.selection.items)
          } else {
            appState.history.copyOnly(appState.navigator.leadHistoryItem)
          }
          return .handled
        case .cycleFilter:
          appState.history.cycleFilter()
          return .handled
        case .deleteCurrentItem:
          if appState.navigator.pasteStackSelected {
            appState.removePasteStack()
          } else {
            appState.deleteSelection()
          }
          return .handled
        case .deleteOneCharFromSearch:
          searchFocused = true
          _ = searchQuery.popLast()
          return .handled
        case .deleteLastWordFromSearch:
          searchFocused = true
          let newQuery = searchQuery.split(separator: " ").dropLast().joined(separator: " ")
          searchQuery = newQuery.isEmpty ? "" : "\(newQuery) "
          return .handled
        case .moveToNext:
          return navigate { appState.navigator.highlightNext() }
        case .moveToLast:
          return navigate { appState.navigator.highlightLast() }
        case .moveToPrevious:
          return navigate { appState.navigator.highlightPrevious() }
        case .moveToFirst:
          return navigate { appState.navigator.highlightFirst() }
        case .extendToNext:
          return navigate({ appState.navigator.extendHighlightToNext() }, requiresMultiSelect: true)
        case .extendToLast:
          return navigate({ appState.navigator.extendHighlightToLast() }, requiresMultiSelect: true)
        case .extendToPrevious:
          return navigate({ appState.navigator.extendHighlightToPrevious() }, requiresMultiSelect: true)
        case .extendToFirst:
          return navigate({ appState.navigator.extendHighlightToFirst() }, requiresMultiSelect: true)
        case .openPreferences:
          appState.openPreferences()
          return .handled
        case .pinOrUnpin:
          appState.togglePin()
          return .handled
        case .selectCurrentItem:
          appState.select(flags: .currentModifierFlags)
          return .handled
        case .close:
          if appState.navigator.isMultiSelectInProgress {
            appState.navigator.isManualMultiSelect = false
            appState.navigator.select(item: appState.navigator.leadHistoryItem)
          } else if !searchQuery.isEmpty {
            searchQuery = ""
          } else if appState.history.activeFilter != .all {
            appState.history.activeFilter = .all
          } else {
            appState.popup.close()
          }
          return .handled
        case .togglePreview:
          appState.isPreviewVisible.toggle()
          return .handled
        default:
          break
        }

        if let item = appState.history.pressedShortcutItem {
          appState.navigator.select(item: item)
          Task {
            try? await Task.sleep(for: .milliseconds(50))
            appState.history.select(item, flags: .currentModifierFlags)
          }
          return .handled
        }

        return .ignored
      }
  }
}

import Defaults
import SwiftUI

struct HistoryItemView: View {
  @Bindable var item: HistoryItemDecorator
  var previous: HistoryItemDecorator?
  var next: HistoryItemDecorator?
  var index: Int

  private var selectionAppearance: SelectionAppearance {
    let previousSelected = previous?.isSelected ?? false
    let nextSelected = next?.isSelected ?? false
    switch (previousSelected, nextSelected) {
    case (true, false):
      return .topConnection
    case (false, true):
      return .bottomConnection
    case (true, true):
      return .topBottomConnection
    default:
      return .none
    }
  }

  @Default(.showHexColorSwatch) private var showHexColorSwatch
  @Environment(AppState.self) private var appState
  @State private var lastClickTime: TimeInterval?

  private var colorSwatchImage: NSImage? {
    showHexColorSwatch ? item.colorSwatchImage : nil
  }

  private func performActivate() {
    let flags = NSEvent.ModifierFlags.currentModifierFlags
    appState.popup.afterPickerEvent {
      appState.history.select(item, flags: flags)
    }
  }

  private func handleTap() {
    let modifiers = NSEvent.modifierFlags
      .intersection(.deviceIndependentFlagsMask)
      .subtracting([.capsLock, .numericPad, .function])

    if modifiers.contains(.command) && !modifiers.contains(.shift) && appState.multiSelectionEnabled {
      lastClickTime = nil
      appState.navigator.addToSelection(item: item, shouldScroll: false)
      return
    }

    if modifiers == .shift,
       appState.multiSelectionEnabled,
       let lead = appState.navigator.leadHistoryItem {
      lastClickTime = nil
      appState.navigator.extendSelection(from: lead, to: item, isRange: true, shouldScroll: false)
      return
    }

    let now = ProcessInfo.processInfo.systemUptime
    let eventClickCount: Int
    if let event = NSApp.currentEvent,
       event.type == .leftMouseUp || event.type == .leftMouseDown {
      eventClickCount = event.clickCount
    } else {
      eventClickCount = 1
    }

    let wasAlreadyLead = appState.navigator.leadHistoryItem?.id == item.id
    let withinDoubleClickWindow = wasAlreadyLead && (lastClickTime.map {
      now - $0 <= NSEvent.doubleClickInterval
    } ?? false)
    let isDoubleClick = (wasAlreadyLead && eventClickCount >= 2) || withinDoubleClickWindow

    appState.navigator.isManualMultiSelect = false
    appState.navigator.selectWithoutScrolling(item: item)

    if isDoubleClick {
      lastClickTime = nil
      performActivate()
    } else {
      lastClickTime = now
    }
  }

  var body: some View {
    ListItemView(
      id: item.id,
      selectionId: item.id,
      appIcon: item.applicationImage,
      image: item.thumbnailImage,
      accessoryImage: item.thumbnailImage != nil ? nil : colorSwatchImage,
      attributedTitle: item.attributedTitle,
      shortcuts: item.shortcuts,
      isSelected: item.isSelected,
      selectionIndex: item.multiSelectionIndex,
      selectionAppearance: selectionAppearance,
      isImage: item.hasImage,
      isPinned: item.isPinned,
      typeSymbol: item.contentTypeSymbol,
      onDelete: {
        appState.history.delete(item)
      },
      accessibilityLabel: item.accessibilityLabel
    ) {
      Text(verbatim: item.displayTitle)
    }
    .accessibilityIdentifier("copy-history-item")
    .accessibilityAddTraits(.isButton)
    .accessibilityAction(.default, performActivate)
    .onTapGesture(perform: handleTap)
    .historyItemContextMenu(for: item)
    .onAppear {
      item.ensureThumbnailImage()
    }
    .accessibilityAction(named: item.isPinned ? Text("history_item_unpin_action") : Text("history_item_pin_action")) {
      appState.history.togglePin(item)
    }
    .accessibilityAction(named: Text("history_item_delete_action")) {
      appState.history.delete(item)
    }
  }
}

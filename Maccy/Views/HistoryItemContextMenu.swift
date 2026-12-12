import AppKit
import Defaults
import SwiftUI

@MainActor
private final class ContextMenuTarget: NSObject {
  private var actions: [() -> Void] = []

  func register(_ action: @escaping () -> Void) -> Int {
    let tag = actions.count
    actions.append(action)
    return tag
  }

  @objc func invoke(_ sender: NSMenuItem) {
    guard actions.indices.contains(sender.tag) else { return }
    actions[sender.tag]()
  }
}

@MainActor
enum HistoryItemContextMenuBuilder {
  static func buildMenu(for item: HistoryItemDecorator, appState: AppState) -> NSMenu {
    let target = ContextMenuTarget()
    let menu = NSMenu()
    menu.autoenablesItems = false

    let isMultiSelect = appState.navigator.isMultiSelectInProgress
      && item.isSelected
      && appState.navigator.selection.count > 1

    if isMultiSelect {
      populateMultiSelectMenu(menu, appState: appState, target: target)
    } else {
      populateSingleItemMenu(menu, item: item, appState: appState, target: target)
    }

    for menuItem in menu.items {
      menuItem.representedObject = target
    }
    return menu
  }

  private static func populateSingleItemMenu(
    _ menu: NSMenu,
    item: HistoryItemDecorator,
    appState: AppState,
    target: ContextMenuTarget
  ) {
    addItem(
      to: menu,
      title: String(localized: "Paste"),
      symbol: "doc.on.clipboard",
      keyEquivalent: "\r",
      modifiers: [],
      target: target
    ) {
      appState.history.paste(item, removeFormatting: Defaults[.removeFormattingByDefault])
    }

    if (item.hasRichText || item.hasPlainText) && !item.hasImage && !item.hasFileURLs {
      addItem(
        to: menu,
        title: String(localized: "Paste Without Formatting"),
        symbol: "text.alignleft",
        target: target
      ) {
        appState.history.paste(item, removeFormatting: true)
      }
    }

    addItem(
      to: menu,
      title: String(localized: "Copy"),
      symbol: "doc.on.doc",
      keyEquivalent: "c",
      modifiers: [.command],
      target: target
    ) {
      appState.history.copyOnly(item)
    }

    menu.addItem(.separator())

    addItem(
      to: menu,
      title: item.isPinned ? String(localized: "Unpin") : String(localized: "Pin"),
      symbol: item.isPinned ? "pin.slash" : "pin",
      keyEquivalent: "p",
      modifiers: [.option],
      target: target
    ) {
      appState.history.togglePin(item)
    }

    if item.hasPlainText || item.hasRichText || item.hasImage {
      addItem(
        to: menu,
        title: String(localized: "Edit…"),
        symbol: "pencil",
        target: target
      ) {
        appState.beginEditing(item)
      }
    }

    if item.isLink,
       let url = URL(string: item.previewText.string.trimmingCharacters(in: .whitespacesAndNewlines)) {
      addItem(
        to: menu,
        title: String(localized: "Open Link"),
        symbol: "arrow.up.right.square",
        target: target
      ) {
        NSWorkspace.shared.open(url)
        appState.popup.close()
      }
    }

    if item.hasImage,
       !item.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      addItem(
        to: menu,
        title: String(localized: "Copy Extracted Text"),
        symbol: "text.viewfinder",
        target: target
      ) {
        Clipboard.shared.copyInMaccy(item.title)
      }
    }

    menu.addItem(.separator())

    addItem(
      to: menu,
      title: String(localized: "Delete"),
      symbol: "trash",
      keyEquivalent: "x",
      modifiers: [.control],
      target: target
    ) {
      appState.deleteSelection()
    }
  }

  private static func populateMultiSelectMenu(
    _ menu: NSMenu,
    appState: AppState,
    target: ContextMenuTarget
  ) {
    let selectedItems = appState.navigator.selection.items
    let count = selectedItems.count

    addItem(
      to: menu,
      title: String(localized: "Paste All (\(count))"),
      symbol: "doc.on.clipboard",
      keyEquivalent: "\r",
      modifiers: [],
      target: target
    ) {
      appState.select(flags: [])
    }

    addItem(
      to: menu,
      title: String(localized: "Paste Queue (\(count))"),
      symbol: "list.number",
      keyEquivalent: "\r",
      modifiers: [.command],
      target: target
    ) {
      appState.select(flags: [.command])
    }

    addItem(
      to: menu,
      title: String(localized: "Copy (\(count))"),
      symbol: "doc.on.doc",
      keyEquivalent: "c",
      modifiers: [.command],
      target: target
    ) {
      appState.history.copySelectedItems(selectedItems)
    }

    menu.addItem(.separator())

    let allPinned = selectedItems.allSatisfy(\.isPinned)
    let allUnpinned = selectedItems.allSatisfy(\.isUnpinned)
    addItem(
      to: menu,
      title: allPinned ? String(localized: "Unpin (\(count))") : String(localized: "Pin (\(count))"),
      symbol: allPinned ? "pin.slash" : "pin",
      keyEquivalent: "p",
      modifiers: [.option],
      isEnabled: allPinned || allUnpinned,
      target: target
    ) {
      appState.togglePin()
    }

    menu.addItem(.separator())

    addItem(
      to: menu,
      title: String(localized: "Delete (\(count) items)"),
      symbol: "trash",
      keyEquivalent: "x",
      modifiers: [.control],
      target: target
    ) {
      appState.deleteSelection()
    }
  }

  private static func addItem(
    to menu: NSMenu,
    title: String,
    symbol: String,
    keyEquivalent: String = "",
    modifiers: NSEvent.ModifierFlags = [],
    isEnabled: Bool = true,
    target: ContextMenuTarget,
    action: @escaping () -> Void
  ) {
    let menuItem = NSMenuItem(
      title: title,
      action: #selector(ContextMenuTarget.invoke(_:)),
      keyEquivalent: keyEquivalent
    )
    menuItem.keyEquivalentModifierMask = modifiers
    menuItem.target = target
    menuItem.tag = target.register(action)
    menuItem.isEnabled = isEnabled
    if let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) {
      image.isTemplate = true
      menuItem.image = image
    }
    menu.addItem(menuItem)
  }
}

private final class RightClickCatcherView: NSView {
  var onRightClick: ((NSEvent, NSView) -> Void)?

  override func hitTest(_ point: NSPoint) -> NSView? {
    guard let event = NSApp.currentEvent else { return nil }
    let isContextTrigger = event.type == .rightMouseDown
      || (event.type == .leftMouseDown && event.modifierFlags.contains(.control))
    guard isContextTrigger else { return nil }
    return super.hitTest(point)
  }

  override func rightMouseDown(with event: NSEvent) {
    onRightClick?(event, self)
  }

  override func mouseDown(with event: NSEvent) {
    if event.modifierFlags.contains(.control) {
      onRightClick?(event, self)
    } else {
      super.mouseDown(with: event)
    }
  }
}

private struct RightClickCatcherRepresentable: NSViewRepresentable {
  let onRightClick: (NSEvent, NSView) -> Void

  func makeNSView(context: Context) -> RightClickCatcherView {
    let view = RightClickCatcherView()
    view.onRightClick = onRightClick
    return view
  }

  func updateNSView(_ nsView: RightClickCatcherView, context: Context) {
    nsView.onRightClick = onRightClick
  }
}

private struct HistoryItemContextMenuModifier: ViewModifier {
  let item: HistoryItemDecorator
  @Environment(AppState.self) private var appState

  func body(content: Content) -> some View {
    content.overlay {
      RightClickCatcherRepresentable { event, view in
        if !(appState.navigator.isMultiSelectInProgress && item.isSelected) {
          appState.navigator.selectWithoutScrolling(item: item)
        }
        appState.isContextMenuOpen = true
        let menu = HistoryItemContextMenuBuilder.buildMenu(for: item, appState: appState)
        NSMenu.popUpContextMenu(menu, with: event, for: view)
        appState.isContextMenuOpen = false

        DispatchQueue.main.async {
          if let panel = appState.appDelegate?.panel,
             panel.isPresented,
             !panel.isKeyWindow,
             !appState.suppressPopupAutoClose,
             NSApp.alertWindow == nil {
            panel.close()
          }
        }
      }
    }
  }
}

extension View {
  func historyItemContextMenu(for item: HistoryItemDecorator) -> some View {
    modifier(HistoryItemContextMenuModifier(item: item))
  }
}

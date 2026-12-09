import Defaults
import SwiftUI

private struct KeycapBadge: View {
  let keys: [String]

  var body: some View {
    HStack(spacing: 3) {
      ForEach(keys, id: \.self) { key in
        Text(key)
          .font(.system(size: 10, weight: .semibold, design: .rounded))
          .foregroundStyle(.secondary)
          .padding(.horizontal, 5)
          .frame(minWidth: 18, minHeight: 18)
          .background(
            RoundedRectangle(cornerRadius: 4, style: .continuous)
              .fill(Color.primary.opacity(0.08))
          )
          .overlay(
            RoundedRectangle(cornerRadius: 4, style: .continuous)
              .strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5)
          )
      }
    }
  }
}

private struct FooterActionButton: View {
  let title: String
  let keys: [String]
  var isPrimary: Bool = false
  let action: () -> Void

  @State private var isHovered = false

  var body: some View {
    Button(action: action) {
      HStack(spacing: 6) {
        Text(title)
          .font(.system(size: 12, weight: isPrimary ? .semibold : .medium))
          .foregroundStyle(isPrimary ? .primary : .secondary)
        KeycapBadge(keys: keys)
      }
      .padding(.horizontal, 7)
      .padding(.vertical, 4)
      .background(
        RoundedRectangle(cornerRadius: 6, style: .continuous)
          .fill(isHovered ? Color.primary.opacity(0.08) : Color.clear)
      )
    }
    .buttonStyle(.plain)
    .excludeFromWindowMovableByBackground()
    .onHover { hovering in
      isHovered = hovering
    }
  }
}

struct FooterView: View {
  @Bindable var footer: Footer

  @Environment(AppState.self) private var appState
  @Environment(\.scenePhase) private var scenePhase
  @Default(.pasteByDefault) private var pasteByDefault
  @Default(.sortBy) private var sortBy
  @State private var accessibilityAllowed = Accessibility.isAllowed

  private var visibleCount: Int {
    appState.history.pinnedItems.count + appState.history.unpinnedItems.count
  }

  private func triggerFooterItem(named title: String) {
    guard let item = footer.items.first(where: { $0.title == title }) else { return }
    if item.confirmation != nil, Defaults[.suppressClearAlert] == false {
      item.showConfirmation = true
    } else {
      item.action()
    }
  }

  var body: some View {
    HStack(spacing: 8) {
      // Left status summary + stable-order indicator
      HStack(spacing: 6) {
        Image(systemName: "doc.on.clipboard")
          .font(.system(size: 11, weight: .medium))
          .foregroundStyle(.secondary)

        Text("\(visibleCount) items")
          .font(.system(size: 11, weight: .medium))
          .foregroundStyle(.secondary)

        if appState.navigator.isMultiSelectInProgress {
          HStack(spacing: 4) {
            Text("\(appState.navigator.selection.count) selected")
              .font(.system(size: 10.5, weight: .semibold))
            Button {
              appState.navigator.isManualMultiSelect = false
              appState.navigator.select(item: appState.navigator.leadHistoryItem)
            } label: {
              Image(systemName: "xmark.circle.fill")
                .font(.system(size: 10))
            }
            .buttonStyle(.plain)
            .excludeFromWindowMovableByBackground()
          }
          .foregroundStyle(Color.accentColor)
          .padding(.horizontal, 7)
          .padding(.vertical, 2.5)
          .background(Color.accentColor.opacity(0.14), in: Capsule())
        } else if sortBy == .firstCopiedAt {
          HStack(spacing: 3) {
            Image(systemName: "lock.fill")
              .font(.system(size: 8.5))
            Text("Order Locked")
              .font(.system(size: 10, weight: .medium))
          }
          .foregroundStyle(.secondary)
          .padding(.horizontal, 6)
          .padding(.vertical, 2)
          .background(Color.primary.opacity(0.06), in: Capsule())
          .help("Items keep their original copy order when pasted")
        }

        if pasteByDefault && !accessibilityAllowed {
          Button {
            Accessibility.openSettings()
          } label: {
            HStack(spacing: 4) {
              Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 9))
              Text("Grant Accessibility")
                .font(.system(size: 10.5, weight: .semibold))
            }
            .foregroundStyle(.orange)
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(Color.orange.opacity(0.14), in: Capsule())
          }
          .buttonStyle(.plain)
          .excludeFromWindowMovableByBackground()
          .help("macOS Accessibility permission is required for Enter auto-paste. Click to open Settings.")
        }
      }

      // Keep confirmation alert hooks mounted for ⌘⌥⌫ / ⌘⌥⇧⌫ shortcuts
      ZStack {
        if footer.items.count > 1 {
          ConfirmationView(item: footer.items[0]) { EmptyView() }
          ConfirmationView(item: footer.items[1]) { EmptyView() }
        }
      }
      .frame(width: 0, height: 0)

      Spacer()

      // Right action hints
      if appState.navigator.isMultiSelectInProgress {
        let count = appState.navigator.selection.count
        FooterActionButton(
          title: "Paste Queue (\(count))",
          keys: ["↵"],
          isPrimary: true
        ) {
          appState.select(flags: [])
        }

        FooterActionButton(
          title: "Paste All",
          keys: ["⌘", "↵"]
        ) {
          appState.select(flags: [.command])
        }

        FooterActionButton(
          title: "Copy",
          keys: ["⌘", "C"]
        ) {
          appState.history.copySelectedItems(appState.navigator.selection.items)
        }

        FooterActionButton(
          title: "Delete",
          keys: ["⌃", "X"]
        ) {
          appState.deleteSelection()
        }
      } else if let selectedItem = appState.navigator.leadHistoryItem {
        FooterActionButton(
          title: pasteByDefault ? "Paste" : "Copy",
          keys: ["↵"],
          isPrimary: true
        ) {
          appState.select(flags: [])
        }

        if pasteByDefault {
          FooterActionButton(title: "Copy", keys: ["⌘", "C"]) {
            appState.history.copyOnly(selectedItem)
          }
        }

        FooterActionButton(title: "Delete", keys: ["⌃", "X"]) {
          appState.deleteSelection()
        }

        FooterActionButton(
          title: selectedItem.isPinned ? "Unpin" : "Pin",
          keys: ["⌥", "P"]
        ) {
          appState.togglePin()
        }
      }

      Divider()
        .frame(height: 14)
        .overlay(Color.primary.opacity(0.12))

      Menu {
        Button {
          appState.openPreferences()
        } label: {
          Label("Settings… (⌘,)", systemImage: "gearshape")
        }

        Divider()

        Button(role: .destructive) {
          triggerFooterItem(named: "clear")
        } label: {
          Label("Clear History (⌘⌥⌫)", systemImage: "trash")
        }

        Button(role: .destructive) {
          triggerFooterItem(named: "clear_all")
        } label: {
          Label("Clear All Including Pinned", systemImage: "trash.fill")
        }

        Divider()

        Button {
          appState.openAbout()
        } label: {
          Label("About Maccy", systemImage: "info.circle")
        }

        Button {
          appState.quit()
        } label: {
          Label("Quit Maccy (⌘Q)", systemImage: "power")
        }
      } label: {
        HStack(spacing: 4) {
          Text("Actions")
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(.secondary)
          Image(systemName: "ellipsis.circle")
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
      }
      .menuStyle(.borderlessButton)
      .menuIndicator(.hidden)
      .fixedSize()
      .excludeFromWindowMovableByBackground()
    }
    .padding(.horizontal, 14)
    .frame(height: 38)
    .background(Color.primary.opacity(0.02))
    .onChange(of: scenePhase) {
      if scenePhase == .active {
        accessibilityAllowed = Accessibility.isAllowed
      }
    }
  }
}

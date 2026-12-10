import Defaults
import SwiftUI

private struct KeycapBadge: View {
  let keys: [String]

  var body: some View {
    HStack(spacing: 2) {
      ForEach(keys, id: \.self) { key in
        Text(key)
          .font(.system(size: 10, weight: .semibold, design: .rounded))
          .foregroundStyle(.secondary)
          .padding(.horizontal, 4.5)
          .frame(minWidth: 17, minHeight: 17)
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
  var isDisabled: Bool = false
  let action: () -> Void

  @State private var isHovered = false

  var body: some View {
    Button(action: action) {
      HStack(spacing: 5) {
        Text(title)
          .font(.system(size: 12, weight: isPrimary ? .semibold : .medium))
          .foregroundStyle(isPrimary ? .primary : .secondary)
        KeycapBadge(keys: keys)
      }
      .padding(.horizontal, 6)
      .padding(.vertical, 4)
      .background(
        RoundedRectangle(cornerRadius: 6, style: .continuous)
          .fill(!isDisabled && isHovered ? Color.primary.opacity(0.08) : Color.clear)
      )
      .opacity(isDisabled ? 0.4 : 1)
    }
    .buttonStyle(.plain)
    .disabled(isDisabled)
    .excludeFromWindowMovableByBackground()
    .onHover { hovering in
      isHovered = hovering
    }
  }
}

private struct FooterIconButton: View {
  let systemImage: String
  let help: String
  let action: () -> Void

  @State private var isHovered = false

  var body: some View {
    Button(action: action) {
      Image(systemName: systemImage)
        .font(.system(size: 12.5, weight: .medium))
        .foregroundStyle(isHovered ? .primary : .secondary)
        .frame(width: 24, height: 24)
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
    .help(help)
  }
}

struct FooterView: View {
  @Bindable var footer: Footer

  @Environment(AppState.self) private var appState
  @Environment(\.scenePhase) private var scenePhase
  @Default(.pasteByDefault) private var pasteByDefault
  @Default(.sortBy) private var sortBy
  @State private var accessibilityAllowed = Accessibility.isAllowed
  @State private var isMoreHovered = false

  private var visibleCount: Int {
    appState.history.pinnedItems.count + appState.history.unpinnedItems.count
  }

  var body: some View {
    HStack(spacing: 6) {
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

      Spacer()

      // Right action hints or non-blocking inline clear confirmation
      if let clearMode = appState.pendingClearConfirmation {
        HStack(spacing: 6) {
          Text(clearMode == .all ? "Clear all incl. pinned?" : "Clear all history?")
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(.secondary)

          Button {
            appState.confirmPendingClearHistory()
          } label: {
            HStack(spacing: 4) {
              Text("Confirm")
                .font(.system(size: 11.5, weight: .semibold))
              Text("↵")
                .font(.system(size: 10, weight: .semibold, design: .rounded))
                .opacity(0.85)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 9)
            .padding(.vertical, 3.5)
            .background(Color.red, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
          }
          .buttonStyle(.plain)
          .excludeFromWindowMovableByBackground()
          .accessibilityIdentifier("confirmation-confirm")

          FooterActionButton(title: "Cancel", keys: ["Esc"]) {
            appState.cancelPendingClearHistory()
          }
        }
      } else if appState.navigator.isMultiSelectInProgress {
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
      } else {
        let selectedItem = appState.navigator.leadHistoryItem
        let noSelection = selectedItem == nil

        FooterActionButton(
          title: pasteByDefault ? "Paste" : "Copy",
          keys: ["↵"],
          isPrimary: !noSelection,
          isDisabled: noSelection
        ) {
          appState.select(flags: [])
        }

        if pasteByDefault {
          FooterActionButton(title: "Copy", keys: ["⌘", "C"], isDisabled: noSelection) {
            appState.history.copyOnly(selectedItem)
          }
        }

        FooterActionButton(title: "Delete", keys: ["⌃", "X"], isDisabled: noSelection) {
          appState.deleteSelection()
        }

        FooterActionButton(
          title: selectedItem?.isPinned == true ? "Unpin" : "Pin",
          keys: ["⌥", "P"],
          isDisabled: noSelection
        ) {
          appState.togglePin()
        }

        if appState.history.totalCount > 0 {
          FooterActionButton(title: "Clear All", keys: ["⌘", "⌥", "⌫"]) {
            let includePinned = NSEvent.modifierFlags.contains(.shift)
            appState.requestClearHistory(includePinned: includePinned)
          }
          .accessibilityIdentifier("clear-history-button")
          .help("Clear history (⌘⌥⌫). Hold ⇧ to also clear pinned items (⌘⌥⇧⌫).")
        }
      }

      Divider()
        .frame(height: 14)
        .overlay(Color.primary.opacity(0.12))

      // Decoupled Settings button (1-click) and More menu (secondary app actions only)
      HStack(spacing: 2) {
        FooterIconButton(systemImage: "gearshape", help: "Settings… (⌘,)") {
          appState.openPreferences()
        }

        Menu {
          if appState.history.hasPinnedItems {
            Button(role: .destructive) {
              appState.requestClearHistory(includePinned: true)
            } label: {
              Label("Clear All Including Pinned (⌘⌥⇧⌫)", systemImage: "trash.fill")
            }

            Divider()
          }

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
          Image(systemName: "ellipsis.circle")
            .font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(isMoreHovered ? .primary : .secondary)
            .frame(width: 24, height: 24)
            .background(
              RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(isMoreHovered ? Color.primary.opacity(0.08) : Color.clear)
            )
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .excludeFromWindowMovableByBackground()
        .onHover { hovering in
          isMoreHovered = hovering
        }
        .help("More")
      }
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

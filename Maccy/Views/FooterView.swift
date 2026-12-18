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
  @Environment(\.controlSize) private var controlSize
  let title: LocalizedStringKey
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
          .fixedSize()
          .foregroundStyle(isPrimary ? .primary : .secondary)
        if controlSize == .small {
          Text(keys.joined())
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(.secondary)
        } else {
          KeycapBadge(keys: keys)
        }
      }
      .padding(.horizontal, controlSize == .small ? 3 : 6)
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
  let help: LocalizedStringKey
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
    .help(Text(help))
    .accessibilityLabel(Text(help))
  }
}

struct FooterView: View {
  @Bindable var footer: Footer

  @Environment(AppState.self) private var appState
  @Environment(\.scenePhase) private var scenePhase
  @Default(.pasteByDefault) private var pasteByDefault
  @Default(.sortBy) private var sortBy
  @State private var accessibilityAllowed = Accessibility.isAllowed
  @State private var isSortHovered = false

  private var visibleCount: Int {
    appState.history.pinnedItems.count + appState.history.unpinnedItems.count
  }

  var body: some View {
    ViewThatFits(in: .horizontal) {
      controls(compact: false)
      controls(compact: true).controlSize(.small)
    }
    .lineLimit(1)
    .padding(.horizontal, 14)
    .frame(height: 38)
    .background(Color.primary.opacity(0.02))
    .onChange(of: scenePhase) {
      if scenePhase == .active {
        accessibilityAllowed = Accessibility.isAllowed
      }
    }
  }

  private func controls(compact: Bool) -> some View {
    HStack(spacing: 6) {
      // Left status summary + stable-order indicator
      HStack(spacing: 6) {
        Image(systemName: "doc.on.clipboard")
          .font(.system(size: 11, weight: .medium))
          .foregroundStyle(.secondary)

        Text("\(visibleCount) items")
          .fixedSize()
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
            .accessibilityLabel(Text("Exit Multiple Selection"))
            .excludeFromWindowMovableByBackground()
          }
          .foregroundStyle(Color.accentColor)
          .padding(.horizontal, 7)
          .padding(.vertical, 2.5)
          .background(Color.accentColor.opacity(0.14), in: Capsule())
        } else {
          Menu {
            ForEach(Sorter.By.allCases) { mode in
              Button {
                sortBy = mode
              } label: {
                if sortBy == mode {
                  Label(mode.description, systemImage: "checkmark")
                } else {
                  Text(mode.description)
                }
              }
            }
          } label: {
            HStack(spacing: 3.5) {
              Image(systemName: sortBy.symbolName)
                .font(.system(size: 8.5, weight: .medium))
              Text(sortBy.shortTitle)
                .font(.system(size: 10, weight: .medium))
              Image(systemName: "chevron.up.chevron.down")
                .font(.system(size: 7.5, weight: .semibold))
                .opacity(0.65)
            }
            .foregroundStyle(isSortHovered ? .primary : .secondary)
            .padding(.horizontal, 6.5)
            .padding(.vertical, 2.5)
            .background(
              Color.primary.opacity(isSortHovered ? 0.11 : 0.06),
              in: Capsule()
            )
          }
          .menuStyle(.borderlessButton)
          .menuIndicator(.hidden)
          .fixedSize()
          .excludeFromWindowMovableByBackground()
          .onHover { hovering in
            isSortHovered = hovering
          }
          .help(Text("\(sortBy.detailDescription) Click to switch sort order."))
        }

        if pasteByDefault && !accessibilityAllowed {
          Button {
            Accessibility.openSettings()
          } label: {
            HStack(spacing: 4) {
              Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 9))
              if !compact {
                Text("Grant Accessibility")
                  .font(.system(size: 10.5, weight: .semibold))
              }
            }
            .foregroundStyle(.orange)
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(Color.orange.opacity(0.14), in: Capsule())
          }
          .buttonStyle(.plain)
          .excludeFromWindowMovableByBackground()
          .accessibilityLabel(Text("Grant Accessibility"))
          .help("macOS Accessibility permission is required for Enter auto-paste. Click to open Settings.")
        }
      }

      Spacer()

      // Right action hints or non-blocking inline clear confirmation
      if let failedMode = appState.failedClearHistory {
        HStack(spacing: 6) {
          Text("Could not clear clipboard history")
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(.red)
            .accessibilityIdentifier("history-clear-error")
          FooterActionButton(title: "Try Again", keys: []) {
            appState.performClearHistory(includePinned: failedMode == .all)
          }
          FooterActionButton(title: "Dismiss", keys: []) {
            appState.failedClearHistory = nil
          }
        }
      } else if let clearMode = appState.pendingClearConfirmation {
        HStack(spacing: 6) {
          Text(clearMode == .all ? String(localized: "Clear all items including pinned?")
                                 : String(localized: "Clear unpinned items?"))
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
          title: "Paste All (\(count))",
          keys: ["↵"],
          isPrimary: true
        ) {
          appState.select(flags: [])
        }

        FooterActionButton(
          title: "Paste Queue",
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
          FooterActionButton(title: "Clear History", keys: ["⌘", "⌥", "⌫"]) {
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

      // Single Settings button (About & Quit live inside Settings)
      FooterIconButton(systemImage: "gearshape", help: "Settings… (⌘,)") {
        appState.openPreferences()
      }
    }
  }
}

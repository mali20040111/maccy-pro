import Defaults
import SwiftUI

struct HistoryListView: View {
  @Binding var searchQuery: String
  @FocusState.Binding var searchFocused: Bool

  @Environment(AppState.self) private var appState
  @Environment(ModifierFlags.self) private var modifierFlags
  @Environment(\.scenePhase) private var scenePhase

  @Default(.pinTo) private var pinTo

  private var pinnedItems: [HistoryItemDecorator] {
    appState.history.pinnedItems
  }
  private var unpinnedItems: [HistoryItemDecorator] {
    appState.history.unpinnedItems
  }
  private var pinsVisible: Bool {
    !pinnedItems.isEmpty
  }

  @ViewBuilder
  private func sectionHeader(_ title: LocalizedStringKey, count: Int) -> some View {
    HStack(spacing: 6) {
      Text(title)
        .font(.system(size: 11, weight: .semibold))
        .foregroundStyle(.secondary)
      Text("\(count)")
        .font(.system(size: 10, weight: .medium))
        .foregroundStyle(.tertiary)
      Spacer()
    }
    .padding(.horizontal, 12)
    .padding(.top, 10)
    .padding(.bottom, 4)
  }

  var body: some View {
    let topPinsVisible = pinTo == .top && pinsVisible
    let bottomPinsVisible = pinTo == .bottom && pinsVisible
    let historyEmpty = unpinnedItems.isEmpty
    let allEmpty = pinnedItems.isEmpty && unpinnedItems.isEmpty

    Group {
      if allEmpty {
        VStack(spacing: 10) {
          Spacer()
          Image(systemName: appState.history.isFiltering ? "line.3.horizontal.decrease.circle" : "doc.on.clipboard")
            .font(.system(size: 28, weight: .light))
            .foregroundStyle(.tertiary)
          Text(appState.history.isFiltering
               ? String(localized: "No matching entries")
               : String(localized: "Clipboard history is empty"))
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(.secondary)
          if appState.history.activeFilter != .all {
            Button("Show All Types") {
              appState.history.activeFilter = .all
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
          }
          Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
      } else {
        ScrollView {
          ScrollViewReader { proxy in
            VStack(alignment: .leading, spacing: 0) {
              if let stack = appState.history.pasteStack,
                 !stack.items.isEmpty {
                PasteStackView(stack: stack)
                  .padding(.horizontal, 8)
                  .padding(.top, 6)
              }

              if topPinsVisible {
                sectionHeader("Pinned", count: pinnedItems.count)
                PinsView(items: pinnedItems)
                  .padding(.horizontal, 8)
              }

              if !historyEmpty {
                sectionHeader("History", count: unpinnedItems.count)
                MultipleSelectionListView(items: unpinnedItems) { previous, item, next, index in
                  HistoryItemView(item: item, previous: previous, next: next, index: index)
                }
                .padding(.horizontal, 8)
              }

              if bottomPinsVisible {
                sectionHeader("Pinned", count: pinnedItems.count)
                PinsView(items: pinnedItems)
                  .padding(.horizontal, 8)
              }
            }
            .padding(.bottom, 10)
            .task(id: appState.navigator.scrollTarget) {
              guard appState.navigator.scrollTarget != nil else { return }

              try? await Task.sleep(for: .milliseconds(10))
              guard !Task.isCancelled else { return }

              if let selection = appState.navigator.scrollTarget {
                proxy.scrollTo(selection)
                appState.navigator.scrollTarget = nil
              }
            }
          }
        }
        .accessibilityIdentifier("history-scroll-view")
      }
    }
    .onChange(of: scenePhase) {
      if scenePhase == .active {
        searchFocused = true
        appState.navigator.isKeyboardNavigating = true
        appState.navigator.hoverSelectionWhileKeyboardNavigating = nil

        let currentLead = appState.navigator.leadHistoryItem
        let leadStillVisible = currentLead.map { lead in
          appState.history.items.contains(where: { $0.id == lead.id })
        } ?? false

        if appState.history.hasNewExternalCopy || !leadStillVisible {
          appState.history.hasNewExternalCopy = false
          appState.navigator.select(item: appState.history.firstUnpinnedItem ?? appState.history.firstPinnedItem)
        } else if let currentLead {
          // Keep exact cursor position across sequential pastes (e.g. multiple images).
          appState.navigator.scrollTarget = currentLead.id
        }
      } else {
        modifierFlags.flags = []
        appState.navigator.isKeyboardNavigating = true
        appState.navigator.hoverSelectionWhileKeyboardNavigating = nil
      }
    }
  }
}

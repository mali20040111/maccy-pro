import Defaults
import SwiftUI

struct SlideoutContentView: View {
  @Environment(AppState.self) var appState
  @Default(.openPreviewAutomatically) private var automatic
  @Default(.previewDelay) private var delay
  @State private var delayedItem: HistoryItemDecorator?

  private var activeItem: HistoryItemDecorator? {
    guard let lead = appState.navigator.leadHistoryItem else { return nil }
    if !automatic || delay <= 0 || delayedItem?.id == lead.id {
      return lead
    }
    if let delayedItem,
       appState.history.items.contains(where: { $0.id == delayedItem.id }) {
      return delayedItem
    }
    return lead
  }

  var body: some View {
    VStack(spacing: 0) {
      if let item = activeItem {
        PreviewItemView(item: item)
      } else if let pasteStack = appState.history.pasteStack,
                appState.navigator.pasteStackSelected {
        VStack(spacing: 0) {
          ToolbarView()
            .padding(.horizontal, 14)
            .padding(.top, 10)
          PasteStackPreviewView(pasteStack: pasteStack)
            .padding(14)
        }
      } else {
        VStack(spacing: 10) {
          Spacer()
          Image(systemName: "doc.on.clipboard")
            .font(.system(size: 32, weight: .ultraLight))
            .foregroundStyle(.tertiary)
          Text("Select an item to preview")
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(.secondary)
          Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .task(id: appState.navigator.leadHistoryItem?.id) {
      guard let lead = appState.navigator.leadHistoryItem else {
        delayedItem = nil
        return
      }
      guard automatic && delay > 0 else {
        delayedItem = lead
        return
      }
      if delayedItem == nil {
        delayedItem = lead
        return
      }
      try? await Task.sleep(for: .milliseconds(delay))
      guard !Task.isCancelled else { return }
      delayedItem = lead
    }
  }
}

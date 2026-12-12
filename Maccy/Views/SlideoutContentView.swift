import Defaults
import SwiftUI

struct SlideoutContentView: View {
  @Environment(AppState.self) var appState
  @Default(.openPreviewAutomatically) private var automatic
  @Default(.previewDelay) private var delay
  @State private var readyID: UUID?

  var body: some View {
    VStack(spacing: 0) {
      if let item = appState.navigator.leadHistoryItem {
        if !automatic || delay <= 0 || readyID == item.id {
          PreviewItemView(item: item)
        } else {
          Color.clear
            .task(id: item.id) {
              try? await Task.sleep(for: .milliseconds(delay))
              guard !Task.isCancelled else { return }
              readyID = item.id
            }
        }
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
  }
}

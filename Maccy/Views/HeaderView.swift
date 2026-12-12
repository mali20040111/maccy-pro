import Defaults
import SwiftUI

struct HeaderView: View {
  @Default(.showSearch) private var showSearch
  @Default(.searchVisibility) private var searchVisibility
  @Default(.showTitle) private var showTitle
  @State private var appState = AppState.shared
  @Environment(\.scenePhase) private var scenePhase

  @FocusState.Binding var searchFocused: Bool

  var body: some View {
    let showField = showSearch && searchVisibility == .always || !appState.history.searchQuery.isEmpty
    HStack(spacing: 12) {
      if showField && showTitle {
        Text(verbatim: "Maccy").font(.headline)
      }
      // Keep the field focused for type-to-search, including IME composition.
      SearchFieldView(
        placeholder: showField ? "search_placeholder" : "",
        showIcon: showField,
        query: $appState.history.searchQuery
      )
      .focused($searchFocused)
      .frame(maxWidth: .infinity)
      .onChange(of: scenePhase) {
        if scenePhase == .background && !appState.history.searchQuery.isEmpty {
          appState.history.searchQuery = ""
        }
      }

      // Top-right type filter picker
      Menu {
        ForEach(HistoryFilter.allCases) { filter in
          Button {
            appState.history.activeFilter = filter
          } label: {
            Label(filter.title, systemImage: filter.systemImage)
          }
        }
      } label: {
        HStack(spacing: 6) {
          Image(systemName: appState.history.activeFilter.systemImage)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(appState.history.activeFilter == .all ? Color.secondary : Color.accentColor)
          Text(appState.history.activeFilter.title)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(.primary)
          Image(systemName: "chevron.up.chevron.down")
            .font(.system(size: 9, weight: .semibold))
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(
          RoundedRectangle(cornerRadius: 7, style: .continuous)
            .fill(
              appState.history.activeFilter == .all
                ? Color.primary.opacity(0.06)
                : Color.accentColor.opacity(0.16)
            )
        )
        .overlay(
          RoundedRectangle(cornerRadius: 7, style: .continuous)
            .strokeBorder(
              appState.history.activeFilter == .all
                ? Color.primary.opacity(0.1)
                : Color.accentColor.opacity(0.35),
              lineWidth: 0.75
            )
        )
      }
      .menuStyle(.borderlessButton)
      .menuIndicator(.hidden)
      .fixedSize()
      .excludeFromWindowMovableByBackground()
      .help("Filter by content type (⌘P)")
    }
    .padding(.horizontal, 16)
    .frame(height: 50)
    .background(.clear)
  }
}

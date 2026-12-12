import SwiftUI

struct SearchFieldView: View {
  var placeholder: LocalizedStringKey
  var showIcon = true
  @Binding var query: String

  @Environment(AppState.self) private var appState

  var body: some View {
    HStack(spacing: 10) {
      Image(systemName: "magnifyingglass")
        .font(.system(size: 14, weight: .medium))
        .foregroundStyle(.secondary)
        .opacity(showIcon ? 1 : 0)
        .accessibilityHidden(true)

      TextField(placeholder, text: $query)
        .font(.system(size: 15, weight: .regular))
        .accessibilityLabel(Text("search_placeholder"))
        .disableAutocorrection(true)
        .lineLimit(1)
        .textFieldStyle(.plain)
        .onSubmit {
          appState.select(flags: .currentModifierFlags)
        }

      if !query.isEmpty {
        Button {
          query = ""
        } label: {
          Image(systemName: "xmark.circle.fill")
            .font(.system(size: 13))
            .foregroundStyle(.secondary)
        }
        .buttonStyle(.plain)
        .excludeFromWindowMovableByBackground()
        .accessibilityLabel(Text("search_clear_accessibility_label"))
      }
    }
  }
}

#Preview {
  return List {
    SearchFieldView(placeholder: "search_placeholder", query: .constant(""))
    SearchFieldView(placeholder: "search_placeholder", query: .constant("search"))
  }
  .frame(width: 300)
  .environment(\.locale, .init(identifier: "en"))
}

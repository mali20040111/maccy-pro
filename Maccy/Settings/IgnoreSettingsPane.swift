import SwiftUI

struct IgnoreSettingsPane: View {
  var body: some View {
    TabView {
      IgnoreApplicationsSettingsView()
        .tabItem {
          Text("ApplicationsTab", tableName: "IgnoreSettings")
        }
      IgnorePasteboardTypesSettingsView()
        .tabItem {
          Text("PasteboardTypesTab", tableName: "IgnoreSettings")
        }
      IgnoreRegexpsSettingsView()
        .tabItem {
          Text("RegexpTab", tableName: "IgnoreSettings")
        }
    }
    .frame(maxWidth: 500, minHeight: 400)
    .padding()
  }
}

#Preview {
  IgnoreSettingsPane()
    .environment(\.locale, .init(identifier: "en"))
}

/// A rule is committed only on Save. The controls never write placeholder examples to Defaults.
struct IgnoreRuleList<Accessory: View>: View {
  @Binding var rules: [String]
  let kind: IgnoreRuleDraft.Kind
  @ViewBuilder let accessory: () -> Accessory

  @State private var selection: String?
  @State private var edit: IgnoreRuleDraft?

  private var visibleRules: [String] {
    var seen = Set<String>()
    return rules.filter { seen.insert($0).inserted }
  }

  var body: some View {
    List(visibleRules, id: \.self, selection: $selection) { rule in
      Text(verbatim: rule).tag(rule)
    }
    .contextMenu(forSelectionType: String.self) { items in
      if let rule = items.first {
        Button { edit = IgnoreRuleDraft(original: rule) } label: {
          Text("Edit Rule", tableName: "IgnoreSettings")
        }
        Button(role: .destructive) { remove(rule) } label: {
          Text("Remove Rule", tableName: "IgnoreSettings")
        }
      }
    } primaryAction: { items in
      if let rule = items.first { edit = IgnoreRuleDraft(original: rule) }
    }
    .onDeleteCommand(perform: removeSelection)

    HStack {
      ControlGroup {
        Button { edit = IgnoreRuleDraft() } label: {
          Label { Text("Add Rule", tableName: "IgnoreSettings") } icon: { Image(systemName: "plus") }
        }
        Button { removeSelection() } label: {
          Label { Text("Remove Rule", tableName: "IgnoreSettings") } icon: { Image(systemName: "minus") }
        }
        .disabled(selection == nil)
        Button {
          if let selection { edit = IgnoreRuleDraft(original: selection) }
        } label: {
          Label { Text("Edit Rule", tableName: "IgnoreSettings") } icon: { Image(systemName: "pencil") }
        }
        .disabled(selection == nil)
      }
      .labelStyle(.iconOnly)
      .fixedSize()
      Spacer()
      accessory()
    }
    .onChange(of: rules) {
      if let selection, !rules.contains(selection) { self.selection = nil }
    }
    .sheet(item: $edit) { draft in
      IgnoreRuleEditor(draft: draft, rules: $rules, kind: kind) { selection = $0 }
    }
  }

  private func removeSelection() {
    guard let selection else { return }
    remove(selection)
  }

  private func remove(_ rule: String) {
    rules.removeAll { $0 == rule }
    if selection == rule {
      selection = nil
    }
  }
}

private struct IgnoreRuleEditor: View {
  @State var draft: IgnoreRuleDraft
  @Binding var rules: [String]
  let kind: IgnoreRuleDraft.Kind
  let onSave: (String) -> Void
  @Environment(\.dismiss) private var dismiss
  @FocusState private var focused: Bool

  private var problem: IgnoreRuleDraft.Problem? {
    do {
      _ = try draft.replacement(in: rules, kind: kind)
      return nil
    } catch { return error }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      let label = Text(kind == .regexp ? "RegexpTab" : "PasteboardTypesTab", tableName: "IgnoreSettings")
      label.font(.headline)
      TextField(kind == .regexp ? "^[a-zA-Z0-9]{50}$" : "com.example.type", text: $draft.text)
        .accessibilityLabel(label)
        .focused($focused)
        .onSubmit(save)
      Group {
        switch problem {
        case .duplicate: Text("This rule already exists.", tableName: "IgnoreSettings")
        case .invalidPattern: Text("Invalid regular expression.", tableName: "IgnoreSettings")
        case .missingOriginal: Text("This rule no longer exists.", tableName: "IgnoreSettings")
        case .empty, nil: EmptyView()
        }
      }
      .font(.caption)
      .foregroundStyle(.red)
      HStack {
        Spacer()
        Button(role: .cancel) { dismiss() } label: {
          Text("Cancel", tableName: "IgnoreSettings")
        }
        .keyboardShortcut(.cancelAction)
        Button { save() } label: { Text("Save Rule", tableName: "IgnoreSettings") }
          .keyboardShortcut(.defaultAction)
          .disabled(problem != nil)
      }
    }
    .padding(20)
    .frame(minWidth: 350)
    .onAppear { focused = true }
  }

  private func save() {
    do {
      if let updated = try draft.replacement(in: rules, kind: kind) { rules = updated }
      onSave(draft.normalizedText(for: kind))
      dismiss()
    } catch { /* The inline error remains visible; keep the original rule active. */ }
  }
}

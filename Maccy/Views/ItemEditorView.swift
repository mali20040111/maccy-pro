import AppKit
import SwiftUI

struct ItemEditorView: View {
  @Environment(AppState.self) private var appState
  @Environment(\.dismiss) private var dismiss

  let item: HistoryItemDecorator

  @State private var editableTitle: String
  @State private var editableContent: LargeTextView.EditorState
  @State private var selectedPin: String?
  @State private var availablePins: [String] = []

  private var targetItem: HistoryItemDecorator {
    appState.editingItem ?? item
  }

  private var isContentTooLarge: Bool {
    targetItem.previewText.isTruncated
  }

  // Content can only be edited safely as plain text.
  private var isTextContent: Bool {
    targetItem.hasPlainText && !targetItem.hasImage && !targetItem.hasFileURLs
  }

  private var isRichText: Bool {
    targetItem.hasRichText && !targetItem.hasImage && !targetItem.hasFileURLs
  }

  private var hasWarning: Bool {
    isContentTooLarge || (isRichText && editableContent.hasChanges)
  }

  private enum Field: Hashable {
    case title
    case pin
  }

  @FocusState private var focusedField: Field?

  init(for item: HistoryItemDecorator) {
    self.item = item
    self._editableTitle = State(initialValue: item.item.title)
    self._editableContent = State(initialValue: LargeTextView.EditorState(text: item.previewText.string))
    self._selectedPin = State(initialValue: item.item.pin)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      VStack(alignment: .leading, spacing: 10) {
        HStack(alignment: .firstTextBaseline) {
          Text("Alias", tableName: "PinsSettings")
            .frame(width: 80, alignment: .leading)

          TextField("", text: $editableTitle)
            .accessibilityLabel(Text("Alias", tableName: "PinsSettings"))
            .disabled(targetItem.hasImage)
            .focused($focusedField, equals: .title)
            .onSubmit(saveChanges)
        }

        if targetItem.isPinned {
          HStack(alignment: .firstTextBaseline) {
            Text("Key", tableName: "PinsSettings")
              .frame(width: 80, alignment: .leading)

            Picker("", selection: $selectedPin) {
              ForEach(uniquePins, id: \.self) { pin in
                Text(pin).tag(pin as String?)
              }
            }
            .labelsHidden()
            .accessibilityLabel(Text("Key", tableName: "PinsSettings"))
            .focused($focusedField, equals: .pin)
            .frame(maxWidth: 220, alignment: .leading)
          }
        }
      }

      VStack(alignment: .leading, spacing: 8) {
        HStack(spacing: 8) {
          Text("Content", tableName: "PinsSettings")
            .font(.headline)

          if hasWarning {
            Label {
              if isContentTooLarge {
                Text(NSLocalizedString(
                  "ParagraphsTooLongToEdit",
                  tableName: "PinsSettings",
                  value: "Text contains paragraphs that are too long to edit.",
                  comment: ""
                ))
              } else {
                Text("RichTextEditWarning", tableName: "PinsSettings")
              }
            } icon: {
              Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            }
          }
        }

        contentEditor
      }

      HStack {
        Spacer()
        Button("Cancel", role: .cancel) {
          dismiss()
        }
        .keyboardShortcut(.cancelAction)

        Button("Done", action: saveChanges)
          .keyboardShortcut(.return, modifiers: .command)
          .disabled(!hasChangesToApply)
      }
    }
    .padding(16)
    .frame(minWidth: 540, minHeight: 360)
    .accessibilityElement(children: .contain)
    .accessibilityLabel(Text("EditItem", tableName: "PreviewItemView"))
    .onAppear {
      availablePins = appState.history.availablePins
      focusedField = targetItem.hasImage ? .pin : .title
    }
    .onExitCommand { dismiss() }
  }

  @ViewBuilder
  private var contentEditor: some View {
    Group {
      if isTextContent || isRichText {
        LargeTextView(
          editorState: editableContent,
          isEditable: !isContentTooLarge,
          accessibilityLabel: NSLocalizedString("Content", tableName: "PinsSettings", comment: ""),
          onCancel: { dismiss() }
        )
          .disabled(isContentTooLarge)
          .padding(.horizontal, 8)
          .padding(.vertical, 6)
      } else {
        Text("ContentIsNotText", tableName: "PinsSettings")
          .foregroundStyle(.secondary)
          .frame(
            maxWidth: .infinity,
            maxHeight: .infinity,
            alignment: .topLeading
          )
          .padding(12)
      }
    }
    .frame(maxWidth: .infinity, minHeight: 180)
    .background {
      RoundedRectangle(cornerRadius: 6, style: .continuous)
        .fill(Color(nsColor: .textBackgroundColor))
    }
    .overlay {
      RoundedRectangle(cornerRadius: 6, style: .continuous)
        .stroke(Color(nsColor: .separatorColor), lineWidth: 1)
    }
    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
  }

  private var uniquePins: [String] {
    HistoryItem.sortedPins(Set(availablePins + [targetItem.item.pin, selectedPin].compactMap { $0 }))
  }

  private var hasChangesToApply: Bool {
    let current = targetItem
    guard current.item.modelContext != nil else { return false }
    let titleChanged = !current.hasImage && editableTitle != current.item.title
    let pinChanged = selectedPin != nil && selectedPin != current.item.pin
    let contentChanged = (isTextContent || isRichText) && editableContent.hasChanges
    return titleChanged || pinChanged || contentChanged
  }

  private func applyChanges() {
    let current = targetItem
    Self.applyEdits(
      to: current,
      in: appState.history,
      title: editableTitle,
      pin: selectedPin,
      editedText: (isTextContent || isRichText) && editableContent.hasChanges ? editableContent.text : nil
    )
  }

  @MainActor
  static func applyEdits(
    to current: HistoryItemDecorator,
    in history: History,
    title: String,
    pin: String?,
    editedText: String?
  ) {
    guard current.item.modelContext != nil else { return }
    var contentOrTitleChanged = false

    if !current.hasImage && title != current.item.title {
      current.item.title = title
      current.title = title
      contentOrTitleChanged = true
    }

    if let pin {
      history.updatePin(current.item, to: pin)
    }

    if let editedText,
       !current.hasImage,
       !current.hasFileURLs,
       let data = editedText.data(using: .utf8) {
      let historyItem = current.item
      let stringType = NSPasteboard.PasteboardType.string.rawValue
      let removed = historyItem.contents.filter { $0.type != stringType }
      historyItem.contents.removeAll { $0.type != stringType }
      removed.forEach(Storage.shared.context.delete)

      if let index = historyItem.contents.firstIndex(where: {
        $0.type == stringType
      }) {
        historyItem.contents[index].replacePayload(type: stringType, value: data)
      } else {
        historyItem.contents.append(
          HistoryItemContent(type: stringType, value: data)
        )
      }
      current.refreshAfterEdit()
      contentOrTitleChanged = true
    }

    if contentOrTitleChanged {
      history.refreshAfterEdit()
    }
    try? Storage.shared.context.save()
  }

  private func saveChanges() {
    guard hasChangesToApply else { return }
    applyChanges()
    dismiss()
  }
}

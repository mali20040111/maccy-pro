import AppIntents

struct Delete: AppIntent, CustomIntentMigratedAppIntent {
  static let intentClassName = "DeleteIntent"

  static let title: LocalizedStringResource = "Delete Item from Clipboard History"
  static let description = IntentDescription("Deletes an item from Maccy clipboard history.")

  @Parameter(title: "Number", default: 1)
  var number: Int

  static var parameterSummary: some ParameterSummary {
    Summary("Delete \(\.$number) Item from Clipboard History")
  }

  func perform() async throws -> some IntentResult {
    try await MainActor.run {
      let item = try AppState.shared.history.itemForIntent(number: number)

      // Shortcuts must not report success if the persistence transaction failed.
      try AppState.shared.history.deleteBatch([item])
    }

    return .result()
  }
}

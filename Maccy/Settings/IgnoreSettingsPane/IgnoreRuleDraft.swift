import Foundation

/// Editing preferences must never temporarily remove an active clipboard filter.
struct IgnoreRuleDraft: Identifiable {
  enum Kind { case pasteboardType, regexp }
  enum Problem: Error, Equatable { case empty, duplicate, invalidPattern, missingOriginal }

  let id = UUID()
  let original: String?
  var text: String

  init(original: String? = nil) {
    self.original = original
    text = original ?? ""
  }

  func normalizedText(for kind: Kind) -> String {
    kind == .pasteboardType ? text.trimmingCharacters(in: .whitespacesAndNewlines) : text
  }

  /// nil means there is no preference write to make, even for legacy duplicate rules.
  func replacement(in rules: [String], kind: Kind) throws(Problem) -> [String]? {
    if let original, !rules.contains(original) { throw .missingOriginal }
    let value = normalizedText(for: kind)
    if value == original { return nil }
    guard !value.isEmpty else { throw .empty }
    guard !rules.contains(value) else { throw .duplicate }
    if kind == .regexp, (try? NSRegularExpression(pattern: value)) == nil { throw .invalidPattern }

    guard let original else { return rules + [value] }
    // The old Add button could persist the same default expression multiple times.
    // Treat identical rules as one without rewriting unrelated rules or their order.
    var replaced = false
    return rules.compactMap { rule in
      guard rule == original else { return rule }
      guard !replaced else { return nil }
      replaced = true
      return value
    }
  }
}

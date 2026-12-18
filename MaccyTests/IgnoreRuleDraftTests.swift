import Testing
@testable import Maccy

@MainActor
struct IgnoreRuleDraftTests {
  private let original = ["^token$", "^number$"]

  @Test("Return without editing never rewrites an active filter")
  func untouched() throws {
    let draft = IgnoreRuleDraft(original: original[0])
    #expect(try draft.replacement(in: original, kind: .regexp) == nil)
    #expect(try draft.replacement(in: original, kind: .pasteboardType) == nil)
  }

  @Test("Each edit starts with the selected rule and cancel leaves filters intact")
  func independentEdits() throws {
    var first = IgnoreRuleDraft(original: original[0])
    first.text = "^changed$"
    let second = IgnoreRuleDraft(original: original[1])
    #expect(first.id != second.id)
    #expect(second.text == "^number$")
    #expect(try second.replacement(in: original, kind: .regexp) == nil)
    #expect(try first.replacement(in: original, kind: .regexp) == ["^changed$", "^number$"])
  }

  @Test("Opening Add writes no placeholder; an empty value cannot be saved")
  func newRule() throws {
    var draft = IgnoreRuleDraft()
    #expect(draft.text.isEmpty)
    #expect(throws: IgnoreRuleDraft.Problem.empty) {
      try draft.replacement(in: original, kind: .pasteboardType)
    }
    draft.text = "Example Pasteboard Type"
    #expect(try draft.replacement(in: original, kind: .pasteboardType) == original + [draft.text])
  }

  @Test("Invalid regex cannot displace its working predecessor")
  func invalidPattern() {
    var draft = IgnoreRuleDraft(original: original[1])
    draft.text = "["
    #expect(throws: IgnoreRuleDraft.Problem.invalidPattern) {
      try draft.replacement(in: original, kind: .regexp)
    }
  }

  @Test("Pasteboard type is literal, and regex whitespace can be intentional")
  func literalInput() throws {
    var draft = IgnoreRuleDraft()
    draft.text = "["
    #expect(try draft.replacement(in: [], kind: .pasteboardType) == ["["])
    draft.text = " "
    #expect(try draft.replacement(in: [], kind: .regexp) == [" "])
  }

  @Test("Both adding and renaming into a duplicate are rejected")
  func duplicates() {
    var draft = IgnoreRuleDraft()
    draft.text = original[1]
    #expect(throws: IgnoreRuleDraft.Problem.duplicate) {
      try draft.replacement(in: original, kind: .regexp)
    }
    var edited = IgnoreRuleDraft(original: original[0])
    edited.text = original[1]
    #expect(throws: IgnoreRuleDraft.Problem.duplicate) {
      try edited.replacement(in: original, kind: .pasteboardType)
    }
  }

  @Test("Keep ordered rules and do not rewrite unrelated legacy duplicates")
  func legacyDuplicates() throws {
    let legacy = ["old", "other", "old", "other"]
    var edit = IgnoreRuleDraft(original: "old")
    #expect(try edit.replacement(in: legacy, kind: .regexp) == nil)
    edit.text = "new"
    #expect(try edit.replacement(in: legacy, kind: .regexp) == ["new", "other", "other"])
  }

  @Test("Pasteboard type trims surrounding whitespace and rejects blank input")
  func pasteboardTypeWhitespace() throws {
    var blank = IgnoreRuleDraft()
    blank.text = "   \t\n "
    #expect(throws: IgnoreRuleDraft.Problem.empty) {
      try blank.replacement(in: [], kind: .pasteboardType)
    }

    var padded = IgnoreRuleDraft()
    padded.text = "  com.example.secret  "
    #expect(padded.normalizedText(for: .pasteboardType) == "com.example.secret")
    #expect(try padded.replacement(in: [], kind: .pasteboardType) == ["com.example.secret"])

    #expect(throws: IgnoreRuleDraft.Problem.duplicate) {
      try padded.replacement(in: ["com.example.secret"], kind: .pasteboardType)
    }
  }

  @Test("A removed rule is not resurrected by a stale edit")
  func staleDraft() {
    var draft = IgnoreRuleDraft(original: "missing")
    draft.text = "new"
    #expect(throws: IgnoreRuleDraft.Problem.missingOriginal) {
      try draft.replacement(in: original, kind: .regexp)
    }
  }
}

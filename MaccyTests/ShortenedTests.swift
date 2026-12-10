import Testing
@testable import Maccy

@MainActor
struct ShortenedTests {
  @Test("Shortened returns at most max length")
  func shortenedReturnsAtMostMaxLength() {
    #expect("abcdef".shortened(to: 3) == "abc")
  }

  @Test("Shortened is a no-op within the limit", arguments: ["abc", ""])
  func shortenedNoOpWhenWithinLimit(input: String) {
    #expect(input.shortened(to: 3) == input)
  }

  @Test("Shortened with a large cap is a no-op")
  func shortenedLargeCapIsNoOp() {
    #expect("abcdefghij".shortened(to: 1_000) == "abcdefghij")
  }

  @Test("Shortened result never exceeds max length", arguments: 0...8)
  func shortenedResultNeverExceedsMaxLength(length: Int) {
    let input = "abcdef"
    let result = input.shortened(to: length)
    #expect(result.count <= length)
    #expect(result.count == min(length, input.count))
  }

  @Test("Preview byte limits preserve all supported line breaks", arguments: [
    "\n", "\r", "\r\n", "\u{0B}", "\u{0C}", "\u{85}", "\u{2028}", "\u{2029}"
  ])
  func previewLineBreaks(separator: String) {
    let prefix = "猫" + separator + "dog" + separator
    let sized = SizedString(prefix + "ab🚲cd", maxParagraphBytes: 3)
    #expect(sized.string == prefix + "ab")
    #expect(sized.byteCount == sized.string.utf8.count)
    #expect(sized.isTruncated)
    let exact = SizedString(prefix + "猫", maxParagraphBytes: 3)
    #expect(exact.string == prefix + "猫")
    #expect(!exact.isTruncated)
  }

  @Test("Truncated previews preserve leading UTF-8 BOM and matching byte counts")
  func previewWithByteOrderMark() {
    let preview = SizedString("\u{FEFF}abc", maxParagraphBytes: 4)
    #expect(preview.string == "\u{FEFF}a")
    #expect(preview.byteCount == 4)
    #expect(preview.byteCount == preview.string.utf8.count)
    #expect(preview.isTruncated)
  }

  @Test("Zero byte limit preserves leading line breaks and empty text")
  func zeroPreviewLimit() {
    #expect(SizedString("", maxParagraphBytes: 0).isTruncated == false)
    #expect(SizedString("\r\n🚲", maxParagraphBytes: -1).string == "\r\n")
  }
}

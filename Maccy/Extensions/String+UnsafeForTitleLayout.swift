import Darwin

extension String {
  // Unicode scalars that are known to hang CoreText's line truncation on
  // macOS 26. See https://github.com/p0deje/Maccy/issues/1520.
  //
  // U+FFFC OBJECT REPLACEMENT CHARACTER is the placeholder for an inline
  // attachment, so rich text with embedded images (chat messages with inline
  // emoticons, Notes, Mail) carries one per attachment in its plain text
  // flavor. Two or more of them next to non-Latin text send
  // __NSCoreTypesetterTruncateLine into an infinite loop when the text is
  // laid out with .lineLimit(1) and .truncationMode(.middle), pinning a core
  // at 100% CPU with no way to recover from inside the app.
  private static let unsafeTitleScalar: Unicode.Scalar = "\u{FFFC}"

  var containsScalarsUnsafeForTitleLayout: Bool {
    // Search the UTF-8 encoding of U+FFFC. Length-bounded matching also handles embedded NULs.
    utf8.withContiguousStorageIfAvailable { bytes in
      guard let start = bytes.baseAddress, bytes.count >= 3 else { return false }
      let end = start + bytes.count
      var cursor = start
      while end - cursor >= 3, let match = memchr(cursor, 0xEF, end - cursor - 2) {
        let candidate = UnsafeRawPointer(match).assumingMemoryBound(to: UInt8.self)
        if candidate[1] == 0xBF && candidate[2] == 0xBC { return true }
        cursor = candidate + 1
      }
      return false
    } ?? unicodeScalars.contains(Self.unsafeTitleScalar)
  }

  // Filtering happens per Unicode scalar rather than per Character on purpose.
  // U+FFFC followed by a combining mark forms a single grapheme cluster, so
  // comparing Characters would leave the unsafe scalar in place and the hang
  // would survive.
  func removingScalarsUnsafeForTitleLayout() -> String {
    guard containsScalarsUnsafeForTitleLayout else {
      return self
    }

    var scalars = String.UnicodeScalarView()
    for scalar in unicodeScalars where scalar != Self.unsafeTitleScalar {
      scalars.append(scalar)
    }

    return String(scalars)
  }
}

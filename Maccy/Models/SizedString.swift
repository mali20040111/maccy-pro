import Foundation

nonisolated struct SizedString: Sendable {
  let string: String
  let byteCount: Int
  let isTruncated: Bool

  init(_ string: String, maxParagraphBytes: Int = .max) {
    let limit = max(0, maxParagraphBytes)
    let length = string.utf8.count
    if length <= limit {
      self.string = string
      byteCount = length
      isTruncated = false
      return
    }

    var text = string
    let count = text.withUTF8 { bytes in
      Self.prefixLength(in: bytes, paragraphLimit: limit)
    }
    byteCount = count
    isTruncated = count < length
    self.string = isTruncated ? String(decoding: text.utf8.prefix(count), as: UTF8.self) : string
  }

  private static func prefixLength(in bytes: UnsafeBufferPointer<UInt8>, paragraphLimit: Int) -> Int {
    guard let start = bytes.baseAddress else { return 0 }
    var paragraphStart = 0
    // A newline in the latter half of the allowed window proves every paragraph
    // through that newline fits. This skips whole blocks of typical multiline text.
    while bytes.count - paragraphStart > paragraphLimit {
      let probe = paragraphStart + paragraphLimit / 2
      let length = paragraphLimit - paragraphLimit / 2 + 1
      guard let newline = memchr(start + probe, 0x0A, length) else { break }
      paragraphStart = UnsafeRawPointer(newline) - UnsafeRawPointer(start) + 1
    }
    if bytes.count - paragraphStart <= paragraphLimit { return bytes.count }

    var index = paragraphStart
    while index < bytes.count {
      switch bytes[index] {
      case 0x0A...0x0D: // LF, VT, FF, CR. Consecutive CR/LF also resets the paragraph.
        paragraphStart = index + 1
      case 0xC2 where index + 1 < bytes.count && bytes[index + 1] == 0x85: // U+0085 NEXT LINE
        index += 1
        paragraphStart = index + 1
      case 0xE2 where index + 2 < bytes.count && bytes[index + 1] == 0x80 && (0xA8...0xA9).contains(bytes[index + 2]):
        index += 2 // U+2028 LINE SEPARATOR or U+2029 PARAGRAPH SEPARATOR
        paragraphStart = index + 1
      default:
        if index - paragraphStart == paragraphLimit {
          // The input is valid UTF-8. Back up to a scalar boundary before truncating.
          while bytes[index] & 0xC0 == 0x80 { index -= 1 }
          return index
        }
      }
      index += 1
    }
    return index
  }
}

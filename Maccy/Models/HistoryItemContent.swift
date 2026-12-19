import AppKit.NSPasteboard
import CryptoKit
import Foundation
import SwiftData

@Model
class HistoryItemContent {
  private(set) var type: String = ""
  private(set) var value: Data?
  // Local only, never a pasteboard flavor. Raw TIFF: cheap 16-byte lookup hint.
  // PNG made by Maccy: same hint followed by the full SHA-256 of its source TIFF.
  private var tiffIdentity: Data?
  @Transient private var legacyRawHint: Data?
  @Transient private var rawDigest: Data?

  var convertedTIFFSource: Data? {
    get { type == NSPasteboard.PasteboardType.png.rawValue ? tiffIdentity : nil }
    set {
      if type == NSPasteboard.PasteboardType.png.rawValue { tiffIdentity = newValue }
    }
  }
  // File URLs share one pasteboard type, and SwiftData relationships are unordered.
  var pasteboardIndex: Int?

  @Relationship
  var item: HistoryItem?

  init(type: String, value: Data? = nil, pasteboardIndex: Int? = nil, convertedTIFFSource: Data? = nil) {
    self.type = type
    self.value = value
    self.pasteboardIndex = pasteboardIndex
    self.tiffIdentity = Self.identity(for: type, data: value, convertedSource: convertedTIFFSource)
  }

  func replacePayload(type: String, value: Data?, convertedTIFFSource: Data? = nil) {
    self.type = type
    self.value = value
    self.tiffIdentity = Self.identity(for: type, data: value, convertedSource: convertedTIFFSource)
    legacyRawHint = nil
    rawDigest = nil
  }

  private static func identity(for type: String, data: Data?, convertedSource: Data?) -> Data? {
    if type == NSPasteboard.PasteboardType.tiff.rawValue {
      return data.map(TIFFSourceIdentity.hint)
    }
    return type == NSPasteboard.PasteboardType.png.rawValue ? convertedSource : nil
  }

  func matches(_ other: HistoryItemContent) -> Bool {
    if type == other.type {
      // Source metadata must not split byte-identical stored PNGs from different encoders/sources.
      // Only raw TIFF hints can rule out equality here; the actual bytes still decide.
      if type == NSPasteboard.PasteboardType.tiff.rawValue,
         let lhs = tiffIdentity, let rhs = other.tiffIdentity, lhs != rhs { return false }
      return value?.count == other.value?.count && value == other.value
    }

    if type == NSPasteboard.PasteboardType.png.rawValue, let source = convertedTIFFSource {
      return other.isOriginalTIFF(for: source)
    }
    if other.type == NSPasteboard.PasteboardType.png.rawValue, let source = other.convertedTIFFSource {
      return isOriginalTIFF(for: source)
    }
    return false
  }

  private func isOriginalTIFF(for source: Data) -> Bool {
    guard type == NSPasteboard.PasteboardType.tiff.rawValue, source.count == 48 else { return false }
    // Normal rows can reject the match without faulting their (possibly large) SwiftData blob.
    if tiffIdentity == nil && legacyRawHint == nil, let value { legacyRawHint = TIFFSourceIdentity.hint(value) }
    guard (tiffIdentity ?? legacyRawHint) == source.prefix(16), let value else { return false }
    // Only a plausible cross-format match needs one full byte scan, not an image decode.
    if rawDigest == nil { rawDigest = Data(SHA256.hash(data: value)) }
    return rawDigest == source.suffix(32)
  }
}

// Stable local identity, independent of an image encoder and of the process. Length and a
// short sampled tag reject unrelated buffers cheaply; only the full SHA-256 decides equality.
nonisolated enum TIFFSourceIdentity {
  static func make(_ bytes: Data) -> Data {
    hint(bytes) + Data(SHA256.hash(data: bytes))
  }

  static func hint(_ bytes: Data) -> Data {
    let length = withUnsafeBytes(of: UInt64(bytes.count).bigEndian) { Data($0) }
    let width = min(64, bytes.count)
    let last = bytes.count - width
    var samples = Data(capacity: 3 * width)
    for offset in [0, last / 2, last] {
      let index = bytes.startIndex + offset
      samples.append(bytes[index..<(index + width)])
    }
    return length + Data(SHA256.hash(data: samples).prefix(8))
  }
}

import AppKit
import SwiftHEXColors

class ColorImage {
  private static let cache: NSCache<NSString, NSImage> = {
    let cache = NSCache<NSString, NSImage>()
    cache.countLimit = 256
    return cache
  }()

  private static func parseColor(_ colorHex: String) -> NSColor? {
    // Reject obvious non-hex strings in O(1) before invoking SwiftHEXColors.
    let utf8Count = colorHex.utf8.count
    guard utf8Count >= 3, utf8Count <= 9 else { return nil }
    var start = colorHex.startIndex
    if colorHex[start] == "#" {
      start = colorHex.index(after: start)
    }
    let hexLen = colorHex.distance(from: start, to: colorHex.endIndex)
    guard hexLen == 3 || hexLen == 4 || hexLen == 6 || hexLen == 8 else { return nil }
    guard colorHex[start...].allSatisfy(\.isHexDigit) else { return nil }
    return NSColor(hexString: colorHex)
  }

  static func isHexColor(_ colorHex: String) -> Bool {
    parseColor(colorHex) != nil
  }

  static func from(_ colorHex: String) -> NSImage? {
    let key = colorHex as NSString
    if let cached = cache.object(forKey: key) {
      return cached
    }

    guard let color = parseColor(colorHex) else {
      return nil
    }

    let size = NSSize(width: 12, height: 12)
    let image = NSImage(size: size, flipped: false) { rect in
      color.drawSwatch(in: rect)
      return true
    }
    cache.setObject(image, forKey: key)
    return image
  }
}

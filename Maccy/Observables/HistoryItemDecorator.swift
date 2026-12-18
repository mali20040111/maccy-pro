import AppKit.NSWorkspace
import Defaults
import Foundation
import Observation
import Sauce

@Observable
class HistoryItemDecorator: Identifiable, Hashable, HasVisibility {
  private static let previewMaxParagraphSize = 10_000

  static func == (lhs: HistoryItemDecorator, rhs: HistoryItemDecorator) -> Bool {
    lhs.id == rhs.id
  }

  static var previewImageSize: NSSize { NSScreen.forPopup?.visibleFrame.size ?? NSSize(width: 2048, height: 1536) }
  static var thumbnailImageSize: NSSize { NSSize(width: 340, height: CGFloat(Defaults[.imageMaxHeight])) }

  let id = UUID()

  var title: String = "" {
    didSet {
      guard title != oldValue else { return }
      attributedTitle = nil
      invalidateTitleDerivedCaches()
    }
  }
  var attributedTitle: AttributedString?

  var isVisible: Bool = true
  var selectionIndex: Int = -1
  var isSelected: Bool { selectionIndex != -1 }
  var shortcuts: [KeyShortcut] = []

  var application: String? {
    if item.universalClipboard {
      return "iCloud"
    }
    return applicationImage.appName
  }

  // MARK: - Cached metadata (avoids decoding images/URLs/RTF/HTML on every render frame)

  @ObservationIgnored private var _hasImage: Bool?
  @ObservationIgnored private var _fileURLs: [URL]?
  @ObservationIgnored private var _hasPlainText: Bool?
  @ObservationIgnored private var _hasRichText: Bool?
  @ObservationIgnored private var _isColor: Bool?
  @ObservationIgnored private var _isLink: Bool?
  @ObservationIgnored private var _previewText: SizedString?
  @ObservationIgnored private var _previewTextStatistics: PreviewTextStatistics?
  @ObservationIgnored private var _resolvedPreviewTextStatistics = false
  @ObservationIgnored private var _displayTitle: String?

  var hasImage: Bool {
    if let cached = _hasImage { return cached }
    let value = item.hasImage
    _hasImage = value
    return value
  }

  var fileURLs: [URL] {
    if let cached = _fileURLs { return cached }
    let value = item.fileURLs
    _fileURLs = value
    return value
  }

  var hasFileURLs: Bool { !fileURLs.isEmpty }

  var hasPlainText: Bool {
    if let cached = _hasPlainText { return cached }
    let value = item.hasPlainText
    _hasPlainText = value
    return value
  }

  var hasRichText: Bool {
    if let cached = _hasRichText { return cached }
    let value = item.hasRichText
    _hasRichText = value
    return value
  }

  var isColor: Bool {
    if let cached = _isColor { return cached }
    let value = !hasImage && !hasFileURLs && ColorImage.isHexColor(title)
    _isColor = value
    return value
  }

  var colorSwatchImage: NSImage? {
    isColor ? ColorImage.from(title) : nil
  }

  var isLink: Bool {
    if let cached = _isLink { return cached }
    let value: Bool
    if hasImage || hasFileURLs {
      value = false
    } else {
      let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
      let candidate = trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://")
        ? previewText.string.trimmingCharacters(in: .whitespacesAndNewlines)
        : trimmed
      if !candidate.isEmpty,
         !candidate.contains(where: \.isWhitespace),
         let url = URL(string: candidate),
         let scheme = url.scheme?.lowercased(),
         (scheme == "http" || scheme == "https"),
         url.host != nil {
        value = true
      } else {
        value = false
      }
    }
    _isLink = value
    return value
  }

  var contentTypeLabel: String {
    if hasImage { return String(localized: "Image") }
    if hasFileURLs { return String(localized: "File") }
    if isColor { return String(localized: "Color") }
    if isLink { return String(localized: "Link") }
    return String(localized: "Text")
  }

  var contentTypeSymbol: String {
    if hasImage { return "photo" }
    if hasFileURLs { return "doc" }
    if isColor { return "paintpalette" }
    if isLink { return "link" }
    return "doc.text"
  }

  var displayTitle: String {
    if let cached = _displayTitle { return cached }
    let value: String
    if hasImage {
      if let pixelSize = item.imagePixelSize {
        value = String(localized: "Image (\(Int(pixelSize.width))×\(Int(pixelSize.height)))")
      } else {
        value = String(localized: "Image")
      }
    } else if let firstURL = fileURLs.first {
      let count = fileURLs.count
      value = count > 1 ? "\(firstURL.lastPathComponent) (+\(count - 1))" : firstURL.lastPathComponent
    } else {
      value = title
    }
    _displayTitle = value
    return value
  }

  var previewText: SizedString {
    if let cached = _previewText { return cached }
    let value = SizedString(item.previewableText, maxParagraphBytes: Self.previewMaxParagraphSize)
    _previewText = value
    return value
  }

  var previewTextStatistics: PreviewTextStatistics? {
    if _resolvedPreviewTextStatistics { return _previewTextStatistics }
    _resolvedPreviewTextStatistics = true
    _previewTextStatistics = PreviewTextStatistics(previewText)
    return _previewTextStatistics
  }

  func matches(filter: HistoryFilter) -> Bool {
    switch filter {
    case .all: return true
    case .images: return hasImage
    case .text: return !hasImage && !hasFileURLs
    case .links: return isLink
    case .files: return hasFileURLs && !hasImage
    case .colors: return isColor
    }
  }

  var previewImageGenerationTask: Task<(), Error>?
  var thumbnailImageGenerationTask: Task<(), Error>?
  var previewImage: NSImage?
  var thumbnailImage: NSImage?
  var applicationImage: ApplicationImage

  @ObservationIgnored
  private(set) lazy var imageSize: String? = item.imageData.map {
    ByteCountFormatter.string(fromByteCount: Int64($0.count), countStyle: .file)
  }

  // 10k characters seems to be more than enough on large displays
  var text: String { previewText.string.shortened(to: 10_000) }

  var isPinned: Bool { item.pin != nil }
  var isUnpinned: Bool { item.pin == nil }

  func hash(into hasher: inout Hasher) {
    hasher.combine(id)
  }

  private(set) var item: HistoryItem

  var multiSelectionIndex: Int? {
    guard selectionIndex >= 0, AppState.shared.navigator.isMultiSelectInProgress else {
      return nil
    }
    return selectionIndex
  }

  // Describe the complete item independently of its potentially truncated visual content.
  var accessibilityLabel: String {
    var parts: [String] = []
    if hasImage, let size = item.imagePixelSize {
      parts.append(
        String(
          format: NSLocalizedString("history_item_image_accessibility_label_no_app", comment: ""),
          Int(size.width),
          Int(size.height)
        )
      )
    } else {
      parts.append(title)
    }
    if let application {
      parts.append(application)
    }
    if isPinned {
      parts.append(NSLocalizedString("history_item_pinned_accessibility_value", comment: ""))
    }
    if let index = multiSelectionIndex {
      parts.append(
        String(
          format: NSLocalizedString("history_item_selected_accessibility_value", comment: ""),
          index + 1,
          AppState.shared.navigator.selection.count
        )
      )
    }
    return parts.joined(separator: ", ")
  }

  init(_ item: HistoryItem, shortcuts: [KeyShortcut] = []) {
    self.item = item
    self.shortcuts = shortcuts
    self.title = item.title
    self.applicationImage = ApplicationImageCache.shared.getImage(item: item)

    synchronizeItemPin()
    synchronizeItemTitle()
  }

  func refreshAfterEdit() {
    _hasImage = nil
    _fileURLs = nil
    _hasPlainText = nil
    _hasRichText = nil
    _previewText = nil
    _previewTextStatistics = nil
    _resolvedPreviewTextStatistics = false
    attributedTitle = nil
    invalidateTitleDerivedCaches()
    title = item.title
  }

  private func invalidateTitleDerivedCaches() {
    _isColor = nil
    _isLink = nil
    _displayTitle = nil
  }

  @MainActor
  func ensureThumbnailImage() {
    guard hasImage, thumbnailImage == nil, thumbnailImageGenerationTask == nil else { return }
    guard let data = item.imageData else { return }
    let targetSize = Self.thumbnailImageSize
    let scale = NSScreen.main?.backingScaleFactor ?? 2

    thumbnailImageGenerationTask = Task { [weak self] in
      let generated = await Task.detached(priority: .userInitiated) {
        NSImage.downsampledCGImage(from: data, to: targetSize, scale: scale)
      }.value
      guard !Task.isCancelled, let self else { return }
      if let generated {
        self.thumbnailImage = NSImage(cgImage: generated.cgImage, size: generated.pointSize)
      } else {
        self.thumbnailImage = NSImage(data: data)?.resized(to: targetSize)
      }
      self.thumbnailImageGenerationTask = nil
    }
  }

  @MainActor
  func ensurePreviewImage() {
    guard hasImage, previewImage == nil, previewImageGenerationTask == nil else { return }
    guard let data = item.imageData else { return }
    let targetSize = Self.previewImageSize
    let scale = NSScreen.main?.backingScaleFactor ?? 2

    previewImageGenerationTask = Task { [weak self] in
      let generated = await Task.detached(priority: .userInitiated) {
        NSImage.downsampledCGImage(from: data, to: targetSize, scale: scale)
      }.value
      guard !Task.isCancelled, let self else { return }
      if let generated {
        self.previewImage = NSImage(cgImage: generated.cgImage, size: generated.pointSize)
      } else {
        self.previewImage = NSImage(data: data)?.resized(to: targetSize)
      }
      self.previewImageGenerationTask = nil
    }
  }

  @MainActor
  func asyncGetPreviewImage() async -> NSImage? {
    if let image = previewImage {
      return image
    }
    ensurePreviewImage()
    _ = await previewImageGenerationTask?.result
    return previewImage
  }

  @MainActor
  func releasePreviewImageCache() {
    previewImageGenerationTask?.cancel()
    previewImageGenerationTask = nil
    previewImage?.recache()
    previewImage = nil
    item.clearDecodedImageCache()
  }

  @MainActor
  func cleanupImages() {
    thumbnailImageGenerationTask?.cancel()
    previewImageGenerationTask?.cancel()
    thumbnailImageGenerationTask = nil
    previewImageGenerationTask = nil
    thumbnailImage?.recache()
    previewImage?.recache()
    thumbnailImage = nil
    previewImage = nil
    item.cancelOCR()
    item.clearDecodedImageCache()
  }

  func highlight(_ query: String, _ ranges: [Range<String.Index>]) {
    guard !query.isEmpty, !title.isEmpty else {
      if attributedTitle != nil {
        attributedTitle = nil
      }
      return
    }

    let maxLength = 500
    let prefixEnd = title.index(title.startIndex, offsetBy: maxLength, limitedBy: title.endIndex) ?? title.endIndex
    let firstMatch = ranges.map(\.lowerBound).min()

    let windowStart: String.Index
    let windowEnd: String.Index
    let prefixEllipsis: String

    if let firstMatch, firstMatch >= prefixEnd {
      // Shift the display window around matches past the 500-character prefix so the hit stays visible.
      windowStart = title.index(firstMatch, offsetBy: -40, limitedBy: title.startIndex) ?? title.startIndex
      windowEnd = title.index(windowStart, offsetBy: maxLength, limitedBy: title.endIndex) ?? title.endIndex
      prefixEllipsis = windowStart > title.startIndex ? "…" : ""
    } else {
      windowStart = title.startIndex
      windowEnd = prefixEnd
      prefixEllipsis = ""
    }

    let slice = String(title[windowStart..<windowEnd])
    let displayText = prefixEllipsis + slice
    var attributedString = AttributedString(displayText)
    let ellipsisOffset = prefixEllipsis.utf8.count
    let windowStartUTF8 = title.utf8.distance(from: title.startIndex, to: windowStart)
    let windowLengthUTF8 = slice.utf8.count

    for range in ranges {
      let rawStart = title.utf8.distance(from: title.startIndex, to: range.lowerBound)
      let rawEnd = title.utf8.distance(from: title.startIndex, to: range.upperBound)
      let clampedStart = max(rawStart, windowStartUTF8)
      let clampedEnd = min(rawEnd, windowStartUTF8 + windowLengthUTF8)
      guard clampedStart < clampedEnd else { continue }

      let targetStartUTF8 = ellipsisOffset + (clampedStart - windowStartUTF8)
      let targetEndUTF8 = ellipsisOffset + (clampedEnd - windowStartUTF8)
      guard let stringLower = displayText.utf8.index(displayText.startIndex, offsetBy: targetStartUTF8, limitedBy: displayText.endIndex),
            let stringUpper = displayText.utf8.index(displayText.startIndex, offsetBy: targetEndUTF8, limitedBy: displayText.endIndex),
            let lowerBound = AttributedString.Index(stringLower, within: attributedString),
            let upperBound = AttributedString.Index(stringUpper, within: attributedString) else {
        continue
      }

      switch Defaults[.highlightMatch] {
      case .bold:
        attributedString[lowerBound..<upperBound].font = .bold(.body)()
      case .italic:
        attributedString[lowerBound..<upperBound].font = .italic(.body)()
      case .underline:
        attributedString[lowerBound..<upperBound].underlineStyle = .single
      default:
        attributedString[lowerBound..<upperBound].backgroundColor = .findHighlightColor
        attributedString[lowerBound..<upperBound].foregroundColor = .black
      }
    }

    attributedTitle = attributedString
  }

  private func synchronizeItemPin() {
    _ = withObservationTracking {
      item.pin
    } onChange: { [weak self] in
      DispatchQueue.main.async {
        guard let self else { return }
        if let pin = self.item.pin {
          self.shortcuts = KeyShortcut.create(character: pin)
        }
        self.synchronizeItemPin()
      }
    }
  }

  private func synchronizeItemTitle() {
    _ = withObservationTracking {
      item.title
    } onChange: { [weak self] in
      DispatchQueue.main.async {
        guard let self else { return }
        self.title = self.item.title
        self.synchronizeItemTitle()
      }
    }
  }
}

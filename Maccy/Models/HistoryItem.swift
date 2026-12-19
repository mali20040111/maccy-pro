import AppKit
import Defaults
import Sauce
import SwiftData
import Vision

@Model
class HistoryItem {
  @MainActor
  static var supportedPins: Set<String> {
    // "a" reserved for select all
    // "c" reserved for copy current item
    // "p" reserved for cycle filter
    // "q" reserved for quit
    // "v" reserved for paste
    // "w" reserved for close window
    // "z" reserved for undo/redo
    // "," reserved for preferences
    // "`" reserved for cycling through windows
    var keys = Set([
      "b", "d", "e", "f", "g", "h", "i", "j", "k", "l",
      "m", "n", "o", "r", "s", "t", "u", "x", "y",
      "[", "]", ";", "'", ".", "/", "-", "=", "\\"
    ])

    if let deleteKey = KeyChord.deleteKey,
       let character = Sauce.shared.character(for: Int(deleteKey.QWERTYKeyCode), modifiers: .cocoa([])) {
      keys.remove(character)
    }

    if let pinKey = KeyChord.pinKey,
       let character = Sauce.shared.character(for: Int(pinKey.QWERTYKeyCode), modifiers: .cocoa([])) {
      keys.remove(character)
    }
    if let previewKey = KeyChord.previewKey,
       let character = Sauce.shared.character(for: Int(previewKey.QWERTYKeyCode), modifiers: .cocoa([])) {
      keys.remove(character)
    }

    return keys
  }

  // Letters first, then symbols.
  static func sortedPins(_ pins: some Sequence<String>) -> [String] {
    pins.sorted { lhs, rhs in
      let lhsIsLetter = lhs.first?.isLetter ?? false
      let rhsIsLetter = rhs.first?.isLetter ?? false
      return lhsIsLetter == rhsIsLetter ? lhs < rhs : lhsIsLetter
    }
  }

  @MainActor
  static var availablePins: [String] {
    History.shared.availablePins
  }

  private static let transientTypes: Set<String> = [
    NSPasteboard.PasteboardType.modified.rawValue,
    NSPasteboard.PasteboardType.fromMaccy.rawValue,
    NSPasteboard.PasteboardType.linkPresentationMetadata.rawValue,
    NSPasteboard.PasteboardType.customWebKitPasteboardData.rawValue,
    NSPasteboard.PasteboardType.source.rawValue,
    NSPasteboard.PasteboardType.customChromiumWebData.rawValue,
    NSPasteboard.PasteboardType.chromiumSourceUrl.rawValue,
    NSPasteboard.PasteboardType.chromiumSourceToken.rawValue,
    NSPasteboard.PasteboardType.notesRichText.rawValue
  ]
  private static let imageTypes: [NSPasteboard.PasteboardType] = StorageType.images.types
  private static let imageTypeRawValues: Set<String> = Set(StorageType.images.types.map(\.rawValue))

  var application: String?
  var firstCopiedAt: Date = Date.now
  var lastCopiedAt: Date = Date.now
  var numberOfCopies: Int = 1
  var pin: String?
  var title = ""

  @Relationship(deleteRule: .cascade, inverse: \HistoryItemContent.item)
  var contents: [HistoryItemContent] = []

  @Transient private var cachedDecodedImage: NSImage?
  @Transient private var cachedPixelSize: NSSize?
  @Transient private var resolvedPixelSize = false
  @Transient private var cachedPNGData: Data?
  @Transient private var ocrTask: Task<Void, Never>?

  init(contents: [HistoryItemContent] = []) {
    self.firstCopiedAt = firstCopiedAt
    self.lastCopiedAt = lastCopiedAt
    self.contents = contents
  }

  func supersedes(_ item: HistoryItem) -> Bool {
    // A group of file URLs is an ordered selection; a subset, different count, or reordering is distinct.
    if fileURLContents.map(\.value) != item.fileURLContents.map(\.value) {
      return false
    }
    for content in item.contents where !Self.transientTypes.contains(content.type) {
      if !contents.contains(where: { $0.matches(content) }) { return false }
    }
    return true
  }

  // A legacy/native PNG or one converted from a different TIFF may have matched
  // byte-for-byte before the incoming copy was discarded. Preserve every distinct
  // source TIFF proven by an actual conversion to those exact bytes.
  func retainConvertedTIFFSources(from incoming: HistoryItem) {
    for content in incoming.contents where content.convertedTIFFSource != nil {
      if let existing = contents.first(where: {
        $0.type == NSPasteboard.PasteboardType.png.rawValue && $0.matches(content)
      }) {
        existing.mergeConvertedTIFFSources(from: content.convertedTIFFSource)
      }
    }
  }

  @MainActor
  func generateTitle() -> String {
    generateTitle(recognize: Self.recognizeText)
  }

  @MainActor
  func generateTitle(recognize: @escaping @Sendable (Data?, URL?) async -> String?) -> String {
    let pasteboardImageData = contentData(Self.imageTypes)
    let universalClipboardImageURL = universalClipboardImage ? fileURLs.first : nil
    guard pasteboardImageData == nil && universalClipboardImageURL == nil else {
      ocrTask?.cancel()
      ocrTask = Task { [weak self] in
        guard !Task.isCancelled else { return }
        let recognizedText = await recognize(pasteboardImageData, universalClipboardImageURL)
        // A superseded task must not clear the handle of its replacement.
        guard !Task.isCancelled, let self else { return }
        if let recognizedText { self.title = recognizedText }
        self.ocrTask = nil
      }
      return ""
    }

    // 1k characters is trade-off for performance
    var title = previewableText
      .shortened(to: 1_000)
      .removingScalarsUnsafeForTitleLayout()

    if Defaults[.showSpecialSymbols] {
      if let range = title.range(of: "^ +", options: .regularExpression) {
        title = title.replacingOccurrences(of: " ", with: "·", range: range)
      }
      if let range = title.range(of: " +$", options: .regularExpression) {
        title = title.replacingOccurrences(of: " ", with: "·", range: range)
      }
      title = title
        .replacingOccurrences(of: "\n", with: "⏎")
        .replacingOccurrences(of: "\t", with: "⇥")
    } else {
      title = title.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    return title
  }

  var previewableText: String {
    if !fileURLs.isEmpty {
      fileURLs
        .compactMap { $0.absoluteString.removingPercentEncoding }
        .joined(separator: "\n")
    } else if let text = text, !text.isEmpty {
      text
    } else if let rtf = rtf, !rtf.string.isEmpty {
      rtf.string
    } else if let html = html, !html.string.isEmpty {
      html.string
    } else {
      title
    }
  }

  var fileURLs: [URL] {
    guard !universalClipboardText else {
      return []
    }

    return fileURLContents.compactMap { content in
      content.value.flatMap { URL(dataRepresentation: $0, relativeTo: nil, isAbsolute: true) }
    }
  }

  var fileURLContents: [HistoryItemContent] {
    contents.lazy
      .filter { $0.type == NSPasteboard.PasteboardType.fileURL.rawValue && $0.value != nil }
      .enumerated()
      .sorted { ($0.element.pasteboardIndex ?? $0.offset) < ($1.element.pasteboardIndex ?? $1.offset) }
      .map(\.element)
  }

  var htmlData: Data? { contentData([.html]) }
  var html: NSAttributedString? {
    guard let data = htmlData else {
      return nil
    }

    return NSAttributedString(html: data, documentAttributes: nil)
  }

  var hasPlainText: Bool { contentData([.string]) != nil }
  var hasRichText: Bool { contentData([.rtf, .html]) != nil }

  var hasImage: Bool {
    imageContent != nil || universalClipboardImage
  }

  // Keep the file extension paired with the same representation as the exported bytes.
  private var imageContent: HistoryItemContent? {
    contents.first { Self.imageTypeRawValues.contains($0.type) && $0.value != nil }
  }

  var imageFileExtension: String {
    guard let content = imageContent else { return universalClipboardImage ? "jpg" : "tiff" }
    switch NSPasteboard.PasteboardType(content.type) {
    case .png: return "png"
    case .jpeg: return "jpg"
    case .heic: return "heic"
    default: return "tiff"
    }
  }

  var imageData: Data? {
    var data = imageContent?.value
    if data == nil, universalClipboardImage, let url = fileURLs.first {
      data = try? Data(contentsOf: url)
    }

    return data
  }

  /// Pixel dimensions read from image header only (no full bitmap decode).
  var imagePixelSize: NSSize? {
    if resolvedPixelSize {
      return cachedPixelSize
    }
    resolvedPixelSize = true
    if let img = cachedDecodedImage {
      cachedPixelSize = img.pixelSize
    } else if let data = imageData {
      cachedPixelSize = NSImage.pixelSize(from: data) ?? NSImage(data: data)?.pixelSize
    }
    return cachedPixelSize
  }

  /// Cached PNG bytes for Electron/Chromium paste compatibility.
  var pngDataForPasteboard: Data? {
    if let existing = contentData([.png]) {
      return existing
    }
    if let cached = cachedPNGData {
      return cached
    }
    guard let data = imageData else { return nil }
    let encoded = NSImage.pngData(from: data) ?? {
      guard let image = NSImage(data: data),
            let tiff = image.tiffRepresentation,
            let bitmap = NSBitmapImageRep(data: tiff) else { return nil }
      return bitmap.representation(using: .png, properties: [:])
    }()
    cachedPNGData = encoded
    return encoded
  }

  var image: NSImage? {
    if let img = cachedDecodedImage {
      return img
    }
    guard let data = imageData else {
      return nil
    }

    cachedDecodedImage = NSImage(data: data)
    return cachedDecodedImage
  }

  var rtfData: Data? { contentData([.rtf]) }
  var rtf: NSAttributedString? {
    guard let data = rtfData else {
      return nil
    }

    return NSAttributedString(rtf: data, documentAttributes: nil)
  }

  func clearDecodedImageCache() {
    cachedDecodedImage?.recache()
    cachedDecodedImage = nil
    cachedPNGData = nil
  }

  @MainActor
  func cancelOCR() {
    ocrTask?.cancel()
    ocrTask = nil
  }

  var text: String? {
    guard let data = contentData([.string]) else {
      return nil
    }

    return String(data: data, encoding: .utf8)
  }

  var modified: Int? {
    guard let data = contentData([.modified]),
          let modified = String(data: data, encoding: .utf8) else {
      return nil
    }

    return Int(modified)
  }

  var fromMaccy: Bool { contentData([.fromMaccy]) != nil }
  var universalClipboard: Bool { contentData([.universalClipboard]) != nil }

  private var universalClipboardImage: Bool { universalClipboard && fileURLs.first?.pathExtension == "jpeg" }
  private var universalClipboardText: Bool {
    universalClipboard && contentData([.html, .tiff, .png, .jpeg, .rtf, .string, .heic]) != nil
  }

  private func contentData(_ types: [NSPasteboard.PasteboardType]) -> Data? {
    let content = contents.first(where: { content in
      return types.contains(NSPasteboard.PasteboardType(content.type))
    })

    return content?.value
  }

  nonisolated private static let textRecognitionQueue = DispatchQueue(
    label: "org.p0deje.Maccy.textRecognition",
    qos: .utility
  )

  /// Runs OCR on a dedicated queue so the blocking Vision call never occupies
  /// a thread of Swift's cooperative pool or the main thread.
  nonisolated private static func recognizeText(imageData: Data?, fileURL: URL?) async -> String? {
    await withCheckedContinuation { continuation in
      textRecognitionQueue.async {
        continuation.resume(returning: performTextRecognition(imageData: imageData, fileURL: fileURL))
      }
    }
  }

  nonisolated private static func performTextRecognition(imageData: Data?, fileURL: URL?) -> String? {
    guard let data = imageData ?? fileURL.flatMap({ try? Data(contentsOf: $0) }) else {
      return nil
    }

    let requestHandler = VNImageRequestHandler(data: data)
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    request.automaticallyDetectsLanguage = true

    do {
      try requestHandler.perform([request])
    } catch {
      print("Unable to perform the request: \(error).")
      return nil
    }

    guard let observations = request.results else {
      return nil
    }

    return observations
      .compactMap { $0.topCandidates(1).first?.string }
      .joined(separator: "\n")
  }
}

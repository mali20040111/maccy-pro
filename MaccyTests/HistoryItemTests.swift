import AppKit
import SwiftData
import Testing
import Defaults
@testable import Maccy

private final class BundleToken {}

private func textImage(_ text: String) -> NSImage {
  let string = NSAttributedString(string: text, attributes: [
    .font: NSFont.boldSystemFont(ofSize: 48),
    .foregroundColor: NSColor.black
  ])
  let size = NSSize(width: string.size().width + 40, height: string.size().height + 40)
  return NSImage(size: size, flipped: false) { rect in
    NSColor.white.setFill()
    rect.fill()
    string.draw(at: NSPoint(x: 20, y: 20))
    return true
  }
}

private let stringTitleCases: [(input: String, title: String)] = [
  ("foo", "foo"),
  ("   foo bar   ", "···foo bar···"),
  ("\nfoo\nbar\n", "⏎foo⏎bar⏎"),
  ("\tfoo\tbar\t", "⇥foo⇥bar⇥")
]

private let objectReplacementTitleCases: [(input: String, title: String)] = [
  ("\u{FFFC}foo\u{FFFC}bar\u{FFFC}", "foobar"),
  ("\u{FFFC}\u{FFFC}", "")
]

extension SharedStateTests {
  @MainActor
  final class HistoryItemTests {
    let savedShowSpecialSymbols = Defaults[.showSpecialSymbols]

    init() {
      Defaults[.showSpecialSymbols] = true
    }

    deinit {
      Defaults[.showSpecialSymbols] = savedShowSpecialSymbols
    }

    @Test("Sorted pins place letters before symbols")
    func sortedPinsPlacesLettersBeforeSymbols() {
      #expect(
        HistoryItem.sortedPins(["/", "c", "[", "b", "-", "\\", "y"]) ==
        ["b", "c", "y", "-", "/", "[", "\\"]
      )
    }

    @Test("Title for string", arguments: stringTitleCases)
    func titleForString(input: String, title: String) {
      #expect(historyItem(input).title == title)
    }

    // U+FFFC arrives from rich text with inline attachments and hangs CoreText
    // on macOS 26. See https://github.com/p0deje/Maccy/issues/1520.
    @Test("Title without object replacement characters", arguments: objectReplacementTitleCases)
    func titleWithObjectReplacementCharacters(input: String, title: String) {
      #expect(historyItem(input).title == title)
    }

    @Test("Title for RTF")
    func titleWithRTF() {
      let rtf = NSAttributedString(string: "foo").rtf(
        from: NSRange(0...2),
        documentAttributes: [:]
      )
      #expect(historyItem(rtf, .rtf).title == "foo")
    }

    @Test("Title for HTML")
    func titleWithHTML() {
      let html = "<a href='#'>foo</a>".data(using: .utf8)
      #expect(historyItem(html, .html).title == "foo")
    }

    @Test("Image has an empty title")
    func image() throws {
      let image = try #require(NSImage(named: "NSBluetoothTemplate"))
      #expect(historyItem(image).title == "")
    }

    @Test("Image title becomes the recognized text")
    func imageTitleBecomesRecognizedText() async throws {
      let item = historyItem(textImage("Hello Maccy"))
      let deadline = ContinuousClock.now + .seconds(10)
      while item.title.isEmpty && ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(100))
      }
      #expect(item.title == "Hello Maccy")
    }

    @Test("Title for file", arguments: ["/tmp/foo.bar", "/tmp/产品培训/产品培训.txt"])
    func file(path: String) {
      let url = URL(fileURLWithPath: path)
      #expect(historyItem(url).title == "file://\(path)")
    }

    @Test("Text from Universal Clipboard")
    func textFromUniversalClipboard() {
      let url = URL(fileURLWithPath: "/tmp/foo.bar")
      let fileURLContent = HistoryItemContent(
        type: NSPasteboard.PasteboardType.fileURL.rawValue,
        value: url.dataRepresentation
      )
      let textContent = HistoryItemContent(
        type: NSPasteboard.PasteboardType.string.rawValue,
        value: url.lastPathComponent.data(using: .utf8)
      )
      let universalClipboardContent = HistoryItemContent(
        type: NSPasteboard.PasteboardType.universalClipboard.rawValue,
        value: "".data(using: .utf8)
      )
      let item = HistoryItem()
      Storage.shared.context.insert(item)
      item.contents = [fileURLContent, textContent, universalClipboardContent]
      item.title = item.generateTitle()
      #expect(item.title == "foo.bar")
    }

    @Test("Image from Universal Clipboard")
    func imageFromUniversalClipboard() throws {
      let url = try #require(Bundle(for: BundleToken.self).url(forResource: "guy", withExtension: "jpeg"))
      let fileURLContent = HistoryItemContent(
        type: NSPasteboard.PasteboardType.fileURL.rawValue,
        value: url.dataRepresentation
      )
      let universalClipboardContent = HistoryItemContent(
        type: NSPasteboard.PasteboardType.universalClipboard.rawValue,
        value: "".data(using: .utf8)
      )
      let item = HistoryItem()
      Storage.shared.context.insert(item)
      item.contents = [fileURLContent, universalClipboardContent]
      let image = try #require(item.image)
      let expected = try #require(NSImage(data: try Data(contentsOf: url)))
      #expect(image.tiffRepresentation == expected.tiffRepresentation)
    }

    @Test("File from Universal Clipboard")
    func fileFromUniversalClipboard() {
      let url = URL(fileURLWithPath: "/tmp/foo.bar")
      let fileURLContent = HistoryItemContent(
        type: NSPasteboard.PasteboardType.fileURL.rawValue,
        value: url.dataRepresentation
      )
      let universalClipboardContent = HistoryItemContent(
        type: NSPasteboard.PasteboardType.universalClipboard.rawValue,
        value: "".data(using: .utf8)
      )
      let item = HistoryItem()
      Storage.shared.context.insert(item)
      item.contents = [fileURLContent, universalClipboardContent]
      item.title = item.generateTitle()
      #expect(item.title == "file:///tmp/foo.bar")
    }

    @Test("Item without data has an empty title")
    func itemWithoutData() {
      #expect(historyItem(nil).title == "")
    }

    @Test("Several items can have an empty pin")
    func severalItemsCanHaveEmptyPin() {
      let item1 = historyItem("foo")
      item1.pin = ""
      let item2 = historyItem("bar")
      item2.pin = ""
      #expect(throws: Never.self) {
        try Storage.shared.context.save()
      }
      #expect(item1.pin == "")
      #expect(item2.pin == "")
    }

    private func historyItem(_ value: String?) -> HistoryItem {
      let contents = [
        HistoryItemContent(
          type: NSPasteboard.PasteboardType.string.rawValue,
          value: value?.data(using: .utf8)
        )
      ]
      let item = HistoryItem()
      Storage.shared.context.insert(item)
      item.contents = contents
      item.title = item.generateTitle()

      return item
    }

    private func historyItem(_ data: Data?, _ type: NSPasteboard.PasteboardType) -> HistoryItem {
      let contents = [
        HistoryItemContent(
          type: type.rawValue,
          value: data
        )
      ]
      let item = HistoryItem()
      Storage.shared.context.insert(item)
      item.contents = contents
      item.title = item.generateTitle()

      return item
    }

    private func historyItem(_ value: NSImage) -> HistoryItem {
      let contents = [
        HistoryItemContent(
          type: NSPasteboard.PasteboardType.tiff.rawValue,
          value: value.tiffRepresentation
        )
      ]
      let item = HistoryItem()
      Storage.shared.context.insert(item)
      item.contents = contents
      item.title = item.generateTitle()

      return item
    }

    private func historyItem(_ value: URL) -> HistoryItem {
      let contents = [
        HistoryItemContent(
          type: NSPasteboard.PasteboardType.fileURL.rawValue,
          value: value.dataRepresentation
        ),
        HistoryItemContent(
          type: NSPasteboard.PasteboardType.string.rawValue,
          value: value.lastPathComponent.data(using: .utf8)
        )
      ]
      let item = HistoryItem()
      Storage.shared.context.insert(item)
      item.contents = contents
      item.title = item.generateTitle()

      return item
    }
  }
}

// Frozen pre-provenance persistent model. Keep the original entity/property names so SwiftData
// must migrate a real SQLite store rather than exercising a fresh in-memory schema.
private enum PreTIFFIdentityStore {
  @Model final class HistoryItem {
    var application: String?
    var firstCopiedAt: Date = Date.now
    var lastCopiedAt: Date = Date.now
    var numberOfCopies: Int = 1
    var pin: String?
    var title = ""
    @Relationship(deleteRule: .cascade, inverse: \HistoryItemContent.item)
    var contents: [HistoryItemContent] = []
    init() {}
  }

  @Model final class HistoryItemContent {
    var type: String = ""
    var value: Data?
    var pasteboardIndex: Int?
    @Relationship var item: HistoryItem?
    init(type: String, value: Data) {
      self.type = type
      self.value = value
    }
  }
}

extension SharedStateTests {
  @MainActor
  struct TIFFSourceIdentityTests {
    @Test("Byte-identical PNGs still match; matching a raw TIFF requires its entire source digest")
    func exactSourceOnly() throws {
      let tiff = NSPasteboard.PasteboardType.tiff.rawValue
      let png = NSPasteboard.PasteboardType.png.rawValue
      let original = Data(repeating: 14, count: 1024)
      var altered = original
      altered[111] = 99 // outside all sampled ranges; models even different invisible TIFF metadata
      #expect(TIFFSourceIdentity.hint(altered) == TIFFSourceIdentity.hint(original))
      let primary = HistoryItemContent(type: png, value: Data([1, 2]),
                                       convertedTIFFSource: TIFFSourceIdentity.make(original))
      let other = HistoryItemContent(type: png, value: Data([1, 2]),
                                     convertedTIFFSource: TIFFSourceIdentity.make(altered))
      let raw = HistoryItemContent(type: tiff, value: original)
      #expect(raw.matches(primary))
      #expect(!raw.matches(other))
      #expect(primary.matches(other)) // distinct TIFF sources, but the actual stored PNG bytes are identical.
      let sameSizePNG = HistoryItemContent(type: png, value: Data([1, 3]))
      #expect(!primary.matches(sameSizePNG))
      // Neither the cached digest nor source proof may survive a payload edit.
      raw.replacePayload(type: tiff, value: altered)
      #expect(!raw.matches(primary))
      #expect(raw.matches(other))
      let wrapped = HistoryItem(contents: [raw, .init(type: NSPasteboard.PasteboardType.string.rawValue,
                                                      value: Data("separate caption".utf8))])
      #expect(!HistoryItem(contents: [other]).supersedes(wrapped))
      primary.replacePayload(type: png, value: Data([3, 4]))
      #expect(primary.convertedTIFFSource == nil)
    }

    @Test("Pre-provenance SQLite migrates without guessing and retains verified sources across reopen")
    func migratesAndReopensWithExactSource() throws {
      let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
      try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
      defer { try? FileManager.default.removeItem(at: root) }
      let url = root.appending(path: "Store.sqlite")
      let pngType = NSPasteboard.PasteboardType.png.rawValue, tiffType = NSPasteboard.PasteboardType.tiff.rawValue
      let tiff = Data(repeating: 127, count: 111)
      let png = Data([12, 13, 14])
      do {
        let old = try ModelContainer(for: PreTIFFIdentityStore.HistoryItem.self,
                                     configurations: ModelConfiguration(url: url))
        let item = PreTIFFIdentityStore.HistoryItem()
        item.title = "synthetic saved row"
        item.contents = [.init(type: pngType, value: png)]
        old.mainContext.insert(item)
        let raw = PreTIFFIdentityStore.HistoryItem()
        raw.title = "legacy raw"
        raw.contents = [.init(type: tiffType, value: tiff)]
        old.mainContext.insert(raw)
        try old.mainContext.save()
      }
      func open() throws -> ModelContainer {
        try ModelContainer(for: HistoryItem.self, configurations: ModelConfiguration(url: url))
      }
      do {
        let migrated = try open()
        let rows = try migrated.mainContext.fetch(FetchDescriptor<HistoryItem>())
        let item = try #require(rows.first { $0.title == "synthetic saved row" })
        let legacyRaw = try #require(rows.first { $0.title == "legacy raw" })
        let saved = try #require(item.contents.first)
        #expect(item.title == "synthetic saved row")
        #expect(saved.value == png)
        #expect(saved.convertedTIFFSource == nil)
        #expect(!saved.matches(.init(type: tiffType, value: tiff)))
        let newlyConverted = HistoryItem(contents: [
          .init(type: pngType, value: png, convertedTIFFSource: TIFFSourceIdentity.make(tiff))
        ])
        #expect(legacyRaw.supersedes(newlyConverted))
        #expect(item.supersedes(newlyConverted))
        item.retainConvertedTIFFSources(from: newlyConverted)
        try migrated.mainContext.save()
      }
      let reopened = try open()
      let rows = try reopened.mainContext.fetch(FetchDescriptor<HistoryItem>())
      #expect(rows.count == 2)
      let row = try #require(rows.first { $0.title == "synthetic saved row" })
      #expect(row.supersedes(HistoryItem(contents: [.init(type: tiffType, value: tiff)])))
      #expect(row.contents.map(\.type) == [pngType])
      #expect(row.imageData == png) // identity is internal, not an extra paste/export flavor
    }
  }
}

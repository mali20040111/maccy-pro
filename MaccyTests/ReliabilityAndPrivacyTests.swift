import AppKit
import Defaults
import Foundation
import SwiftData
import Testing
@testable import Maccy

@MainActor
struct ReliabilityAndPrivacyTests {
  private struct SimulatedClearFailure: Error {}

  @Test("AutomaticPaste aborts if the target app/window changes before Cmd+V")
  func automaticPasteAbortsOnTargetSwitch() async {
    var generation = 1
    var targetCurrent = true
    var copied: [String] = []
    var sent: [String] = []

    await AutomaticPaste.run(
      items: ["one", "two"],
      initialGeneration: generation,
      currentGeneration: { generation },
      isTargetCurrent: { targetCurrent },
      copy: { item in
        copied.append(item)
        generation += 1
        return generation
      },
      send: {
        sent.append(copied.last ?? "")
      },
      ingestionDelay: { _ in 320 },
      sleep: { ms in
        if ms == 120 && copied.count == 2 {
          targetCurrent = false
        }
      }
    )

    #expect(copied == ["one", "two"])
    #expect(sent == ["one"])
  }

  @Test("AutomaticPaste aborts if an external clipboard write occurs mid-paste")
  func automaticPasteAbortsOnExternalPasteboardChange() async {
    var generation = 10
    var copied: [String] = []
    var sentCount = 0

    await AutomaticPaste.run(
      items: ["secret"],
      initialGeneration: generation,
      currentGeneration: { generation },
      isTargetCurrent: { true },
      copy: { item in
        copied.append(item)
        generation += 1
        return generation
      },
      send: { sentCount += 1 },
      ingestionDelay: { _ in 320 },
      sleep: { ms in
        if ms == 120 {
          generation += 1 // Simulate another app overwriting the clipboard
        }
      }
    )

    #expect(copied == ["secret"])
    #expect(sentCount == 0)
  }

  @Test("AutomaticPaste waits for target activation before copying and pasting")
  func automaticPasteActivatesAndWaitsForTarget() async {
    var activated = false
    var frontmostChecks = 0
    var sentCount = 0
    var generation = 1

    await AutomaticPaste.run(
      items: ["hello"],
      initialGeneration: generation,
      currentGeneration: { generation },
      isTargetCurrent: { activated && frontmostChecks >= 2 },
      isTargetFrontmost: {
        frontmostChecks += 1
        return frontmostChecks >= 2
      },
      activateTarget: { activated = true },
      copy: { _ in
        generation += 1
        return generation
      },
      send: { sentCount += 1 },
      ingestionDelay: { _ in 320 },
      sleep: { _ in }
    )

    #expect(activated)
    #expect(frontmostChecks == 2)
    #expect(sentCount == 1)
  }

  @Test("ClipboardIngestion preserves FIFO order across async TIFF encoding and plain text")
  func clipboardIngestionPreservesOrder() async throws {
    let image = try #require(NSImage(named: "StatusBarMenuImage"))
    let tiff = try #require(image.tiffRepresentation)
    let ingestion = ClipboardIngestion()

    var deliveredGenerations: [Int] = []
    let first = ClipboardCapture(
      flavors: [.init(type: NSPasteboard.PasteboardType.tiff.rawValue, data: tiff, sourceIndex: 0)],
      generation: 1,
      application: "com.example.capture",
      observedAt: .now,
      allowPNG: true
    )
    let second = ClipboardCapture(
      flavors: [.init(type: NSPasteboard.PasteboardType.string.rawValue, data: Data("plain".utf8), sourceIndex: 0)],
      generation: 2,
      application: "com.example.capture",
      observedAt: .now,
      allowPNG: true
    )

    await withCheckedContinuation { continuation in
      ingestion.submit(first) { snap in
        deliveredGenerations.append(snap.generation)
      }
      ingestion.submit(second) { snap in
        deliveredGenerations.append(snap.generation)
        continuation.resume()
      }
    }

    #expect(deliveredGenerations == [1, 2])
  }

  @Test("File URL selection order survives unordered SwiftData relationship")
  func fileURLOrderPreserved() {
    let names = ["B.txt", "A.txt", "C.txt"]
    let contents = names.enumerated().map { idx, name in
      HistoryItemContent(
        type: NSPasteboard.PasteboardType.fileURL.rawValue,
        value: URL(fileURLWithPath: "/tmp/\(name)").dataRepresentation,
        pasteboardIndex: idx
      )
    }
    let item = HistoryItem(contents: contents.reversed())
    #expect(item.fileURLs.map(\.lastPathComponent) == names)

    let reordered = HistoryItem(contents: [
      HistoryItemContent(
        type: NSPasteboard.PasteboardType.fileURL.rawValue,
        value: URL(fileURLWithPath: "/tmp/A.txt").dataRepresentation,
        pasteboardIndex: 0
      ),
      HistoryItemContent(
        type: NSPasteboard.PasteboardType.fileURL.rawValue,
        value: URL(fileURLWithPath: "/tmp/B.txt").dataRepresentation,
        pasteboardIndex: 1
      ),
      HistoryItemContent(
        type: NSPasteboard.PasteboardType.fileURL.rawValue,
        value: URL(fileURLWithPath: "/tmp/C.txt").dataRepresentation,
        pasteboardIndex: 2
      )
    ])
    #expect(!item.supersedes(reordered))
  }

  @Test("ExternalPreviewFiles enforces private permissions, failed-handoff cleanup, and removeAll")
  func externalPreviewFilesPrivacyAndCleanup() async throws {
    let root = URL.temporaryDirectory.appendingPathComponent("MaccyPreviewTest-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: root) }

    let store = ExternalPreviewFiles(directory: root)
    let first = try await store.write(Data([0x89, 0x50, 0x4E, 0x47]), fileExtension: "png")
    let dirAttrs = try FileManager.default.attributesOfItem(atPath: root.path)
    let fileAttrs = try FileManager.default.attributesOfItem(atPath: first.path)
    #expect(((dirAttrs[.posixPermissions] as? NSNumber)?.intValue ?? 0) & 0o077 == 0)
    #expect(((fileAttrs[.posixPermissions] as? NSNumber)?.intValue ?? 0) & 0o077 == 0)

    await store.finishHandoff(first, opened: false)
    #expect(!FileManager.default.fileExists(atPath: first.path))

    let second = try await store.write(Data([0x89, 0x50, 0x4E, 0x47]), fileExtension: "png")
    await store.finishHandoff(second, opened: true)
    #expect(FileManager.default.fileExists(atPath: second.path))

    await store.removeAll()
    #expect(!FileManager.default.fileExists(atPath: second.path))
  }

  @Test("Notifier hides clipboard text unless explicitly enabled")
  func notificationPrivacy() {
    let secret = "super-secret-token"
    #expect(Notifier.notificationBody(for: secret, showClipboardContent: false) != secret)
    #expect(Notifier.notificationBody(for: secret, showClipboardContent: true) == secret)
  }

  @Test("PopupPosition clamps restored and window origins inside screen visible frame")
  func popupPositionClamped() {
    let frame = NSRect(x: 0, y: 0, width: 1440, height: 900)
    let size = NSSize(width: 880, height: 560)
    let restored = PopupPosition.restoredOrigin(
      size: size,
      relativePosition: NSPoint(x: 1.8, y: -0.5),
      in: frame
    )
    #expect(restored.x >= frame.minX)
    #expect(restored.x + size.width <= frame.maxX)
    #expect(restored.y >= frame.minY)
    #expect(restored.y + size.height <= frame.maxY)
  }

  @Test("LargeTextView remains selectable in read-only preview mode")
  func largeTextViewSelectableInPreview() throws {
    let scrollView = LargeTextView.makeScrollView(text: "preview text", isEditable: false)
    let textView = try #require(scrollView.documentView as? NSTextView)
    #expect(!textView.isEditable)
    #expect(textView.isSelectable)
    #expect(!textView.allowsUndo)
  }

  @Test("PreviewTextStatistics skips word count for CJK and skips oversized payloads")
  func previewTextStatistics() {
    let cjk = SizedString("你好世界")
    let cjkStats = PreviewTextStatistics(cjk)
    #expect(cjkStats?.characters == 4)
    #expect(cjkStats?.spaceSeparatedWords == nil)

    let latin = SizedString("hello world")
    let latinStats = PreviewTextStatistics(latin)
    #expect(latinStats?.characters == 11)
    #expect(latinStats?.spaceSeparatedWords == 2)

    let huge = SizedString(String(repeating: "a", count: 70_000), maxParagraphBytes: 100_000)
    #expect(PreviewTextStatistics(huge) == nil)
  }

  @Test("Search highlight shifts window to show matches past 500 characters")
  func highlightPast500Characters() throws {
    let savedHighlight = Defaults[.highlightMatch]
    defer { Defaults[.highlightMatch] = savedHighlight }
    Defaults[.highlightMatch] = .bold

    let prefix = String(repeating: "a", count: 600)
    let full = prefix + "NEEDLE" + " tail"
    let item = HistoryItem(contents: [
      HistoryItemContent(type: NSPasteboard.PasteboardType.string.rawValue, value: Data(full.utf8))
    ])
    item.title = full
    let decorator = HistoryItemDecorator(item)

    let range = try #require(full.range(of: "NEEDLE"))
    decorator.highlight("NEEDLE", [range])

    let attributed = try #require(decorator.attributedTitle)
    let rendered = String(attributed.characters)
    #expect(rendered.hasPrefix("…"))
    let needleRange = try #require(attributed.range(of: "NEEDLE"))
    #expect(attributed[needleRange].font == .bold(.body)())
  }
}

extension SharedStateTests {
  @MainActor
  final class TransactionalClearTests {
    private struct SimulatedClearFailure: Error {}

    @Test("Failed clear keeps in-memory history intact")
    func failedClearPreservesMemoryState() throws {
      let history = History.shared
      try history.clearAll()
      let item = HistoryItem(contents: [
        HistoryItemContent(type: NSPasteboard.PasteboardType.string.rawValue, value: Data("keep-me".utf8))
      ])
      item.title = "keep-me"
      let added = history.add(item)

      #expect(throws: SimulatedClearFailure.self) {
        try history.clear(includePinned: false) { _ in
          throw SimulatedClearFailure()
        }
      }
      #expect(history.items.contains(added))
      try history.clearAll()
    }
  }
}

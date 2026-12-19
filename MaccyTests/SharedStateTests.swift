import Testing

@Suite(.serialized)
enum SharedStateTests {}

import AppKit
import Defaults
import SwiftData
@testable import Maccy

extension SharedStateTests {
  @MainActor
  struct ReviewedPastePaths {
    private func make(_ text: String) -> HistoryItemDecorator {
      let item = HistoryItem(contents: [.init(type: NSPasteboard.PasteboardType.string.rawValue, value: Data(text.utf8))])
      item.title = text
      Storage.shared.context.insert(item)
      return HistoryItemDecorator(item)
    }

    @Test("Cmd-Return stages a manual queue with either paste default; rapid presses do not consume unstaged entries",
          arguments: [true, false])
    func manualQueue(pasteByDefault: Bool) async throws {
      let state = AppState.shared
      let history = state.history
      let saved = Defaults[.pasteByDefault]
      defer {
        Defaults[.pasteByDefault] = saved
        state.navigator.selection = .init()
        history.interruptPasteStack()
      }
      Defaults[.pasteByDefault] = pasteByDefault
      let items = ["manual-first", "manual-second", "manual-third"].map(make)
      state.navigator.selection = Selection(items: items)
      state.select(flags: .command)
      let board = Clipboard.shared.pasteboard
      #expect(history.pasteStack?.items == items)
      #expect(board.string(forType: .string) == "manual-first")
      history.handlePasteStack()
      history.handlePasteStack() // A second physical paste before item #2 is staged.
      #expect(history.pasteStack?.items == Array(items.dropFirst()))
      for _ in 0..<100 where history.pasteStack?.isStagingNext == true {
        try await Task.sleep(for: .milliseconds(10))
      }
      #expect(board.string(forType: .string) == "manual-second")
      history.handlePasteStack()
      // Another writer owns this pasteboard before the delayed staging takes place.
      board.clearContents()
      board.setString("someone-else", forType: .string)
      for _ in 0..<100 where history.pasteStack != nil {
        try await Task.sleep(for: .milliseconds(10))
      }
      #expect(history.pasteStack == nil)
      #expect(board.string(forType: .string) == "someone-else")
    }

    @Test("Cancelled, stale clipboard or unrelated foreground abort even before activation")
    func abortBeforeActivation() async {
      for cause in ["cancel", "clipboard", "frontmost"] {
        var effects: [String] = []
        let task = Task { @MainActor in
          await AutomaticPaste.run(
            items: [1], initialGeneration: 1, currentGeneration: { cause == "clipboard" ? 2 : 1 },
            isTargetCurrent: { true }, mayActivateTarget: { cause != "frontmost" },
            activateTarget: { effects.append("activate") }, copy: { _ in effects.append("copy"); return 1 },
            send: { effects.append("send") }, ingestionDelay: { _ in 320 }, sleep: { _ in }
          )
        }
        if cause == "cancel" { task.cancel() }
        await task.value
        #expect(effects.isEmpty)
      }
    }

    @Test("Captured window cannot downgrade to an app-only validation after AX failure")
    func windowUnavailable() {
      let one = AXUIElementCreateApplication(101)
      let two = AXUIElementCreateApplication(202)
      #expect(PasteDestination.matchesWindow(one, current: { one }))
      #expect(!PasteDestination.matchesWindow(one, current: { two }))
      #expect(!PasteDestination.matchesWindow(one, current: { nil }))
      var read = false
      #expect(PasteDestination.matchesWindow(nil, current: { read = true; return nil }))
      #expect(!read)
    }

    @Test("Late picker events cannot recapture the new foreground or stage the selected item after dismissal")
    func dismissedPicker() async {
      let history = AppState.shared.history
      let board = Clipboard.shared.pasteboard
      let item = make("late")
      #expect(AppState.shared.appDelegate?.panel?.isPresented != true)
      let generation = board.changeCount
      history.paste(item)
      var ran = false
      AppState.shared.popup.afterPickerEvent { ran = true }
      await Task.yield()
      #expect(!ran)
      #expect(board.changeCount == generation)
    }

    @Test("Moving one changed history key matches stable full sorting across all tie positions")
    func singleRowSortParity() {
      struct Row: Equatable { let id: Int; var key: Int }
      let original = (0..<140).map { Row(id: $0, key: (140 - $0) / 4) }
      for origin in original.indices {
        for newKey in [-1, 0, 1, 12, 25, 36] {
          var rows = original
          rows[origin].key = newKey
          let oracle = rows.sorted { $0.key > $1.key }
          let dst = stableDestination(in: rows, at: origin) { $0.key > $1.key }
          let changed = rows.remove(at: origin)
          rows.insert(changed, at: dst)
          #expect(rows == oracle)
        }
      }
    }

    @Test("Queue preserves its formatting setting after the first manual paste")
    func queueFormattingSnapshot() {
      let saved = Defaults[.removeFormattingByDefault]
      defer { Defaults[.removeFormattingByDefault] = saved }
      for initial in [true, false] {
        Defaults[.removeFormattingByDefault] = initial
        let stack = PasteStack(items: [], modifierFlags: [])
        Defaults[.removeFormattingByDefault] = !initial
        #expect(stack.removeFormatting == initial)
      }
    }

    @Test("Every key event is addressed to the captured process, never rebroadcast globally")
    func targetPID() {
      var pids = [pid_t](), codes = [Int64](), types = [CGEventType](), command = [Bool]()
      Clipboard.dispatchPaste(to: 4321, vCode: 9) { event, pid in
        pids.append(pid)
        codes.append(event.getIntegerValueField(.keyboardEventKeycode))
        types.append(event.type)
        command.append(event.flags.contains(.maskCommand))
      }
      #expect(pids == [4321, 4321, 4321, 4321])
      #expect(codes == [55, 9, 9, 55])
      #expect(types.count == 4)
      #expect(command == [true, true, true, false])
    }

    @Test("An independent history copy immediately dismisses the manual queue, including during handoff",
          arguments: [false, true])
    func independentHistoryCopy(viaSelection: Bool) async throws {
      let history = AppState.shared.history
      let board = Clipboard.shared.pasteboard
      try #require(AppDelegate.isTesting && board.name != .general)
      let saved = Defaults[.pasteByDefault]
      defer {
        Defaults[.pasteByDefault] = saved
        history.interruptPasteStack()
      }
      Defaults[.pasteByDefault] = false
      let queued = [make("queue-A"), make("queue-B")]
      history.startPasteStack(items: queued, flags: [])
      let stack = try #require(history.pasteStack)
      history.handlePasteStack()
      try #require(stack.isStagingNext)
      let replacement = make("independent-C")
      if viaSelection {
        history.select(replacement, flags: [])
      } else {
        history.copyOnly(replacement)
      }
      // Assert before the next key, the polling loop, or the delayed 120 ms stage.
      #expect(history.pasteStack == nil)
      #expect(board.string(forType: .string) == "independent-C")
      let generation = board.changeCount
      try await Task.sleep(for: .milliseconds(220))
      #expect(history.pasteStack == nil)
      #expect(board.changeCount == generation)
      #expect(board.string(forType: .string) == "independent-C")
    }

    @Test("Polling preserves only the staged publication, including when a newer copy is paused or concealed",
          arguments: [false, true])
    func pollUsesQueuePublication(concealed: Bool) throws {
      let history = AppState.shared.history
      let clipboard = Clipboard.shared
      let board = clipboard.pasteboard
      try #require(AppDelegate.isTesting && board.name != .general)
      let saved = Defaults[.ignoreEvents], onlyNext = Defaults[.ignoreOnlyNextEvent]
      defer {
        Defaults[.ignoreEvents] = saved
        Defaults[.ignoreOnlyNextEvent] = onlyNext
        history.interruptPasteStack()
      }
      Defaults[.ignoreEvents] = !concealed
      Defaults[.ignoreOnlyNextEvent] = false
      history.startPasteStack(items: [make("queue-A"), make("queue-B")], flags: [])
      let stack = try #require(history.pasteStack)
      clipboard.checkForChangesInPasteboard()
      #expect(history.pasteStack === stack)
      #expect(board.string(forType: .string) == "queue-A")
      let independent = NSPasteboardItem()
      independent.setString("independent-C", forType: .string)
      independent.setString("", forType: .fromMaccy)
      if concealed { independent.setString("", forType: .concealed) }
      let stored = history.totalCount
      board.clearContents()
      try #require(board.writeObjects([independent]))
      let generation = board.changeCount
      try #require(stack.stagedGeneration != generation)
      clipboard.checkForChangesInPasteboard()
      #expect(history.pasteStack == nil)
      #expect(board.changeCount == generation)
      #expect(board.string(forType: .string) == "independent-C")
      #expect(history.totalCount == stored)
    }

    @Test("A previously captured generation finishing normalization cannot dismiss a newer manual queue")
    func delayedIngestionKeepsNewQueue() async throws {
      let clipboard = Clipboard.shared, history = AppState.shared.history
      let board = clipboard.pasteboard
      try #require(AppDelegate.isTesting && board.name != .general)
      defer { history.interruptPasteStack() }

      let tiff = try #require(NSImage(named: "NSInfo")?.tiffRepresentation)
      let captured = ClipboardCapture(
        flavors: [.init(type: NSPasteboard.PasteboardType.tiff.rawValue, data: tiff, sourceIndex: 0)],
        generation: board.changeCount, application: nil, observedAt: .now, allowPNG: true
      )
      let ingestion = ClipboardIngestion()
      var delivered: HistoryItemDecorator?
      ingestion.submit(captured) { sample in
        // The production onNewCopyWithGeneration callback adds this capture to history.
        let contents = sample.flavors.map { HistoryItemContent(type: $0.type, value: $0.data) }
        delivered = history.add(HistoryItem(contents: contents), changeCount: sample.generation)
      }
      let task = try #require(ingestion.encodingTask)
      history.startPasteStack(items: [make("later-queue-A"), make("later-queue-B")], flags: [])
      let stack = try #require(history.pasteStack)
      let staged = board.changeCount
      try #require(staged != captured.generation)
      await task.value
      let oldCapture = try #require(delivered)
      defer { history.delete(oldCapture) }
      #expect(history.pasteStack === stack)
      #expect(board.changeCount == staged)
      #expect(board.string(forType: .string) == "later-queue-A")
    }

    @Test("Manual queue never advances over an external copy made before the paste key")
    func changedBeforeManualKey() {
      let history = AppState.shared.history
      history.startPasteStack(items: [make("first"), make("second")], flags: [])
      let board = Clipboard.shared.pasteboard
      board.clearContents()
      board.setString("new copy", forType: .string)
      history.handlePasteStack()
      #expect(history.pasteStack == nil)
      #expect(board.string(forType: .string) == "new copy")
    }

    @Test("Height changes retain OCR; deleting the decorator cancels the same recognition")
    func thumbnailHeightPreservesOCR() async throws {
      func imageItem() -> HistoryItem {
        HistoryItem(contents: [.init(type: NSPasteboard.PasteboardType.png.rawValue, value: Data([1, 2]))])
      }
      let kept = imageItem(), removed = imageItem()
      let keep = HistoryItemDecorator(kept), discard = HistoryItemDecorator(removed)
      let recognizer: @Sendable (Data?, URL?) async -> String? = { _, _ in "searchable words" }
      _ = kept.generateTitle(recognize: recognizer)
      _ = removed.generateTitle(recognize: recognizer)
      keep.releaseThumbnailImageCache()
      discard.cleanupImages()
      for _ in 0..<100 where kept.title.isEmpty {
        try await Task.sleep(for: .milliseconds(5))
      }
      #expect(kept.title == "searchable words")
      #expect(removed.title.isEmpty)
    }

    @Test("Thumbnail invalidation retains full-size preview identity and pending full-size rendering")
    func onlyThumbnailVariesWithHeight() async {
      let item = make("synthetic")
      let preview = NSImage(size: .init(width: 80, height: 48))
      item.thumbnailImage = NSImage(size: .init(width: 20, height: 12))
      item.previewImage = preview
      let neverRender: Task<Void, Error> = Task { try await Task.sleep(for: .seconds(30)) }
      item.previewImageGenerationTask = neverRender
      defer { neverRender.cancel() }
      item.releaseThumbnailImageCache()
      #expect(item.thumbnailImage == nil)
      #expect(item.previewImage === preview)
      #expect(!neverRender.isCancelled)
      item.cleanupImages()
      #expect(neverRender.isCancelled)
      #expect(item.previewImage == nil)
    }
  }

  @MainActor
  struct SecondReviewRegressions {
    let history = History.shared

    init() throws {
      try #require(AppDelegate.isTesting && History.isRunningUnitTests && Clipboard.shared.pasteboard.name != .general)
      try history.clearAll()
    }

    private func plain(_ text: String, _ generation: Int) -> HistoryItemDecorator {
      let model = HistoryItem(contents: [.init(type: NSPasteboard.PasteboardType.string.rawValue, value: Data(text.utf8))])
      model.title = text
      return history.add(model, changeCount: generation)
    }

    private func tiff() throws -> Data {
      let rep = try #require(NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: 96, pixelsHigh: 96,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .calibratedRGB, bytesPerRow: 0, bitsPerPixel: 0
      ))
      return try #require(rep.tiffRepresentation(using: .none, factor: 0))
    }

    private func sample(_ bytes: Data, _ gen: Int) -> ClipboardCapture {
      ClipboardCapture(
        flavors: [.init(type: NSPasteboard.PasteboardType.tiff.rawValue, data: bytes, sourceIndex: 0)],
        generation: gen, application: nil, observedAt: .now, allowPNG: true
      )
    }

    @discardableResult
    private func insert(_ capture: ClipboardCapture) -> HistoryItemDecorator {
      let model = HistoryItem(contents: capture.flavors.map {
        HistoryItemContent(type: $0.type, value: $0.data, convertedTIFFSource: $0.convertedTIFFSource)
      })
      return history.add(model, changeCount: capture.generation)
    }

    @Test("Filtered replacement drops hidden item from selection before deleteSelection runs",
          arguments: [false, true])
    func filteredReplacementPrunesHiddenSelection(targetIsLead: Bool) throws {
      let keep = plain("other", 70)
      let target = plain("target", 71)
      history.activeFilter = .text
      defer { history.activeFilter = .all }

      let nav = AppState.shared.navigator
      if targetIsLead {
        nav.select(item: keep)
        nav.addToSelection(item: target)
      } else {
        nav.select(item: target)
        nav.addToSelection(item: keep)
      }

      let replacement = HistoryItem(contents: [
        .init(type: NSPasteboard.PasteboardType.tiff.rawValue, value: try tiff()),
        .init(type: NSPasteboard.PasteboardType.modified.rawValue, value: Data("71".utf8))
      ])
      let updated = history.add(replacement, changeCount: 72)

      try #require(history.totalCount == 2 && history.items.count == 1 && !history.items.contains(updated))
      #expect(nav.selection.items == [keep])
      #expect(nav.leadHistoryItem == keep)
      #expect(!updated.isSelected)

      AppState.shared.deleteSelection()
      #expect(history.totalCount == 1)
      #expect(history.items.isEmpty)
      history.activeFilter = .all
      #expect(history.items.toArray() == [updated])
    }

    @Test("Deduplicating the actively edited item keeps the sheet session open and saves to the live model")
    func editedWhileDeduplicatedPersistsToLiveRecord() throws {
      let original = plain("editMe", 51)
      AppState.shared.beginEditing(original)
      defer { AppState.shared.finishEditing() }
      let session = try #require(AppState.shared.editingSession)

      let replacement = plain("editMe", 52)
      try Storage.shared.context.save()

      let editor = try #require(AppState.shared.editingItem)
      #expect(AppState.shared.editingSession == session)
      #expect(original.item.modelContext == nil)
      #expect(editor === replacement)
      #expect(editor.item === replacement.item)
      #expect(editor.item.modelContext != nil)

      ItemEditorView.applyEdits(
        to: editor,
        in: history,
        title: "edited alias",
        pin: nil,
        editedText: "edited body"
      )

      #expect(replacement.title == "edited alias")
      #expect(replacement.item.text == "edited body")
      let persisted = try Storage.shared.context.fetch(FetchDescriptor<HistoryItem>())
      #expect(persisted.count == 1)
      #expect(persisted.first?.title == "edited alias")
      #expect(persisted.first?.text == "edited body")
    }

    @Test("Late identical image capture updates and preserves an active manual paste queue",
          arguments: [false, true])
    func lateMatchingCapturePreservesQueue(duringStaging: Bool) async throws {
      let bytes = try tiff()
      let first = plain("first", 11)
      let normalized = sample(bytes, 12).normalized()
      let expectedPNG = try #require(normalized.flavors.first?.data)
      let next = insert(normalized)

      let encoder = ClipboardIngestion()
      encoder.submit(sample(bytes, 13)) { result in
        self.insert(result)
      }
      let job = try #require(encoder.encodingTask)

      history.startPasteStack(items: [first, next], flags: [])
      defer { history.interruptPasteStack() }
      let stack = try #require(history.pasteStack)
      let board = Clipboard.shared.pasteboard
      let generation = board.changeCount

      if duringStaging {
        history.handlePasteStack()
        try #require(stack.isStagingNext)
        await job.value
        #expect(history.pasteStack === stack)
        #expect(stack.items.count == 1)
        #expect(stack.items.first?.item.modelContext != nil)
      } else {
        try #require(stack.items.count == 2)
        await job.value
        #expect(history.pasteStack === stack)
        #expect(stack.items.count == 2)
        #expect(board.changeCount == generation)
        #expect(stack.items[1].item.modelContext != nil)
        history.handlePasteStack()
      }

      for _ in 0..<100 where history.pasteStack?.isStagingNext == true {
        try await Task.sleep(for: .milliseconds(10))
      }
      #expect(history.pasteStack === stack)
      #expect(board.data(forType: .png) == expectedPNG)
    }

    @Test("Multiple distinct TIFF sources encoding to the same PNG remain deduplicated when recopied raw")
    func twoSourcesThenRaw() throws {
      let a = try tiff()
      let b = a + Data([0, 0, 0, 0])
      let first = sample(a, 80).normalized()
      let second = sample(b, 81).normalized()
      try #require(first.flavors[0].type == NSPasteboard.PasteboardType.png.rawValue && second.flavors[0].data == first.flavors[0].data)

      insert(first)
      insert(second)
      try #require(history.totalCount == 1)

      insert(sample(b, 82))
      #expect(history.totalCount == 1)
      #expect(history.unpinnedItems.first?.item.numberOfCopies == 3)

      insert(sample(a, 83))
      #expect(history.totalCount == 1)
      #expect(history.unpinnedItems.first?.item.numberOfCopies == 4)

      // Source list stays bounded across many distinct TIFF variants.
      let pngContent = try #require(history.unpinnedItems.first?.item.contents.first)
      for i in 1...12 {
        let variant = a + Data(repeating: UInt8(i), count: i + 8)
        pngContent.mergeConvertedTIFFSources(from: TIFFSourceIdentity.make(variant))
      }
      #expect((pngContent.convertedTIFFSource?.count ?? 0) <= 8 * 48)
    }
  }
}

import AppKit
import Testing
import Defaults
import SwiftData
@testable import Maccy

extension SharedStateTests {
  @MainActor
  final class HistoryTests { // swiftlint:disable:this type_body_length
    let savedSize = Defaults[.size]
    let savedSortBy = Defaults[.sortBy]
    let savedPinOrder = Defaults[.pinOrder]
    let savedPinTo = Defaults[.pinTo]
    let history = History.shared

    init() {
      try? History.shared.clearAll()
      Defaults[.size] = 10
      Defaults[.sortBy] = .firstCopiedAt
      Defaults[.pinOrder] = PinOrder()
      Defaults[.pinTo] = .bottom
    }

    deinit {
      Defaults[.size] = savedSize
      Defaults[.sortBy] = savedSortBy
      Defaults[.pinOrder] = savedPinOrder
      Defaults[.pinTo] = savedPinTo
    }

    @Test("Changing the app language only overrides the app domain and supports reverting")
    func appLanguagePreference() throws {
      let domain = "MaccyTests.language.\(UUID().uuidString)"
      let defaults = try #require(UserDefaults(suiteName: domain))
      defer { defaults.removePersistentDomain(forName: domain) }
      defaults.set(true, forKey: "unrelated")
      #expect(AppLanguage.read(from: defaults, domain: domain) == .system)
      for choice in [AppLanguage.simplifiedChinese, .english, .system] {
        choice.save(to: defaults)
        #expect(AppLanguage.read(from: defaults, domain: domain) == choice)
      }
      #expect(defaults.persistentDomain(forName: domain)?["AppleLanguages"] == nil)
      #expect(defaults.bool(forKey: "unrelated"))
    }

    @Test("Shortcut item numbers are one-based and respect the visible history")
    func intentNumbers() throws {
      #expect(throws: AppIntentError.self) { try history.itemForIntent(number: 1) }
      let first = history.add(historyItem("https://example.com"))
      let second = history.add(historyItem("second"))
      #expect(try history.itemForIntent(number: 1) == second)
      #expect(try history.itemForIntent(number: 2) == first)
      for invalid in [Int.min, -1, 0, 3, Int.max] {
        #expect(throws: AppIntentError.self) { try history.itemForIntent(number: invalid) }
      }
      history.activeFilter = .links
      defer { history.activeFilter = .all }
      #expect(try history.itemForIntent(number: 1) == first)
      #expect(throws: AppIntentError.self) { try history.itemForIntent(number: 2) }
    }

    @Test("Multi-copy preserves the full text beyond the preview's UTF-8 limit")
    func multiCopyLongText() {
      let text = String(repeating: "长", count: 4000) + "末尾"
      let first = history.add(historyItem(text))
      let second = history.add(historyItem("下一条"))
      #expect(first.previewText.isTruncated)
      history.copySelectedItems([first, second])
      #expect(Clipboard.shared.pasteboard.string(forType: .string) == text + "\n下一条")
    }

    @Test("Numbered rows release shortcuts on filter, pin and unpin")
    func numberedRows() {
      Defaults[.size] = 20
      let link = history.add(historyItem("https://example.com"))
      for i in 1...10 { history.add(historyItem("row \(i)")) }
      #expect(link.shortcuts.isEmpty)
      history.activeFilter = .links
      #expect(!link.shortcuts.isEmpty)
      history.togglePin(link)
      let pinnedKeys = link.shortcuts.map(\.key)
      history.activeFilter = .all
      #expect(!pinnedKeys.isEmpty)
      #expect(link.shortcuts.map(\.key) == pinnedKeys)
      history.togglePin(link)
      #expect(link.shortcuts.isEmpty)
      #expect(history.unpinnedItems.filter { !$0.shortcuts.isEmpty }.count == 9)
    }

    @Test("An image with several representations gets the extension of the selected bytes")
    func imageExportExtension() {
      let image = HistoryItem(contents: [
        HistoryItemContent(type: NSPasteboard.PasteboardType.jpeg.rawValue, value: Data([1])),
        HistoryItemContent(type: NSPasteboard.PasteboardType.png.rawValue, value: Data([2]))
      ])
      #expect(image.imageFileExtension == (image.imageData == Data([1]) ? "jpg" : "png"))
    }

    @Test("History filter and preview labels follow the app language")
    func localizedLabels() {
      let language = Bundle.main.preferredLocalizations.first
      let labels = HistoryFilter.allCases.map(\.title)
      let item = history.add(historyItem("https://example.com"))
      if language == "zh-Hans" {
        #expect(labels == ["全部类型", "图片", "文本", "链接", "文件", "颜色"])
        #expect(item.contentTypeLabel == "链接")
      } else if language == "en" {
        #expect(labels == ["All Types", "Images", "Text", "Links", "Files", "Colors"])
        #expect(item.contentTypeLabel == "Link")
      }
    }

    @Test("Default is empty")
    func defaultIsEmpty() {
      #expect(history.items.toArray() == [])
    }

    @Test("Adding first item selects it when nothing is selected")
    func addingFirstItemSelectsIt() {
      AppState.shared.navigator.select(item: nil)
      #expect(AppState.shared.navigator.leadHistoryItem == nil)
      let first = history.add(historyItem("first"))
      #expect(AppState.shared.navigator.leadHistoryItem == first)
    }

    @Test("Adding")
    func adding() {
      let first = history.add(historyItem("foo"))
      let second = history.add(historyItem("bar"))
      #expect(history.items.toArray() == [second, first])
    }

    @Test("Adding persisted duplicate")
    func addingPersistedDuplicate() throws {
      let first = historyItem("foo")
      first.title = "xyz"
      first.application = "iTerm.app"
      history.add(first)
      first.pin = "f"

      let third = historyItem("foo")
      third.application = "Xcode.app"
      let transferredContents = first.contents
      let merged = history.add(third)

      #expect(history.items.toArray() == [merged])
      #expect(Set(merged.item.contents) == Set(transferredContents))
      #expect(merged.item.lastCopiedAt > merged.item.firstCopiedAt)
      #expect(merged.item.numberOfCopies == 2)
      #expect(merged.item.pin == "f")
      #expect(merged.item.title == "xyz")
      #expect(merged.item.application == "iTerm.app")
      try assertStorageCounts(items: 1, contents: 1)
    }

    @Test("Adding unsaved duplicate")
    @available(macOS 15.0, *)
    func addingUnsavedDuplicate() throws {
      let first = historyItem("foo")
      first.title = "xyz"
      first.application = "iTerm.app"
      history.add(first)
      first.pin = "f"

      let second = historyItem("foo", persisted: false)
      second.application = "Xcode.app"
      let transferredContents = first.contents
      let merged = history.add(second)

      #expect(history.items.toArray() == [merged])
      #expect(Set(merged.item.contents) == Set(transferredContents))
      #expect(merged.item.lastCopiedAt > merged.item.firstCopiedAt)
      #expect(merged.item.numberOfCopies == 2)
      #expect(merged.item.pin == "f")
      #expect(merged.item.title == "xyz")
      #expect(merged.item.application == "iTerm.app")
      try assertStorageCounts(items: 1, contents: 1)
    }

    @Test("Adding item that is superseded by existing")
    func addingItemThatIsSupersededByExisting() throws {
      let firstContents = [
        HistoryItemContent(
          type: NSPasteboard.PasteboardType.string.rawValue,
          value: "one".data(using: .utf8)!
        ),
        HistoryItemContent(
          type: NSPasteboard.PasteboardType.rtf.rawValue,
          value: "two".data(using: .utf8)!
        )
      ]
      let firstItem = HistoryItem()
      Storage.shared.context.insert(firstItem)
      firstItem.application = "Maccy.app"
      firstItem.contents = firstContents
      firstItem.title = firstItem.generateTitle()
      history.add(firstItem)

      let secondContents = [
        HistoryItemContent(
          type: NSPasteboard.PasteboardType.string.rawValue,
          value: "one".data(using: .utf8)!
        )
      ]
      let secondItem = HistoryItem()
      Storage.shared.context.insert(secondItem)
      secondItem.application = "Maccy.app"
      secondItem.contents = secondContents
      secondItem.title = secondItem.generateTitle()
      let second = history.add(secondItem)

      #expect(history.items.toArray() == [second])
      #expect(Set(history.items[0].item.contents) == Set(firstContents))
      try assertStorageCounts(items: 1, contents: firstContents.count)
    }

    @Test("Adding item with different modified type")
    func addingItemWithDifferentModifiedType() {
      let firstContents = [
        HistoryItemContent(
          type: NSPasteboard.PasteboardType.string.rawValue,
          value: "one".data(using: .utf8)!
        ),
        HistoryItemContent(
          type: NSPasteboard.PasteboardType.modified.rawValue,
          value: "1".data(using: .utf8)!
        )
      ]
      let firstItem = HistoryItem()
      Storage.shared.context.insert(firstItem)
      firstItem.contents = firstContents
      history.add(firstItem)

      let secondContents = [
        HistoryItemContent(
          type: NSPasteboard.PasteboardType.string.rawValue,
          value: "one".data(using: .utf8)!
        ),
        HistoryItemContent(
          type: NSPasteboard.PasteboardType.modified.rawValue,
          value: "2".data(using: .utf8)!
        )
      ]
      let secondItem = HistoryItem()
      Storage.shared.context.insert(secondItem)
      secondItem.contents = secondContents
      let second = history.add(secondItem)

      #expect(history.items.toArray() == [second])
      #expect(Set(history.items[0].item.contents) == Set(firstContents))
    }

    @Test("Adding item from Maccy")
    func addingItemFromMaccy() {
      let firstContents = [
        HistoryItemContent(
          type: NSPasteboard.PasteboardType.string.rawValue,
          value: "one".data(using: .utf8)
        )
      ]
      let first = HistoryItem()
      Storage.shared.context.insert(first)
      first.application = "Xcode.app"
      first.contents = firstContents
      history.add(first)

      let secondContents = [
        HistoryItemContent(
          type: NSPasteboard.PasteboardType.string.rawValue,
          value: "one".data(using: .utf8)
        ),
        HistoryItemContent(
          type: NSPasteboard.PasteboardType.fromMaccy.rawValue,
          value: "".data(using: .utf8)
        )
      ]
      let second = HistoryItem()
      Storage.shared.context.insert(second)
      second.application = "Maccy.app"
      second.contents = secondContents
      let secondDecorator = history.add(second)

      #expect(history.items.toArray() == [secondDecorator])
      #expect(history.items[0].item.application == "Xcode.app")
      #expect(Set(history.items[0].item.contents) == Set(firstContents))
    }

    @Test("Modified after copying")
    func modifiedAfterCopying() {
      history.add(historyItem("foo"))

      let modifiedItem = historyItem("bar")
      modifiedItem.contents.append(HistoryItemContent(
        type: NSPasteboard.PasteboardType.modified.rawValue,
        value: String(Clipboard.shared.changeCount).data(using: .utf8)
      ))
      let modifiedItemDecorator = history.add(modifiedItem)

      #expect(history.items.toArray() == [modifiedItemDecorator])
      #expect(history.items[0].text == "bar")
    }

    @Test("Clearing unpinned")
    func clearingUnpinned() throws {
      let pinned = history.add(historyItem("foo"))
      history.togglePin(pinned)
      history.add(historyItem("bar"))
      let orphan = HistoryItemContent(
        type: NSPasteboard.PasteboardType.string.rawValue,
        value: "orphan".data(using: .utf8)
      )
      Storage.shared.context.insert(orphan)
      try Storage.shared.context.save()

      try history.clear()

      #expect(history.items.toArray() == [pinned])
      try assertStorageCounts(items: 1, contents: 1)
    }

    @Test("Clearing all")
    func clearingAll() throws {
      history.add(historyItem("foo"))
      let pinned = history.add(historyItem("bar"))
      history.togglePin(pinned)
      Storage.shared.context.insert(HistoryItemContent(
        type: NSPasteboard.PasteboardType.string.rawValue,
        value: "orphan".data(using: .utf8)
      ))
      try Storage.shared.context.save()

      try history.clearAll()

      #expect(history.items.toArray() == [])
      try assertStorageCounts(items: 0, contents: 0)
    }

    @Test("Max size")
    func maxSize() throws {
      var items: [HistoryItemDecorator] = []
      for index in 0...10 {
        items.append(history.add(historyItem(String(index))))
      }

      #expect(history.items.count == 10)
      #expect(history.items.contains(items[10]))
      #expect(!history.items.contains(items[0]))
      try assertStorageCounts(items: 10, contents: 10)
    }

    @Test("Max size ignores pinned")
    func maxSizeIgnoresPinned() {
      var items: [HistoryItemDecorator] = []

      let item = history.add(historyItem("0"))
      items.append(item)
      history.togglePin(item)

      for index in 1...11 {
        items.append(history.add(historyItem(String(index))))
      }

      #expect(history.items.count == 11)
      #expect(history.items.contains(items[10]))
      #expect(history.items.contains(items[0]))
      #expect(!history.items.contains(items[1]))
    }

    @Test("Pinning updates pin order")
    func pinningUpdatesPinOrder() {
      let item = history.add(historyItem("foo"))
      history.togglePin(item)

      #expect(history.pinnedItems == [item])
      #expect(Defaults[.pinOrder].pins == [item.item.pin].compactMap { $0 })
    }

    @Test("Pins without a free key get no shortcuts")
    func noShortcutsForPinWithoutKey() {
      #expect(KeyShortcut.create(character: "").isEmpty)
      #expect(KeyShortcut.create(character: "b").count == 3)
    }

    @Test("Pinning after all shortcuts are assigned")
    func pinningAfterAllShortcutsAreAssigned() async throws {
      let supportedPins = HistoryItem.supportedPins
      for index in 0..<supportedPins.count {
        let item = history.add(historyItem("keyed \(index)"))
        history.togglePin(item)
      }

      #expect(history.availablePins.isEmpty)
      #expect(Set(history.pinnedItems.compactMap(\.item.pin)) == supportedPins)

      let first = history.add(historyItem("first without shortcut"))
      history.togglePin(first)
      let second = history.add(historyItem("second without shortcut"))
      history.togglePin(second)

      #expect(first.item.pin == "")
      #expect(second.item.pin == "")
      #expect(history.pinnedItems.suffix(2) == [first, second])
      #expect(history.unpinnedItems.isEmpty)

      for index in 0...Defaults[.size] {
        history.add(historyItem("unpinned \(index)"))
      }

      let expectedCount = supportedPins.count + 2
      #expect(history.pinnedItems.count == expectedCount)
      try assertStorageCounts(
        items: expectedCount + Defaults[.size],
        contents: expectedCount + Defaults[.size]
      )

      try await history.load()
      #expect(history.pinnedItems.count == expectedCount)
      #expect(
        Set(history.pinnedItems.filter { $0.item.pin == "" }.map(\.title)) ==
        ["first without shortcut", "second without shortcut"]
      )
    }

    @Test("Unpinning updates pin order")
    func unpinningUpdatesPinOrder() {
      let item = history.add(historyItem("foo"))
      history.togglePin(item)
      history.togglePin(item)

      #expect(history.pinnedItems == [])
      #expect(Defaults[.pinOrder].pins == [])
    }

    @Test("Moving pins updates pin order")
    func movingPinsUpdatesPinOrder() {
      let first = history.add(historyItem("foo"))
      let second = history.add(historyItem("bar"))
      history.togglePin(first)
      history.togglePin(second)

      history.movePin(from: IndexSet(integer: 0), to: 2)

      #expect(history.pinnedItems == [second, first])
      #expect(Defaults[.pinOrder].pins == [second.item.pin, first.item.pin].compactMap { $0 })
    }

    @Test("Reordering filtered pins keeps hidden pins in place")
    func movingFilteredPins() {
      let first = history.add(historyItem("https://example.com/1"))
      let hidden = history.add(historyItem("ordinary text"))
      let second = history.add(historyItem("https://example.com/2"))
      for item in [first, hidden, second] { history.togglePin(item) }

      history.activeFilter = .links
      defer { history.activeFilter = .all }
      history.movePin(from: IndexSet(integer: 0), to: 2)
      #expect(history.pinnedItems == [second, first])
      history.activeFilter = .all
      #expect(history.pinnedItems == [second, hidden, first])
    }

    @Test("Max size is changed")
    func maxSizeIsChanged() {
      var items: [HistoryItemDecorator] = []
      for index in 0...10 {
        items.append(history.add(historyItem(String(index))))
      }
      Defaults[.size] = 5
      history.add(historyItem("11"))

      #expect(history.items.count == 5)
      #expect(history.items.contains(items[10]))
      #expect(!history.items.contains(items[5]))
    }

    @Test("Re-adding bottom-most pinned item at full capacity")
    func readdingBottomMostPinnedItemAtFullCapacity() {
      // Regression test for a crash when re-copying (invoking) the bottom-most
      // pinned item while history is at full capacity and pins are sorted to the
      // bottom. The stale insert index used to trap with an out-of-bounds insert.
      // Issue link: https://github.com/p0deje/Maccy/issues/1466
      // `pinTo` is restored to its default value(.top) in `deinit`.
      Defaults[.pinTo] = .bottom

      // Pin an item; `history.togglePin` re-sorts `all`, so with `.bottom` the
      // pinned item ends up as the last element.
      let pinned = history.add(historyItem("pinned"))
      history.togglePin(pinned)

      // Fill unpinned history to full capacity.
      for index in 0..<Defaults[.size] {
        history.add(historyItem(String(index)))
      }

      #expect(history.items.last == pinned)

      // Re-copy the pinned item. It is detected as a duplicate, removed and
      // re-inserted while `limitHistorySize` trims an exceeding unpinned item.
      // Before the fix this inserted at a stale, out-of-bounds index and crashed.
      let readded = history.add(historyItem("pinned"))

      #expect(history.items.contains(readded))
      #expect(history.items.filter(\.isPinned).count == 1)
    }

    @Test("Removing")
    func removing() throws {
      let foo = history.add(historyItem("foo"))
      let bar = history.add(historyItem("bar"))
      history.delete(foo)
      #expect(history.items.toArray() == [bar])
      try assertStorageCounts(items: 1, contents: 1)
    }

    @Test("Batch deletion rolls back on save failure and commits once without dropping unrelated pins or rows")
    func batchDeletionIsAtomic() throws {
      struct SaveFailure: Error {}
      let a = history.add(historyItem("one"), changeCount: 701)
      let b = history.add(historyItem("two"), changeCount: 702)
      let keep = history.add(historyItem("keep"), changeCount: 703)
      history.togglePin(a)
      history.togglePin(keep)
      try Storage.shared.context.save()
      let state = AppState.shared
      state.navigator.select(item: a)
      state.navigator.addToSelection(item: b, shouldScroll: false)
      let beforeSelection = state.navigator.selection.items
      let beforeRows = history.items.toArray()
      let beforePins = Defaults[.pinOrder]
      let stack = PasteStack(items: [a, b], modifierFlags: [])
      history.pasteStack = stack
      #expect(throws: SaveFailure.self) { try history.deleteBatch([a, b]) { _ in throw SaveFailure() } }
      try assertStorageCounts(items: 3, contents: 3)
      #expect(history.items.toArray() == beforeRows)
      #expect(state.navigator.selection.items == beforeSelection)
      #expect(Defaults[.pinOrder] == beforePins)
      #expect(history.pasteStack === stack)
      var saves = 0
      try history.deleteBatch([a, b, a]) { context in saves += 1; try context.save() }
      #expect(saves == 1)
      try assertStorageCounts(items: 1, contents: 1)
      #expect(history.items.toArray() == [keep])
      #expect(state.navigator.leadHistoryItem == keep)
      #expect(state.navigator.selection.items == [keep])
      let keptPin = try #require(keep.item.pin)
      #expect(Defaults[.pinOrder].pins == [keptPin])
      #expect(history.pasteStack == nil)
      #expect(throws: AppIntentError.self) { try history.deleteBatch([a, keep]) }
      try assertStorageCounts(items: 1, contents: 1)
    }

    @Test("Deleting a reloaded queued row prevents any later write, including in-flight staging",
          arguments: [false, true])
    func deleteReloadedQueuedRow(whileStaging: Bool) async throws {
      struct SaveFailure: Error {}
      let board = Clipboard.shared.pasteboard
      try #require(AppDelegate.isTesting && History.isRunningUnitTests && board.name != .general)
      let first = history.add(historyItem("queue first"))
      let second = history.add(historyItem("queue second"))
      history.startPasteStack(items: [first, second], flags: [])
      defer { history.interruptPasteStack() }
      let stack = try #require(history.pasteStack)
      let generation = board.changeCount
      Defaults[.sortBy] = .numberOfCopies
      try await history.load()
      let reloaded = try #require(history.unpinnedItems.first { $0.item.persistentModelID == second.item.persistentModelID })
      #expect(reloaded.id != second.id)
      #expect(history.pasteStack === stack)
      if whileStaging {
        history.handlePasteStack()
        try #require(stack.isStagingNext)
      }
      #expect(throws: SaveFailure.self) { try history.deleteBatch([reloaded]) { _ in throw SaveFailure() } }
      #expect(history.pasteStack === stack)
      try history.deleteBatch([reloaded])
      #expect(history.pasteStack == nil)
      if !whileStaging { history.handlePasteStack() }
      try await Task.sleep(for: .milliseconds(250))
      #expect(board.changeCount == generation)
      #expect(board.string(forType: .string) == "queue first")
      try assertStorageCounts(items: 1, contents: 1)
    }

    @Test("Recopying either the lead or another selection preserves the batch-delete action",
          arguments: [false, true])
    func recopyThenDeleteSelection(recopyLead: Bool) throws {
      let first = history.add(historyItem("selected A"))
      let second = history.add(historyItem("selected B"))
      let keep = history.add(historyItem("unselected"))
      let nav = AppState.shared.navigator
      nav.select(item: first)
      nav.addToSelection(item: second)
      let old = recopyLead ? second : first
      let new = history.add(historyItem(old.title))
      #expect(new.id != old.id)
      #expect(nav.selection.items == (recopyLead ? [first, new] : [new, second]))
      #expect(nav.leadHistoryItem == (recopyLead ? new : second))
      AppState.shared.deleteSelection()
      #expect(history.items.toArray() == [keep])
      #expect(nav.selection.items == [keep])
      try assertStorageCounts(items: 1, contents: 1)
    }

    @Test("Evicting, modifying, or clearing the pending row cannot publish it after staging begins",
          arguments: ["evict", "replace", "clear"])
    func removePendingRowDuringStaging(action: String) async throws {
      let board = Clipboard.shared.pasteboard
      try #require(AppDelegate.isTesting && History.isRunningUnitTests && board.name != .general)
      Defaults[.size] = 2
      let pending = history.add(historyItem("pending"), changeCount: 801)
      let staged = history.add(historyItem("staged"), changeCount: 802)
      history.startPasteStack(items: [staged, pending], flags: [])
      defer { history.interruptPasteStack() }
      history.handlePasteStack()
      try #require(history.pasteStack?.isStagingNext == true)
      let before = board.changeCount
      switch action {
      case "evict": history.add(historyItem("third"), changeCount: 803)
      case "replace":
        let modified = HistoryItem(contents: [
          HistoryItemContent(type: NSPasteboard.PasteboardType.string.rawValue, value: Data("mutated".utf8)),
          HistoryItemContent(type: NSPasteboard.PasteboardType.modified.rawValue, value: Data("801".utf8))
        ])
        modified.title = "mutated"
        history.add(modified, changeCount: 803)
      default: try history.clearAll()
      }
      let after = board.changeCount
      #expect(history.pasteStack == nil)
      if action != "clear" { #expect(after == before) }
      try await Task.sleep(for: .milliseconds(250))
      #expect(board.changeCount == after)
      #expect(board.string(forType: .string) != "pending")
    }

    @Test("Deleting through a decorator from before reload spares an unrelated queue")
    func deleteOldDecoratorPreservesOtherQueue() async throws {
      let board = Clipboard.shared.pasteboard
      try #require(AppDelegate.isTesting && History.isRunningUnitTests && board.name != .general)
      let first = history.add(historyItem("queued A"))
      let second = history.add(historyItem("queued B"))
      let unrelated = history.add(historyItem("not queued"))
      history.startPasteStack(items: [first, second], flags: [])
      defer { history.interruptPasteStack() }
      let stack = try #require(history.pasteStack)
      try await history.load()
      try history.deleteBatch([unrelated])
      #expect(history.pasteStack === stack)
      #expect(history.totalCount == 2)
      history.handlePasteStack()
      try await Task.sleep(for: .milliseconds(250))
      #expect(board.string(forType: .string) == "queued B")
    }

    @Test("Capacity eviction prunes only the removed row from a multi-selection",
          arguments: [false, true])
    func evictionPreservesSelection(evictLead: Bool) throws {
      Defaults[.size] = 3
      let oldest = history.add(historyItem("oldest"))
      let keepFirst = history.add(historyItem("still selected 1"))
      let keepSecond = history.add(historyItem("still selected 2"))
      let nav = AppState.shared.navigator
      nav.select(item: evictLead ? keepFirst : oldest)
      nav.addToSelection(item: evictLead ? keepSecond : keepFirst)
      nav.addToSelection(item: evictLead ? oldest : keepSecond)
      let incoming = history.add(historyItem("incoming"))
      #expect(nav.selection.items == [keepFirst, keepSecond])
      #expect(nav.leadHistoryItem == keepSecond)
      AppState.shared.deleteSelection()
      #expect(history.items.toArray() == [incoming])
      try assertStorageCounts(items: 1, contents: 1)
    }

    @Test("Cleaning up orphaned contents")
    func cleaningUpOrphanedContents() throws {
      let live = history.add(historyItem("live"))
      let liveContent = live.item.contents[0]
      for value in ["orphan-1", "orphan-2"] {
        Storage.shared.context.insert(HistoryItemContent(
          type: NSPasteboard.PasteboardType.string.rawValue,
          value: value.data(using: .utf8)
        ))
      }
      try Storage.shared.context.save()

      #expect(try Storage.shared.cleanupOrphanedContents() == 2)
      #expect(try Storage.shared.cleanupOrphanedContents() == 0)
      #expect(live.item.contents == [liveContent])
      try assertStorageCounts(items: 1, contents: 1)
    }

    @Test("Reload keeps the active filter and selected history item")
    func reloadKeepsFilterAndSelection() async throws {
      history.add(historyItem("ordinary text"))
      let selected = history.add(historyItem("https://example.com/first"))
      history.add(historyItem("https://example.com/second"))
      history.activeFilter = .links
      defer { history.activeFilter = .all }
      AppState.shared.navigator.select(item: selected)
      try await history.load()
      #expect(history.items.map(\.title) == ["https://example.com/second", "https://example.com/first"])
      #expect(AppState.shared.navigator.leadHistoryItem === history.items.last)
    }

    @Test("Assigning a shortcut moves a filtered item into pinned results")
    func assigningPinRefreshesResults() {
      let link = history.add(historyItem("https://example.com"))
      history.activeFilter = .links
      defer { history.activeFilter = .all }
      history.updatePin(link.item, to: "b")
      #expect(history.pinnedItems == [link])
      #expect(history.unpinnedItems.isEmpty)
    }

    @Test("Editing an item refreshes active filter and advances selection when hidden")
    func editingItemRefreshesFilterAndSelection() {
      let remaining = history.add(historyItem("https://example.com/keep"))
      let edited = history.add(historyItem("https://example.com/edit"))
      history.activeFilter = .links
      defer { history.activeFilter = .all }

      AppState.shared.navigator.select(item: edited)
      edited.item.title = "plain note"
      edited.item.contents[0].replacePayload(type: NSPasteboard.PasteboardType.string.rawValue,
                                             value: "plain note".data(using: .utf8))
      edited.refreshAfterEdit()
      history.refreshAfterEdit()

      #expect(history.unpinnedItems == [remaining])
      #expect(AppState.shared.navigator.leadHistoryItem == remaining)
    }

    @Test("Special symbol title updates include items hidden by active filter")
    func specialSymbolsUpdateHiddenItems() {
      let savedShowSpecialSymbols = Defaults[.showSpecialSymbols]
      defer {
        Defaults[.showSpecialSymbols] = savedShowSpecialSymbols
        history.activeFilter = .all
      }

      Defaults[.showSpecialSymbols] = false
      let hidden = history.add(historyItem("line1\nline2"))
      history.add(historyItem("https://example.com"))
      history.activeFilter = .links

      Defaults[.showSpecialSymbols] = true
      history.updateTitlesForSpecialSymbols()

      #expect(hidden.title == "line1⏎line2")
    }

    @Test("hasPinnedItems stays true when active filter hides pinned entries")
    func hasPinnedItemsIgnoresFilter() {
      let pinned = history.add(historyItem("ordinary text"))
      history.togglePin(pinned)
      history.activeFilter = .links
      defer { history.activeFilter = .all }

      #expect(history.pinnedItems.isEmpty)
      #expect(history.hasPinnedItems)
    }

    @Test("Reload clears stale hover target and preserves footer focus during multi-select")
    func reloadCleansNavigationState() async throws {
      let first = history.add(historyItem("first"))
      let second = history.add(historyItem("second"))
      let navigator = AppState.shared.navigator

      navigator.select(item: first)
      navigator.addToSelection(item: second)
      navigator.hoverSelectionWhileKeyboardNavigating = first.id
      if let footerItem = AppState.shared.footer.items.first {
        navigator.selectWithoutScrolling(footerItem: footerItem)
      }

      try await history.load()

      #expect(navigator.hoverSelectionWhileKeyboardNavigating == nil)
      #expect(navigator.selection.count == 2)
      #expect(AppState.shared.footer.selectedItem != nil)
      #expect(navigator.leadHistoryItem == nil)

      navigator.select(item: nil)
    }

    @Test("Context menu builds single-item and multi-select actions without Clear All")
    func contextMenuActions() {
      let link = history.add(historyItem("https://example.com"))
      let text = history.add(historyItem("plain note"))
      let appState = AppState.shared

      appState.navigator.select(item: link)
      let singleMenu = HistoryItemContextMenuBuilder.buildMenu(for: link, appState: appState)
      let singleTitles = singleMenu.items.compactMap { $0.isSeparatorItem ? nil : $0.title }
      let chinese = Bundle.main.preferredLocalizations.first == "zh-Hans"
      if chinese {
        #expect(singleTitles == ["粘贴", "粘贴为纯文本", "复制", "置顶", "编辑…", "打开链接", "删除"])
      } else {
        #expect(singleTitles == ["Paste", "Paste Without Formatting", "Copy", "Pin", "Edit…", "Open Link", "Delete"])
      }

      appState.navigator.addToSelection(item: text)
      let multiMenu = HistoryItemContextMenuBuilder.buildMenu(for: link, appState: appState)
      let multiTitles = multiMenu.items.compactMap { $0.isSeparatorItem ? nil : $0.title }
      if chinese {
        #expect(multiTitles == ["全部粘贴（2 项）", "粘贴队列（2 项）", "复制（2 项）", "置顶（2 项）", "删除（2 项）"])
      } else {
        #expect(multiTitles == ["Paste All (2)", "Paste Queue (2)", "Copy (2)", "Pin (2)", "Delete (2 items)"])
      }

      history.togglePin(link)
      appState.navigator.select(item: link)
      appState.navigator.addToSelection(item: text)
      let mixedMenu = HistoryItemContextMenuBuilder.buildMenu(for: link, appState: appState)
      let pinItem = mixedMenu.items.first { $0.title == (chinese ? "置顶（2 项）" : "Pin (2)") }
      #expect(pinItem?.isEnabled == false)

      appState.beginEditing(text)
      #expect(appState.isEditingItem)
      #expect(appState.suppressPopupAutoClose)
      appState.finishEditing()
      #expect(!appState.isEditingItem)
    }

    @Test("Reassigning one duplicate pin preserves original pin order for the remaining item")
    func updateDuplicatePinPreservesOrder() async throws {
      let first = historyItem("first")
      let second = historyItem("second")
      first.pin = "b"
      second.pin = "b"
      Defaults[.pinOrder] = PinOrder(pins: ["b", "f"])
      try Storage.shared.context.save()

      try await history.load()
      history.updatePin(first, to: "g")

      #expect(Defaults[.pinOrder].pins.contains("b"))
      #expect(Defaults[.pinOrder].pins.contains("g"))
    }

    @Test("Toggling pin while type filter is active refreshes filtered lists")
    func togglingPinWhileFilterIsActive() {
      let item = history.add(historyItem("https://example.com"))
      history.activeFilter = .links
      #expect(history.unpinnedItems == [item])
      #expect(history.pinnedItems.isEmpty)

      history.togglePin(item)
      #expect(history.pinnedItems == [item])
      #expect(history.unpinnedItems.isEmpty)

      history.togglePin(item)
      #expect(history.unpinnedItems == [item])
      #expect(history.pinnedItems.isEmpty)
      history.activeFilter = .all
    }

    @Test("Supported pins exclude reserved Cmd+C and Cmd+P shortcuts")
    func supportedPinsExcludeReservedShortcuts() {
      #expect(!HistoryItem.supportedPins.contains("c"))
      #expect(!HistoryItem.supportedPins.contains("p"))
    }

    @Test("Throttler runs first invocation without minimumDelay stall")
    func throttlerRunsImmediatelyOnFirstCall() async {
      let throttler = Throttler(minimumDelay: 0.5)
      let start = ContinuousClock.now
      await withCheckedContinuation { continuation in
        throttler.throttle {
          continuation.resume()
        }
      }
      let elapsed = start.duration(to: .now)
      #expect(elapsed < .milliseconds(150))
    }

    @Test("Clear history shortcuts map for delete and forwardDelete")
    func clearHistoryShortcuts() {
      #expect(KeyChord(.delete, [.command, .option]) == .clearHistory)
      #expect(KeyChord(.forwardDelete, [.command, .option]) == .clearHistory)
      #expect(KeyChord(.delete, [.command, .option, .shift]) == .clearHistoryAll)
      #expect(KeyChord(.forwardDelete, [.command, .option, .shift]) == .clearHistoryAll)
    }

    @Test("Clearing history keeps the panel open and ready for the next copy")
    func clearKeepsPanelOpen() throws {
      let state = AppState.shared
      let panel = try #require(state.appDelegate?.panel)
      let savedSuppress = Defaults[.suppressClearAlert]
      defer {
        panel.close()
        Defaults[.suppressClearAlert] = savedSuppress
        history.activeFilter = .all
        history.searchQuery = ""
      }

      panel.open()
      #expect(panel.isPresented && panel.isVisible)
      let pinned = history.add(historyItem("keep"))
      history.togglePin(pinned)
      let unpinned = history.add(historyItem("drop"))
      history.activeFilter = .text
      history.searchQuery = "drop"
      state.navigator.isManualMultiSelect = true
      history.pasteStack = PasteStack(items: [unpinned, pinned], modifierFlags: [])

      Defaults[.suppressClearAlert] = false
      state.requestClearHistory(includePinned: false)
      state.confirmPendingClearHistory()
      #expect(panel.isPresented && panel.isVisible)
      #expect(!history.isFiltering)
      #expect(history.pasteStack == nil)
      #expect(!state.navigator.isMultiSelectInProgress)
      #expect(state.navigator.leadHistoryItem == pinned)
      #expect(history.items.toArray() == [pinned])

      Defaults[.suppressClearAlert] = true
      state.requestClearHistory(includePinned: true)
      #expect(panel.isPresented && panel.isVisible)
      #expect(state.pendingClearConfirmation == nil)
      #expect(state.navigator.selection.isEmpty)
      #expect(state.navigator.leadHistoryItem == nil)
      #expect(history.totalCount == 0)
      let next = history.add(historyItem("next"))
      #expect(state.navigator.leadHistoryItem == next)
      #expect(panel.isPresented && panel.isVisible)
    }

    @Test("Clearing from the background cancels the next queued copy without opening the panel")
    func clearCancelsDelayedCopy() async throws {
      let state = AppState.shared
      let first = history.add(historyItem("one"))
      let second = history.add(historyItem("two"))
      history.pasteStack = PasteStack(items: [first, second], modifierFlags: [])
      history.handlePasteStack()
      try history.clearAll()
      let changeCount = Clipboard.shared.pasteboard.changeCount
      try await Task.sleep(for: .milliseconds(200))
      #expect(history.pasteStack == nil)
      #expect(Clipboard.shared.pasteboard.changeCount == changeCount)
      #expect(state.popup.isClosed())
    }

    @Test("Pressing Enter on an empty list does not overwrite the system clipboard")
    func emptyListSelectDoesNotOverwritePasteboard() throws {
      let state = AppState.shared
      let savedClearSystemClipboard = Defaults[.clearSystemClipboard]
      defer {
        Defaults[.clearSystemClipboard] = savedClearSystemClipboard
        history.searchQuery = ""
      }

      Defaults[.clearSystemClipboard] = false
      try history.clearAll()
      Clipboard.shared.pasteboard.clearContents()
      Clipboard.shared.pasteboard.setString("keep-system-clipboard", forType: .string)
      let changeCount = Clipboard.shared.pasteboard.changeCount

      #expect(state.navigator.selection.isEmpty)
      #expect(state.footer.selectedItem == nil)
      #expect(history.searchQuery.isEmpty)

      state.select(flags: [])
      #expect(Clipboard.shared.pasteboard.changeCount == changeCount)
      #expect(Clipboard.shared.pasteboard.string(forType: .string) == "keep-system-clipboard")

      history.searchQuery = "typed-fallback"
      state.select(flags: [])
      #expect(Clipboard.shared.pasteboard.string(forType: .string) == "typed-fallback")
      #expect(history.searchQuery.isEmpty)
    }

    @Test("Clearing history dismisses editing only when the edited item was removed")
    func clearDismissesDeletedEditingItemOnly() throws {
      let state = AppState.shared
      defer {
        state.finishEditing()
      }

      let pinned = history.add(historyItem("keep"))
      history.togglePin(pinned)
      let unpinned = history.add(historyItem("drop"))

      state.beginEditing(pinned)
      try history.clear()
      #expect(state.editingItem == pinned)

      let unpinned2 = history.add(historyItem("drop-again"))
      state.beginEditing(unpinned2)
      try history.clear()
      #expect(state.editingItem == nil)
      _ = unpinned

      state.beginEditing(pinned)
      try history.clearAll()
      #expect(state.editingItem == nil)
    }

    @Test("requestClearHistory supports inline confirmation and suppressed mode")
    func requestClearHistoryInlineAndSuppressed() {
      let savedSuppress = Defaults[.suppressClearAlert]
      defer {
        Defaults[.suppressClearAlert] = savedSuppress
        AppState.shared.cancelPendingClearHistory()
      }

      Defaults[.suppressClearAlert] = false
      let pinned = history.add(historyItem("keep"))
      history.togglePin(pinned)
      history.add(historyItem("drop"))

      AppState.shared.requestClearHistory(includePinned: false)
      #expect(AppState.shared.pendingClearConfirmation == .unpinned)
      #expect(history.items.count == 2)

      AppState.shared.cancelPendingClearHistory()
      #expect(AppState.shared.pendingClearConfirmation == nil)
      #expect(history.items.count == 2)

      AppState.shared.requestClearHistory(includePinned: false)
      AppState.shared.confirmPendingClearHistory()
      #expect(AppState.shared.pendingClearConfirmation == nil)
      #expect(history.items.toArray() == [pinned])

      Defaults[.suppressClearAlert] = true
      AppState.shared.requestClearHistory(includePinned: true)
      #expect(history.items.toArray().isEmpty)
    }

    @Test("Compresses stored TIFF images losslessly and removes redundant TIFFs")
    func compressesStoredTIFFImages() throws {
      let rep = try #require(NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: 96,
        pixelsHigh: 96,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .calibratedRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
      ))
      let tiffData = try #require(rep.tiffRepresentation(using: .none, factor: 0))
      let pngData = try #require(rep.representation(using: .png, properties: [:]))

      let tiffOnly = HistoryItem(contents: [
        HistoryItemContent(type: NSPasteboard.PasteboardType.tiff.rawValue, value: tiffData)
      ])
      let both = HistoryItem(contents: [
        HistoryItemContent(type: NSPasteboard.PasteboardType.tiff.rawValue, value: tiffData),
        HistoryItemContent(type: NSPasteboard.PasteboardType.png.rawValue, value: pngData)
      ])
      Storage.shared.context.insert(tiffOnly)
      Storage.shared.context.insert(both)
      try Storage.shared.context.save()

      let result = try Storage.shared.compressStoredTIFFImages()
      #expect(result.converted == 1)
      #expect(result.removedRedundant == 1)
      #expect(tiffOnly.contents.map(\.type) == [NSPasteboard.PasteboardType.png.rawValue])
      #expect((tiffOnly.contents.first?.value?.count ?? .max) < tiffData.count)
      #expect(both.contents.map(\.type) == [NSPasteboard.PasteboardType.png.rawValue])
    }

    @Test("Releasing preview caches clears full preview while keeping thumbnail")
    func releasePreviewCachesKeepsThumbnails() async throws {
      let image = try #require(NSImage(named: "NSApplicationIcon"))
      let item = HistoryItem(contents: [
        HistoryItemContent(type: NSPasteboard.PasteboardType.tiff.rawValue, value: image.tiffRepresentation)
      ])
      let decorator = history.add(item)
      decorator.ensureThumbnailImage()
      _ = await decorator.thumbnailImageGenerationTask?.result
      _ = await decorator.asyncGetPreviewImage()

      #expect(decorator.thumbnailImage != nil)
      #expect(decorator.previewImage != nil)

      history.releasePreviewCaches()
      #expect(decorator.previewImage == nil)
      #expect(decorator.thumbnailImage != nil)
    }

    @Test("Removing unpersistable contents")
    func removingUnpersistableContents() throws {
      let live = history.add(historyItem("live"))
      live.item.contents.append(HistoryItemContent(
        type: NSPasteboard.PasteboardType.safariWebArchve.rawValue,
        value: Data(repeating: 0x61, count: 1024)
      ))
      try Storage.shared.context.save()

      #expect(try Storage.shared.removeUnpersistableContents() == 1)
      #expect(try Storage.shared.removeUnpersistableContents() == 0)
      #expect(live.item.contents.map(\.type) == [NSPasteboard.PasteboardType.string.rawValue])
      try assertStorageCounts(items: 1, contents: 1)
    }

    @Test("Mouse selection transitions do not trigger forced scrollTarget jumps")
    func mouseSelectionDoesNotForceScroll() {
      let first = history.add(historyItem("first"))
      let second = history.add(historyItem("second"))
      let third = history.add(historyItem("third"))
      let navigator = AppState.shared.navigator

      navigator.select(item: first)
      navigator.scrollTarget = nil
      navigator.isKeyboardNavigating = true
      navigator.hoverSelectionWhileKeyboardNavigating = third.id

      navigator.isKeyboardNavigating = false
      #expect(navigator.leadHistoryItem?.id == third.id)
      #expect(navigator.scrollTarget == nil)

      navigator.addToSelection(item: second, shouldScroll: false)
      #expect(navigator.selection.count == 2)
      #expect(navigator.scrollTarget == nil)

      navigator.extendSelection(from: first, to: third, isRange: true, shouldScroll: false)
      #expect(navigator.selection.count == 3)
      #expect(navigator.scrollTarget == nil)

      navigator.isManualMultiSelect = false
      navigator.select(item: nil)
    }

    private func assertStorageCounts(
      items: Int,
      contents: Int,
      orphaned: Int = 0,
      fileID: String = #fileID,
      filePath: String = #filePath,
      line: Int = #line,
      column: Int = #column
    ) throws {
      let sourceLocation = SourceLocation(fileID: fileID, filePath: filePath, line: line, column: column)
      let context = Storage.shared.context
      context.processPendingChanges()
      try context.save()
      #expect(
        try context.fetchCount(FetchDescriptor<HistoryItem>()) == items,
        sourceLocation: sourceLocation
      )
      #expect(
        try context.fetchCount(FetchDescriptor<HistoryItemContent>()) == contents,
        sourceLocation: sourceLocation
      )
      #expect(
        try context.fetchCount(FetchDescriptor<HistoryItemContent>(
          predicate: #Predicate { $0.item == nil }
        )) == orphaned,
        sourceLocation: sourceLocation
      )
    }

    private func historyItem(_ value: String, persisted: Bool = true) -> HistoryItem {
      let contents = [
        HistoryItemContent(
          type: NSPasteboard.PasteboardType.string.rawValue,
          value: value.data(using: .utf8)
        )
      ]
      let item = HistoryItem()
      if persisted {
        Storage.shared.context.insert(item)
      }
      item.contents = contents
      item.numberOfCopies = 1
      item.title = item.generateTitle()

      return item
    }
  }
}

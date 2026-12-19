import AppKit
import Testing
import Defaults
@testable import Maccy

extension SharedStateTests {
  // swiftlint:disable type_body_length
  @MainActor
  final class ClipboardTests {
    let clipboard = Clipboard.shared
    let pasteboard = Clipboard.shared.pasteboard
    let image: NSImage
    let coloredString = NSAttributedString(string: "foo",
                                           attributes: [.foregroundColor: NSColor.red])

    let dynamicType = NSPasteboard.PasteboardType(rawValue: "dyn.ah62d4qmxhk4d425try1g44pdsm11g55gsu1e82xnqzv")
    let customType = NSPasteboard.PasteboardType(rawValue: "org.maccy.ConfidentialType")
    let fileURLType = NSPasteboard.PasteboardType.fileURL
    let htmlType = NSPasteboard.PasteboardType.html
    let rtfType = NSPasteboard.PasteboardType.rtf
    let stringType = NSPasteboard.PasteboardType.string
    let tiffType = NSPasteboard.PasteboardType.tiff
    let transientType = NSPasteboard.PasteboardType.transient
    let unknownType = NSPasteboard.PasteboardType(rawValue: "com.apple.AnnotationKit.AnnotationItem")

    let savedEnabledTypes = Defaults[.enabledPasteboardTypes]
    let savedIgnoreEvents = Defaults[.ignoreEvents]
    let savedIgnoreAllAppsExceptListed = Defaults[.ignoreAllAppsExceptListed]
    let savedIgnoredApps = Defaults[.ignoredApps]
    let savedIgnoredPasteboardTypes = Defaults[.ignoredPasteboardTypes]

    init() throws {
      image = try #require(NSImage(named: "NSInfo"))
      Defaults[.ignoreAllAppsExceptListed] = false
      Defaults[.ignoreEvents] = false
      clipboard.clearHooks()
    }

    deinit {
      Defaults[.enabledPasteboardTypes] = savedEnabledTypes
      Defaults[.ignoreEvents] = savedIgnoreEvents
      Defaults[.ignoreOnlyNextEvent] = false
      Defaults[.ignoreAllAppsExceptListed] = savedIgnoreAllAppsExceptListed
      Defaults[.ignoredApps] = savedIgnoredApps
      Defaults[.ignoredPasteboardTypes] = savedIgnoredPasteboardTypes
    }

    @Test("Changes listener and add hooks")
    func changesListenerAndAddHooks() async throws {
      let copies = try await waitForCopies(after: {
        pasteboard.declareTypes([.string], owner: nil)
        pasteboard.setString("bar", forType: .string)
      })
      #expect(copies.count == 1)
    }

    @Test("Polling records each observed generation during a TIFF burst using only the test pasteboard")
    func capturedBurstRecordsEveryPoll() throws {
      try #require(pasteboard.name != NSPasteboard.Name.general)
      let tiff = try #require(image.tiffRepresentation)
      Defaults[.enabledPasteboardTypes] = [.tiff, .png, .string]
      Defaults[.ignoredApps] = []
      Defaults[.ignoredPasteboardTypes] = []
      var expected = [Int]()
      var observed = [Int]()
      clipboard.onNewCopyWithGeneration { _, generation in observed.append(generation) }
      for i in 0..<9 {
        let type: NSPasteboard.PasteboardType = i.isMultiple(of: 2) ? .tiff : .string
        pasteboard.declareTypes([type], owner: nil)
        if type == .tiff {
          #expect(pasteboard.setData(tiff, forType: type))
        } else {
          #expect(pasteboard.setString("synthetic-copy-\(i)", forType: type))
        }
        expected.append(pasteboard.changeCount)
        clipboard.checkForChangesInPasteboard()
      }
      #expect(observed == expected)
    }

    @Test("The same TIFF counts twice in one row across idle and busy encoders", arguments: [true, false])
    func repeatedTIFFAcrossEncoderStates(rawFirst: Bool) async throws {
      let history = History.shared
      try #require(AppDelegate.isTesting && History.isRunningUnitTests)
      try #require(Clipboard.shared.pasteboard.name != NSPasteboard.Name.general)
      try history.clearAll()
      defer { try? history.clearAll() }
      Defaults[.enabledPasteboardTypes] = [.tiff, .png, .string]
      Defaults[.ignoredApps] = []
      Defaults[.ignoredPasteboardTypes] = []
      let rep = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 96, pixelsHigh: 96,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .calibratedRGB, bytesPerRow: 0, bitsPerPixel: 0))
      let tiff = try #require(rep.tiffRepresentation(using: .none, factor: 0))
      var observed = [String]()
      func capture(raw: Bool) async throws {
        let service = Clipboard()
        let board = service.pasteboard
        try #require(board.name != NSPasteboard.Name.general)
        service.onNewCopyWithGeneration { item, generation in
          observed.append(contentsOf: item.contents.map(\.type))
          history.add(item, changeCount: generation)
        }
        let start = observed.count
        board.declareTypes([.tiff], owner: nil)
        #expect(board.setData(tiff, forType: .tiff))
        service.checkForChangesInPasteboard()
        if raw {
          board.declareTypes([.string], owner: nil)
          #expect(board.setString("synthetic interleaving text", forType: .string))
          service.checkForChangesInPasteboard()
          #expect(Array(observed.dropFirst(start)) == [NSPasteboard.PasteboardType.tiff.rawValue,
                                                       NSPasteboard.PasteboardType.string.rawValue])
        } else {
          let deadline = ContinuousClock.now + .seconds(4)
          while observed.count == start && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
          }
          #expect(Array(observed.dropFirst(start)) == [NSPasteboard.PasteboardType.png.rawValue])
        }
      }
      try await capture(raw: rawFirst)
      try await history.load()
      try await capture(raw: !rawFirst)
      #expect(history.totalCount == 2)
      #expect(history.unpinnedItems.filter(\.item.hasImage).map(\.item.numberOfCopies) == [2])
    }

    @Test("Clear-on-quit cannot repopulate history from a late polling callback")
    func closedClipboardRejectsNewCopies() throws {
      let service = Clipboard()
      let board = service.pasteboard
      try #require(board.name != NSPasteboard.Name.general)
      var received = 0
      service.onNewCopyWithGeneration { _, _ in received += 1 }
      service.stopForTermination()
      let before = service.changeCount
      board.declareTypes([.string], owner: nil)
      #expect(board.setString("late synthetic copy", forType: .string))
      #expect(board.changeCount != before)
      service.restart() // A settings callback may arrive during deferred termination.
      service.checkForChangesInPasteboard()
      #expect(service.changeCount == before)
      #expect(received == 0)
    }

    @Test("Ignore string with only spaces")
    func ignoreStringWithOnlySpaces() async throws {
      let copies = try await waitForCopies(expectingCopy: false, after: {
        pasteboard.declareTypes([.string], owner: nil)
        pasteboard.setString(" ", forType: .string)
      })
      #expect(copies.isEmpty)
    }

    @Test("Ignore string with only newlines")
    func ignoreStringWithOnlyNewlines() async throws {
      let copies = try await waitForCopies(expectingCopy: false, after: {
        pasteboard.declareTypes([.string], owner: nil)
        pasteboard.setString("\n", forType: .string)
      })
      #expect(copies.isEmpty)
    }

    @Test("Does not ignore RTF")
    func doesNotIgnoreRTF() async throws {
      let copies = try await waitForCopies(after: {
        let rtf = NSAttributedString(string: "foo").rtf(
          from: NSRange(0...2),
          documentAttributes: [:]
        )
        pasteboard.declareTypes([.rtf], owner: nil)
        pasteboard.setData(rtf, forType: .rtf)
      })
      #expect(copies.count == 1)
    }

    @Test("Does not ignore HTML")
    func doesNotIgnoreHTML() async throws {
      let copies = try await waitForCopies(after: {
        pasteboard.declareTypes([.html], owner: nil)
        pasteboard.setString("foo", forType: .html)
      })
      #expect(copies.count == 1)
    }

    @Test("Ignore events is enabled")
    func ignoreEventsIsEnabled() async throws {
      Defaults[.ignoreEvents] = true

      let copies = try await waitForCopies(expectingCopy: false, after: {
        pasteboard.declareTypes([.string], owner: nil)
        pasteboard.setString("foo", forType: .string)
      })
      #expect(copies.isEmpty)
    }

    @Test("Ignore only next event is enabled")
    func ignoreOnlyNextEventIsEnabled() async throws {
      Defaults[.ignoreEvents] = true
      Defaults[.ignoreOnlyNextEvent] = true

      let copies = try await waitForCopies(expectingCopy: false, after: {
        pasteboard.declareTypes([.string], owner: nil)
        pasteboard.setString("foo", forType: .string)
      })
      #expect(copies.isEmpty)

      #expect(!Defaults[.ignoreEvents])
      #expect(!Defaults[.ignoreOnlyNextEvent])
    }

    @Test("Ignore application")
    func ignoreApplication() async throws {
      Defaults[.ignoredApps] = [try frontmostAppBundleIdentifier()]

      let copies = try await waitForCopies(expectingCopy: false, after: {
        pasteboard.declareTypes([.string], owner: nil)
        pasteboard.setString("bar", forType: .string)
      })
      #expect(copies.isEmpty)
    }

    @Test("Ignore all applications except")
    func ignoreAllApplicationsExcept() async throws {
      Defaults[.ignoreAllAppsExceptListed] = true
      Defaults[.ignoredApps] = [try frontmostAppBundleIdentifier()]

      let copies = try await waitForCopies(after: {
        pasteboard.declareTypes([.string], owner: nil)
        pasteboard.setString("bar", forType: .string)
      })
      #expect(copies.count == 1)
    }

    @Test("Ignore transient types")
    func ignoreTransientTypes() async throws {
      let copies = try await waitForCopies(expectingCopy: false, after: {
        pasteboard.declareTypes([.string, transientType], owner: nil)
        pasteboard.setString("bar", forType: .string)
      })
      #expect(copies.isEmpty)
    }

    @Test("Ignore custom types")
    func ignoreCustomTypes() async throws {
      Defaults[.ignoredPasteboardTypes] = [customType.rawValue]

      let copies = try await waitForCopies(expectingCopy: false, after: {
        pasteboard.declareTypes([.string, customType], owner: nil)
        pasteboard.setString("bar", forType: .string)
      })
      #expect(copies.isEmpty)
    }

    @Test("Ignore copies with unknown types")
    func ignoreCopiesWithUnknownTypes() async throws {
      let copies = try await waitForCopies(expectingCopy: false, after: {
        pasteboard.declareTypes([unknownType], owner: nil)
        pasteboard.setString(" ", forType: unknownType)
      })
      #expect(copies.isEmpty)
    }

    @Test("Copy")
    func copy() {
      let imageData = image.tiffRepresentation!
      let contents = [
        HistoryItemContent(type: stringType.rawValue, value: "foo".data(using: .utf8)!),
        HistoryItemContent(type: tiffType.rawValue, value: imageData),
        HistoryItemContent(type: fileURLType.rawValue, value: "file://foo.bar".data(using: .utf8)!)
      ]
      let item = HistoryItem()
      Storage.shared.context.insert(item)
      item.contents = contents
      item.application = "com.foo.bar"
      clipboard.copy(item)
      #expect(pasteboard.string(forType: .string) == "foo")
      #expect(pasteboard.data(forType: .tiff) == imageData)
      #expect(pasteboard.string(forType: .fileURL) == "file://foo.bar")
      #expect(pasteboard.string(forType: .fromMaccy) == "")
      #expect(pasteboard.string(forType: .source) == "com.foo.bar")
    }

    @Test("Copy string")
    func copyString() {
      clipboard.copyInMaccy("foo")
      #expect(pasteboard.string(forType: .string) == "foo")
      #expect(pasteboard.string(forType: .source) == NSPasteboard.PasteboardType.fromMaccy.rawValue)
    }

    @Test("Copy without formatting")
    func copyWithoutFormatting() {
      let contents = [
        HistoryItemContent(type: stringType.rawValue, value: "foo".data(using: .utf8)!),
        HistoryItemContent(type: fileURLType.rawValue, value: "file://foo.bar".data(using: .utf8)!),
        HistoryItemContent(type: rtfType.rawValue,
                           value: coloredString.rtf(from: NSRange(location: 0, length: coloredString.length),
                                                    documentAttributes: [:]))
      ]
      let item = HistoryItem()
      Storage.shared.context.insert(item)
      item.contents = contents
      item.application = "com.foo.bar"
      clipboard.copy(item, removeFormatting: true)
      #expect(pasteboard.string(forType: .string) == "foo")
      #expect(pasteboard.string(forType: .fromMaccy) == "")
      #expect(pasteboard.string(forType: .source) == "com.foo.bar")
      #expect(pasteboard.string(forType: .fileURL) == "file://foo.bar")
      #expect(pasteboard.data(forType: .rtf) == nil)
    }

    @Test("Handles items without data")
    func handlesItemsWithoutData() async throws {
      pasteboard.clearContents()

      let copies = try await waitForCopies(after: {
        pasteboard.declareTypes([.fileURL, .string], owner: nil)
        // fileURL is left without data
        pasteboard.setString("bar", forType: .string)
      })
      #expect(copies.count == 1)
    }

    @Test("Merges multiple items")
    func mergesMultipleItems() async throws {
      let item1 = NSPasteboardItem()
      item1.setString("foo", forType: .string)
      let item2 = NSPasteboardItem()
      item2.setData(image.tiffRepresentation!, forType: .tiff)

      let copies = try await waitForCopies(after: {
        pasteboard.clearContents()
        pasteboard.writeObjects([item1, item2])
      })
      let copied = try #require(copies.first)
      #expect(copies.count == 1)
      let storedTypes = Set(copied.contents.map({ $0.type }))
      #expect(storedTypes.contains(stringType.rawValue))
      #expect(storedTypes.contains(tiffType.rawValue) || storedTypes.contains(NSPasteboard.PasteboardType.png.rawValue))
      #expect(copied.hasImage)
    }

    @Test("Losslessly stores single-frame TIFF as PNG without modifying live pasteboard")
    func convertsTIFFToLosslessPNGWithoutTouchingPasteboard() async throws {
      let rep = try #require(NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: 128,
        pixelsHigh: 128,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .calibratedRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
      ))
      rep.size = NSSize(width: 64, height: 64) // 2x Retina (144 DPI)
      for y in 0..<128 {
        for x in 0..<128 {
          rep.setColor(
            NSColor(calibratedRed: CGFloat(x) / 127, green: CGFloat(y) / 127, blue: 0.4, alpha: 1),
            atX: x,
            y: y
          )
        }
      }
      let tiffData = try #require(rep.tiffRepresentation(using: .none, factor: 0))

      let copies = try await waitForCopies(after: {
        pasteboard.clearContents()
        pasteboard.setData(tiffData, forType: .tiff)
      })

      // Live system pasteboard remains completely untouched.
      #expect(pasteboard.data(forType: .tiff) == tiffData)
      #expect(pasteboard.data(forType: .png) == nil)

      let copied = try #require(copies.first)
      let pngContent = try #require(copied.contents.first(where: { $0.type == NSPasteboard.PasteboardType.png.rawValue }))
      let pngData = try #require(pngContent.value)
      #expect(!copied.contents.contains(where: { $0.type == NSPasteboard.PasteboardType.tiff.rawValue }))
      #expect(pngData.count < tiffData.count)

      // Decoded pixels and logical Retina size match bit-for-bit.
      let decodedRep = try #require(NSBitmapImageRep(data: pngData))
      #expect(decodedRep.pixelsWide == 128)
      #expect(decodedRep.pixelsHigh == 128)
      #expect(decodedRep.size == NSSize(width: 64, height: 64))
      #expect(decodedRep.colorAt(x: 10, y: 20) == rep.colorAt(x: 10, y: 20))
      #expect(decodedRep.colorAt(x: 120, y: 95) == rep.colorAt(x: 120, y: 95))
    }

    @Test("Drops redundant TIFF when pasteboard already has PNG")
    func dropsRedundantTIFFWhenPNGPresent() async throws {
      let rep = try #require(NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: 64,
        pixelsHigh: 64,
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

      let copies = try await waitForCopies(after: {
        pasteboard.clearContents()
        let pbItem = NSPasteboardItem()
        pbItem.setData(tiffData, forType: .tiff)
        pbItem.setData(pngData, forType: .png)
        pasteboard.writeObjects([pbItem])
      })

      let copied = try #require(copies.first)
      #expect(copied.contents.map(\.type) == [NSPasteboard.PasteboardType.png.rawValue])
      #expect(copied.contents.first?.value == pngData)
    }

    @Test("Removes disabled types")
    func removesDisabledTypes() async throws {
      Defaults[.enabledPasteboardTypes] = [.fileURL]

      let item = NSPasteboardItem()
      item.setString("foo", forType: .string)
      item.setData(image.tiffRepresentation!, forType: .tiff)
      item.setData("file://foo.bar".data(using: .utf8)!, forType: .fileURL)

      let copies = try await waitForCopies(after: {
        pasteboard.clearContents()
        pasteboard.writeObjects([item])
      })
      let copied = try #require(copies.first)
      #expect(copies.count == 1)
      #expect(copied.contents.map({ $0.type }) == [fileURLType.rawValue])
    }

    @Test("Removes dynamic types")
    func removesDynamicTypes() async throws {
      let item = NSPasteboardItem()
      item.setString("foo", forType: .string)
      item.setData("".data(using: .utf8)!, forType: dynamicType)

      let copies = try await waitForCopies(after: {
        pasteboard.clearContents()
        pasteboard.writeObjects([item])
      })
      let copied = try #require(copies.first)
      #expect(copies.count == 1)
      #expect(copied.contents.map({ $0.type }) == [stringType.rawValue])
    }

    @Test("Does not store Safari web archive")
    func doesNotStoreSafariWebArchive() async throws {
      let webArchive = NSPasteboard.PasteboardType.safariWebArchve

      let item = NSPasteboardItem()
      item.setString("hello from safari", forType: .string)
      item.setData(Data(repeating: 0x61, count: 1024 * 1024), forType: webArchive)

      let copies = try await waitForCopies(after: {
        pasteboard.clearContents()
        pasteboard.writeObjects([item])
      })
      let copied = try #require(copies.first)
      #expect(copies.count == 1)
      #expect(Set(copied.contents.map(\.type)) == [stringType.rawValue])
    }

    private func waitForCopies(expectingCopy: Bool = true, after trigger: () -> Void) async throws -> [HistoryItem] {
      var copies: [HistoryItem] = []
      clipboard.onNewCopy { copies.append($0) }
      clipboard.start()
      trigger()
      let deadline = ContinuousClock.now + .seconds(2)
      while (!expectingCopy || copies.isEmpty) && ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(50))
      }
      return copies
    }

    private func frontmostAppBundleIdentifier() throws -> String {
      guard let bundleIdentifier = NSWorkspace.shared.frontmostApplication?.bundleIdentifier else {
        try Test.cancel("No frontmost application to attribute a copy to")
      }

      return bundleIdentifier
    }
  }
  // swiftlint:enable type_body_length
}

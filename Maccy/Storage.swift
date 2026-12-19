import AppKit.NSImage
import AppKit.NSPasteboard
import Foundation
import SwiftData

@MainActor
class Storage {
  static let shared = Storage()

  var container: ModelContainer
  var context: ModelContext { container.mainContext }
  var size: String {
    guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).allValues.first?.value as? Int64, size > 1 else {
      return ""
    }

    return ByteCountFormatter().string(fromByteCount: size)
  }

  private let url = URL.applicationSupportDirectory.appending(path: "Maccy/Storage.sqlite")

  init() {
    var config = ModelConfiguration(url: url)

    #if DEBUG
    if AppDelegate.isTesting {
      config = ModelConfiguration(isStoredInMemoryOnly: true)
    }
    #endif

    do {
      container = try ModelContainer(for: HistoryItem.self, configurations: config)
    } catch let error {
      fatalError("Cannot load database: \(error.localizedDescription).")
    }
  }

  func cleanupOrphanedContents() throws -> Int {
    let descriptor = FetchDescriptor<HistoryItemContent>(
      predicate: #Predicate { $0.item == nil }
    )
    let count = try context.fetchCount(descriptor)
    guard count > 0 else {
      return 0
    }

    try context.delete(
      model: HistoryItemContent.self,
      where: #Predicate { $0.item == nil }
    )
    context.processPendingChanges()
    try context.save()

    return count
  }

  func removeUnpersistableContents() throws -> Int {
    let contents = try context.fetch(FetchDescriptor<HistoryItemContent>())
    let unwanted = contents.filter {
      !Clipboard.shared.isPersistable(NSPasteboard.PasteboardType($0.type))
    }

    guard !unwanted.isEmpty else {
      return 0
    }

    unwanted.forEach(context.delete)
    context.processPendingChanges()
    try context.save()

    return unwanted.count
  }

  // Titles stored before the sanitization in `HistoryItem.generateTitle()` may
  // contain scalars that hang CoreText on macOS 26. Such an item makes Maccy
  // spin at 100% CPU on every launch without ever drawing its window, so the
  // store has to be healed before the history is first rendered.
  // See https://github.com/p0deje/Maccy/issues/1520.
  func sanitizeTitles() throws -> Int {
    let items = try context.fetch(FetchDescriptor<HistoryItem>())
    var count = 0

    for item in items where item.title.containsScalarsUnsafeForTitleLayout {
      item.title = item.title.removingScalarsUnsafeForTitleLayout()
      count += 1
    }

    guard count > 0 else {
      return 0
    }

    context.processPendingChanges()
    try context.save()

    return count
  }

  /// Losslessly converts stored single-frame TIFF blobs to PNG (and drops redundant TIFFs when PNG exists).
  func compressStoredTIFFImages() throws -> (converted: Int, removedRedundant: Int) {
    let tiffType = NSPasteboard.PasteboardType.tiff.rawValue
    let pngType = NSPasteboard.PasteboardType.png.rawValue
    let descriptor = FetchDescriptor<HistoryItemContent>(
      predicate: #Predicate { $0.type == tiffType }
    )
    let tiffContents = try context.fetch(descriptor)
    guard !tiffContents.isEmpty else {
      return (0, 0)
    }

    var converted = 0
    var removedRedundant = 0

    for content in tiffContents {
      if let item = content.item,
         item.contents.contains(where: { $0.type == pngType && !($0.value?.isEmpty ?? true) }) {
        context.delete(content)
        removedRedundant += 1
      } else if let tiffData = content.value,
                let pngData = NSImage.pngData(from: tiffData),
                pngData.count < tiffData.count {
        content.replacePayload(type: pngType, value: pngData, convertedTIFFSource: TIFFSourceIdentity.make(tiffData))
        converted += 1
      }
    }

    guard converted > 0 || removedRedundant > 0 else {
      return (0, 0)
    }

    context.processPendingChanges()
    try context.save()
    return (converted, removedRedundant)
  }
}

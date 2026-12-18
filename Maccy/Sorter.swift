import AppKit
import Defaults

// swiftlint:disable identifier_name
// swiftlint:disable type_name
class Sorter {
  enum By: String, CaseIterable, Identifiable, CustomStringConvertible, Defaults.Serializable {
    case firstCopiedAt
    case lastCopiedAt
    case numberOfCopies

    var id: Self { self }

    var description: String {
      switch self {
      case .firstCopiedAt:
        return NSLocalizedString("FirstCopiedAt", tableName: "StorageSettings", comment: "")
      case .lastCopiedAt:
        return NSLocalizedString("LastCopiedAt", tableName: "StorageSettings", comment: "")
      case .numberOfCopies:
        return NSLocalizedString("NumberOfCopies", tableName: "StorageSettings", comment: "")
      }
    }

    var shortTitle: String {
      switch self {
      case .firstCopiedAt:
        return NSLocalizedString("FirstCopiedAtShort", tableName: "StorageSettings", value: "Order Locked", comment: "")
      case .lastCopiedAt:
        return NSLocalizedString("LastCopiedAtShort", tableName: "StorageSettings", value: "Recent First", comment: "")
      case .numberOfCopies:
        return NSLocalizedString("NumberOfCopiesShort", tableName: "StorageSettings", value: "Most Used", comment: "")
      }
    }

    var detailDescription: String {
      switch self {
      case .firstCopiedAt:
        return NSLocalizedString(
          "FirstCopiedAtDescription",
          tableName: "StorageSettings",
          value: "Pasting an item keeps its exact position in the list — ideal for pasting multiple items in order.",
          comment: ""
        )
      case .lastCopiedAt:
        return NSLocalizedString(
          "LastCopiedAtDescription",
          tableName: "StorageSettings",
          value: "Pasting or re-copying an item moves it to the top of the list.",
          comment: ""
        )
      case .numberOfCopies:
        return NSLocalizedString(
          "NumberOfCopiesDescription",
          tableName: "StorageSettings",
          value: "Items you paste or copy most frequently stay near the top.",
          comment: ""
        )
      }
    }

    var symbolName: String {
      switch self {
      case .firstCopiedAt:
        return "lock.fill"
      case .lastCopiedAt:
        return "clock.arrow.circlepath"
      case .numberOfCopies:
        return "chart.bar.fill"
      }
    }
  }

  func sort(_ items: [HistoryItem], by: By = Defaults[.sortBy]) -> [HistoryItem] {
    let sortedUnpinned = items
      .filter { $0.pin == nil }
      .sorted(by: { isBefore($0, $1, by) })

    let pinnedItems = items.filter { $0.pin != nil }
    let pinOrder = Defaults[.pinOrder].pins

    // Stable sorting preserves every item even if an older store contains duplicate pin keys.
    var ranks: [String: Int] = [:]
    for (index, pin) in pinOrder.enumerated() where ranks[pin] == nil {
      ranks[pin] = index
    }
    let orderedPinned = pinnedItems.sorted {
      (ranks[$0.pin ?? ""] ?? .max) < (ranks[$1.pin ?? ""] ?? .max)
    }

    switch Defaults[.pinTo] {
    case .top:
      return orderedPinned + sortedUnpinned
    case .bottom:
      return sortedUnpinned + orderedPinned
    }
  }

  func isBefore(_ lhs: HistoryItem, _ rhs: HistoryItem, _ by: By) -> Bool {
    switch by {
    case .firstCopiedAt:
      return lhs.firstCopiedAt > rhs.firstCopiedAt
    case .numberOfCopies:
      return lhs.numberOfCopies > rhs.numberOfCopies
    default:
      return lhs.lastCopiedAt > rhs.lastCopiedAt
    }
  }

}
// swiftlint:enable identifier_name
// swiftlint:enable type_name

// Stable destination after exactly one key changed in an otherwise sorted array.
// Earlier ties stay before the updated value and later ties stay after it.
nonisolated func stableDestination<T>(in rows: [T], at index: Int, before: (T, T) -> Bool) -> Int {
  let value = rows[index]
  var low: Int, high: Int
  if index > 0 && before(value, rows[index - 1]) {
    low = 0
    high = index
    while low < high {
      let mid = low + (high - low) / 2
      if before(value, rows[mid]) { high = mid } else { low = mid + 1 }
    }
    return low
  }
  if index + 1 < rows.count && before(rows[index + 1], value) {
    low = index + 1
    high = rows.count
    while low < high {
      let mid = low + (high - low) / 2
      if before(rows[mid], value) { low = mid + 1 } else { high = mid }
    }
    return low - 1
  }
  return index
}

import AppKit
import Defaults
@preconcurrency import Fuse

class Search {
  enum Mode: String, CaseIterable, Identifiable, CustomStringConvertible, Defaults.Serializable {
    case exact
    case fuzzy
    case regexp
    case mixed

    var id: Self { self }

    var description: String {
      switch self {
      case .exact:
        return NSLocalizedString("Exact", tableName: "GeneralSettings", comment: "")
      case .fuzzy:
        return NSLocalizedString("Fuzzy", tableName: "GeneralSettings", comment: "")
      case .regexp:
        return NSLocalizedString("Regex", tableName: "GeneralSettings", comment: "")
      case .mixed:
        return NSLocalizedString("Mixed", tableName: "GeneralSettings", comment: "")
      }
    }
  }

  struct SearchResult: Equatable {
    var score: Double?
    var object: Searchable
    var ranges: [Range<String.Index>] = []
  }

  typealias Searchable = HistoryItemDecorator

  private let fuse = Fuse(threshold: 0.7) // threshold found by trial-and-error

  // User-edited titles need not respect the generated-title size limit.
  // Don't walk a large Unicode suffix just to decide whether to discard it.
  nonisolated static func fuzzySearchText(_ title: String) -> String {
    let limit = 5_000
    guard title.utf8.count > limit,
          let end = title.index(title.startIndex, offsetBy: limit, limitedBy: title.endIndex),
          end != title.endIndex else { return title }
    return String(title[..<end])
  }

  // Fuse 1.x stores a Bitap pattern in a single Int. For a longer pasted
  // query, search the entire phrase literally; truncating could match a row
  // whose suffix differs. Count graphemes, as Fuse does, not UTF-8 bytes.
  private func supportsFuzzyMatch(_ query: String) -> Bool {
    query.prefix(Int.bitWidth + 1).count <= Int.bitWidth
  }

  func search(string: String, within: [Searchable]) -> [SearchResult] {
    guard !string.isEmpty else {
      return within.map { SearchResult(object: $0) }
    }

    switch Defaults[.searchMode] {
    case .mixed:
      return mixedSearch(string: string, within: within)
    case .regexp:
      return simpleSearch(string: string, within: within, options: .regularExpression)
    case .fuzzy:
      return supportsFuzzyMatch(string)
        ? fuzzySearch(string: string, within: within)
        : simpleSearch(string: string, within: within, options: .caseInsensitive)
    default:
      return simpleSearch(string: string, within: within, options: .caseInsensitive)
    }
  }

  private func fuzzySearch(string: String, within: [Searchable]) -> [SearchResult] {
    guard let pattern = fuse.createPattern(from: string) else {
      return []
    }

    let count = within.count
    if count < 32 {
      return within
        .compactMap { fuzzySearch(for: pattern, in: $0.title, of: $0) }
        .sorted { ($0.score ?? 0) < ($1.score ?? 0) }
    }

    // Parallelize Bitap fuzzy matching across CPU cores for large histories.
    let titles = within.map(\.title)
    var rawMatches = [(score: Double, ranges: [CountableClosedRange<Int>])?](repeating: nil, count: count)
    nonisolated(unsafe) let fuse = self.fuse

    rawMatches.withUnsafeMutableBufferPointer { buffer in
      guard let base = buffer.baseAddress else { return }
      nonisolated(unsafe) let outPtr = base
      DispatchQueue.concurrentPerform(iterations: count) { index in
        let title = titles[index]
        guard !title.isEmpty else { return }
        outPtr[index] = fuse.search(pattern, in: Self.fuzzySearchText(title))
      }
    }

    var results: [SearchResult] = []
    results.reserveCapacity(count / 4)
    for index in 0..<count {
      guard let match = rawMatches[index] else { continue }
      let title = titles[index]
      let startIndex = title.startIndex
      results.append(SearchResult(
        score: match.score,
        object: within[index],
        ranges: match.ranges.map {
          let lower = title.index(startIndex, offsetBy: $0.lowerBound)
          let upper = title.index(startIndex, offsetBy: $0.upperBound + 1)
          return lower..<upper
        }
      ))
    }

    results.sort { ($0.score ?? 0) < ($1.score ?? 0) }
    return results
  }

  private func fuzzySearch(
    for pattern: Fuse.Pattern,
    in searchString: String,
    of item: Searchable
  ) -> SearchResult? {
    guard !searchString.isEmpty else { return nil }

    guard let fuzzyResult = fuse.search(pattern, in: Self.fuzzySearchText(searchString)) else {
      return nil
    }

    let startIndex = searchString.startIndex
    return SearchResult(
      score: fuzzyResult.score,
      object: item,
      ranges: fuzzyResult.ranges.map {
        let lowerBound = searchString.index(startIndex, offsetBy: $0.lowerBound)
        let upperBound = searchString.index(startIndex, offsetBy: $0.upperBound + 1)
        return lowerBound..<upperBound
      }
    )
  }

  private func simpleSearch(
    string: String,
    within: [Searchable],
    options: NSString.CompareOptions
  ) -> [SearchResult] {
    if options == .regularExpression {
      guard let regex = try? NSRegularExpression(pattern: string) else {
        return []
      }
      return within.compactMap { item in
        let title = item.title
        let fullRange = NSRange(title.startIndex..., in: title)
        guard let match = regex.firstMatch(in: title, range: fullRange),
              let swiftRange = Range(match.range, in: title) else {
          return nil
        }
        return SearchResult(object: item, ranges: [swiftRange])
      }
    }

    return within.compactMap { item in
      guard let range = item.title.range(of: string, options: options) else { return nil }
      return SearchResult(object: item, ranges: [range])
    }
  }

  private func mixedSearch(string: String, within: [Searchable]) -> [SearchResult] {
    var results = simpleSearch(string: string, within: within, options: .caseInsensitive)
    guard results.isEmpty else {
      return results
    }

    results = simpleSearch(string: string, within: within, options: .regularExpression)
    guard results.isEmpty, supportsFuzzyMatch(string) else {
      return results
    }

    return fuzzySearch(string: string, within: within)
  }
}

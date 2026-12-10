// Compile with swiftc -O alongside SizedString.swift and String+UnsafeForTitleLayout.swift.
import Foundation

let paragraphs = [
  "Review the clipboard entry before the meeting. ",
  "会议纪要，复制这段文字后再检查格式。",
  "let duration = end.timeIntervalSince(start)\n",
  "Preview 🚲 café, e\u{301}, and 👩🏽‍💻. "
]
let titles = (0..<2_000).map { index in
  let paragraph = paragraphs[index % paragraphs.count]
  return String(repeating: paragraph, count: 1 + index % 16)
    + String(index) + (index.isMultiple(of: 101) ? "\u{FFFC}" : "")
}
let mixedTexts = titles.enumerated().map { index, value in
  index.isMultiple(of: 41) ? String(repeating: value, count: 400) : value
}

@inline(never) func measure(_ name: String, _ body: () -> Int) {
  var times: [Double] = []
  let expected = body()
  for _ in 0..<11 {
    let start = DispatchTime.now().uptimeNanoseconds
    let result = body()
    let elapsed = DispatchTime.now().uptimeNanoseconds - start
    precondition(result == expected)
    times.append(Double(elapsed) / 1_000_000)
  }
  print(name, "median_ms", times.sorted()[times.count / 2], "checksum", expected)
}

func previewChecksum(_ texts: [String]) -> Int {
  texts.reduce(0) { sum, text in
    let preview = SizedString(text, maxParagraphBytes: 10_000)
    return sum + preview.byteCount + preview.string.utf8.count + (preview.isTruncated ? 1 : 0)
  }
}

measure("title-safety") { titles.reduce(0) { $0 + ($1.containsScalarsUnsafeForTitleLayout ? 1 : 0) } }
measure("short-previews") { previewChecksum(titles) }
measure("mixed-previews") { previewChecksum(mixedTexts) }

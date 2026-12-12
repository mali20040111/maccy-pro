import Cocoa

class About {
  private let subtitle = NSAttributedString(
    string: String(localized: "High-performance split-pane clipboard manager for macOS."),
    attributes: [.foregroundColor: NSColor.secondaryLabelColor]
  )

  private var links: NSMutableAttributedString {
    let repository = "https://github.com/mali20040111/maccy-pro"
    let links = [
      ("GitHub", repository),
      (String(localized: "Releases"), repository + "/releases"),
      (String(localized: "Issues"), repository + "/issues")
    ]
    let string = NSMutableAttributedString()
    for (title, url) in links {
      if string.length > 0 {
        string.append(NSAttributedString(string: " │ ", attributes: [.foregroundColor: NSColor.labelColor]))
      }
      string.append(NSAttributedString(string: title, attributes: [.link: url]))
    }
    return string
  }

  private var credits: NSMutableAttributedString {
    let credits = NSMutableAttributedString()
    credits.append(links)
    credits.append(NSAttributedString(string: "\n\n"))
    credits.append(subtitle)
    credits.setAlignment(.center, range: NSRange(location: 0, length: credits.length))
    return credits
  }

  @objc
  func openAbout(_ sender: NSMenuItem?) {
    NSApp.activate(ignoringOtherApps: true)
    NSApp.orderFrontStandardAboutPanel(options: [.credits: credits])
  }
}

import Cocoa

class About {
  private let subtitle = NSAttributedString(
    string: "High-performance split-pane clipboard manager for macOS.",
    attributes: [.foregroundColor: NSColor.secondaryLabelColor]
  )

  private var links: NSMutableAttributedString {
    let text = "GitHub │ Releases │ Issues"
    let string = NSMutableAttributedString(
      string: text,
      attributes: [.foregroundColor: NSColor.labelColor]
    )
    let nsText = text as NSString
    string.addAttribute(.link, value: "https://github.com/mali20040111/maccy-pro", range: nsText.range(of: "GitHub"))
    string.addAttribute(.link, value: "https://github.com/mali20040111/maccy-pro/releases", range: nsText.range(of: "Releases"))
    string.addAttribute(.link, value: "https://github.com/mali20040111/maccy-pro/issues", range: nsText.range(of: "Issues"))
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

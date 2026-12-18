import SwiftUI
import Defaults
import KeyboardShortcuts
import LaunchAtLogin
import Settings

// Read only the app domain. The inherited global AppleLanguages list means "System Default".
enum AppLanguage: String {
  case system
  case simplifiedChinese = "zh-Hans"
  case english = "en"

  static func read(from defaults: UserDefaults, domain: String) -> Self {
    let languages = defaults.persistentDomain(forName: domain)?["AppleLanguages"] as? [String]
    guard let language = languages?.first else { return .system }
    if language == "en" || language.hasPrefix("en-") { return .english }
    if language.hasPrefix("zh-Hans") || language == "zh-CN" { return .simplifiedChinese }
    return .system
  }

  func save(to defaults: UserDefaults) {
    if self == .system {
      defaults.removeObject(forKey: "AppleLanguages")
    } else {
      defaults.set([rawValue], forKey: "AppleLanguages")
    }
  }
}

struct GeneralSettingsPane: View {
  private static let initialLanguage = AppLanguage.read(
    from: .standard, domain: Bundle.main.bundleIdentifier ?? "org.p0deje.Maccy"
  )
  @State private var language = Self.initialLanguage
  @State private var restarting = false

  private let notificationsURL = URL(
    string: "x-apple.systempreferences:com.apple.preference.notifications?id=\(Bundle.main.bundleIdentifier ?? "")"
  )

  @Default(.searchMode) private var searchMode

  @State private var copyModifier = HistoryItemAction.copy.modifierFlags.description
  @State private var pasteModifier = HistoryItemAction.paste.modifierFlags.description
  @State private var pasteWithoutFormatting = HistoryItemAction.pasteWithoutFormatting.modifierFlags.description

  @State private var updater = SoftwareUpdater()

  var body: some View {
    Settings.Container(contentWidth: 450) {
      Settings.Section(title: "", bottomDivider: true) {
        LaunchAtLogin.Toggle {
          Text("LaunchAtLogin", tableName: "GeneralSettings")
        }
        Toggle(isOn: $updater.automaticallyChecksForUpdates) {
          Text("CheckForUpdates", tableName: "GeneralSettings")
        }
        Button(
          action: { updater.checkForUpdates() },
          label: { Text("CheckNow", tableName: "GeneralSettings") }
        )
      }

      Settings.Section(label: { Text("Language:") }) {
        HStack {
          Picker("", selection: $language) {
            Text("System Default").tag(AppLanguage.system)
            Text(verbatim: "简体中文").tag(AppLanguage.simplifiedChinese)
            Text(verbatim: "English").tag(AppLanguage.english)
          }
          .labelsHidden()
          .accessibilityLabel(Text("Language:"))
          .frame(width: 150)
          .onChange(of: language) { _, value in
            value.save(to: .standard)
          }
          if language != Self.initialLanguage {
            Button("Restart Maccy", action: restart)
          }
        }
        .disabled(restarting)
      }

      Settings.Section(label: { Text("Open", tableName: "GeneralSettings") }) {
        KeyboardShortcuts.Recorder(for: .popup, onChange: { newShortcut in
          if newShortcut == nil {
            // No shortcut is recorded. Remove keys monitor
            AppState.shared.popup.deinitEventsMonitor()
          } else {
            // User is using shortcut. Ensure keys monitor is initialized
            AppState.shared.popup.initEventsMonitor()
          }
        })
          .help(Text("OpenTooltip", tableName: "GeneralSettings"))
          .accessibilityLabel(Text("Open", tableName: "GeneralSettings"))
      }

      Settings.Section(label: { Text("Pin", tableName: "GeneralSettings") }) {
        KeyboardShortcuts.Recorder(for: .pin)
          .help(Text("PinTooltip", tableName: "GeneralSettings"))
          .accessibilityLabel(Text("Pin", tableName: "GeneralSettings"))
      }
      Settings.Section(label: { Text("Delete", tableName: "GeneralSettings") }
      ) {
        KeyboardShortcuts.Recorder(for: .delete)
          .help(Text("DeleteTooltip", tableName: "GeneralSettings"))
          .accessibilityLabel(Text("Delete", tableName: "GeneralSettings"))
      }
      Settings.Section(
        bottomDivider: true,
        label: { Text("ShowPreview", tableName: "GeneralSettings") }
      ) {
        KeyboardShortcuts.Recorder(for: .togglePreview)
          .help(Text("ShowPreviewTooltip", tableName: "GeneralSettings"))
          .accessibilityLabel(Text("ShowPreview", tableName: "GeneralSettings"))
      }

      Settings.Section(
        bottomDivider: true,
        label: { Text("Search", tableName: "GeneralSettings") }
      ) {
        Picker("", selection: $searchMode) {
          ForEach(Search.Mode.allCases) { mode in
            Text(mode.description)
          }
        }
        .labelsHidden()
        .accessibilityLabel(Text("Search", tableName: "GeneralSettings"))
        .frame(width: 180, alignment: .leading)
      }

      Settings.Section(
        bottomDivider: true,
        label: { Text("Behavior", tableName: "GeneralSettings") }
      ) {
        Defaults.Toggle(key: .pasteByDefault) {
          Text("PasteAutomatically", tableName: "GeneralSettings")
        }
        .onChange(refreshModifiers)
        .fixedSize()

        Defaults.Toggle(key: .removeFormattingByDefault) {
          Text("PasteWithoutFormatting", tableName: "GeneralSettings")
        }
        .onChange(refreshModifiers)
        .fixedSize()

        Text(String(
          format: NSLocalizedString("Modifiers", tableName: "GeneralSettings", comment: ""),
          copyModifier, pasteModifier, pasteWithoutFormatting
        ))
        .fixedSize(horizontal: false, vertical: true)
        .foregroundStyle(.gray)
        .controlSize(.small)
      }

      Settings.Section(title: "", bottomDivider: true) {
        Defaults.Toggle(key: .showClipboardContentInNotifications) {
          Text("Show Clipboard Content in Notifications")
        }
        .help(Text("Only show copied content in system notifications when you enable this setting."))

        if let notificationsURL = notificationsURL {
          Link(destination: notificationsURL, label: {
            HStack(spacing: 4) {
              Text("NotificationsAndSounds", tableName: "GeneralSettings")
              Image(systemName: "arrow.up.forward.square").accessibilityHidden(true)
            }
          })
        }
      }

      Settings.Section(title: "") {
        HStack(spacing: 10) {
          Button {
            AppState.shared.openAbout()
          } label: {
            Text(NSLocalizedString("about", value: "About Maccy", comment: ""))
          }

          Button {
            AppState.shared.quit()
          } label: {
            Text(NSLocalizedString("quit", value: "Quit Maccy", comment: ""))
          }

          if let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String {
            Spacer()
            Text("v\(version)")
              .foregroundStyle(.secondary)
              .controlSize(.small)
          }
        }
        .frame(maxWidth: 350)
      }
    }
  }

  private func restart() {
    restarting = true
    KeyboardShortcuts.disable(.popup)
    let configuration = NSWorkspace.OpenConfiguration()
    configuration.createsNewApplicationInstance = true
    // Flush the language override before the new process resolves its main bundle.
    UserDefaults.standard.synchronize()
    Task { @MainActor in
      do {
        _ = try await NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration)
        AppState.shared.appDelegate?.isRestarting = true
        AppState.shared.quit()
      } catch {
        KeyboardShortcuts.enable(.popup)
        restarting = false
        NSApp.presentError(error)
      }
    }
  }

  private func refreshModifiers(_ sender: Sendable) {
    copyModifier = HistoryItemAction.copy.modifierFlags.description
    pasteModifier = HistoryItemAction.paste.modifierFlags.description
    pasteWithoutFormatting = HistoryItemAction.pasteWithoutFormatting.modifierFlags.description
  }
}

#Preview {
  GeneralSettingsPane()
    .environment(\.locale, .init(identifier: "en"))
}

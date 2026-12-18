import SwiftUI
import Defaults

struct IgnoreApplicationsSettingsView: View {
  @Default(.ignoredApps) private var ignoredApps

  @State private var isAdding = false
  @State private var selection: String?

  private var visibleIgnoredApps: [String] {
    var seen = Set<String>()
    return ignoredApps.filter { seen.insert($0).inserted }
  }

  var body: some View {
    VStack(alignment: .leading) {
      List(selection: $selection) {
        ForEach(visibleIgnoredApps, id: \.self) { app in
          if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app) {
            Label(
              title: {
                Text(NSWorkspace.shared.applicationName(url: url))
                  .padding(.horizontal, 5)
              },
              icon: {
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
              }
            ).frame(height: 32).padding(.horizontal, 5)
          } else {
            Label(
              title: { Text(app).padding(.horizontal, 5) },
              icon: { Image(systemName: "questionmark.circle").imageScale(.large) }
            ).frame(height: 32).padding(.horizontal, 5)
          }
        }
      }.onDeleteCommand {
        remove(selection)
      }

      HStack {
        ControlGroup {
          Button { isAdding = true } label: {
            Label { Text("Add Application", tableName: "IgnoreSettings") } icon: { Image(systemName: "plus") }
          }

          Button { remove(selection) } label: {
            Label { Text("Remove Application", tableName: "IgnoreSettings") } icon: { Image(systemName: "minus") }
          }
          .disabled(selection == nil)
        }
        .labelStyle(.iconOnly)
        .frame(width: 50)
        .fileDialogDefaultDirectory(URL(fileURLWithPath: "/Applications", isDirectory: true))
        .fileImporter(
          isPresented: $isAdding,
          allowedContentTypes: [.application]
        ) { result in
          switch result {
          case .success(let appUrl):
            // Sandbox only allows reading apps outside /Applications
            // (e.g. ~/Applications) through the security-scoped URL.
            let isAccessing = appUrl.startAccessingSecurityScopedResource()
            defer {
              if isAccessing {
                appUrl.stopAccessingSecurityScopedResource()
              }
            }

            if let bundle = Bundle(path: appUrl.path),
               let bundleIdentifier = bundle.bundleIdentifier,
               !ignoredApps.contains(bundleIdentifier) {
              ignoredApps.append(bundleIdentifier)
              selection = bundleIdentifier
            }
          case .failure(let error):
            print("Failed to select application: \(error)")
          }
        }

        Defaults.Toggle(key: .ignoreAllAppsExceptListed) {
          Text("IgnoredAllAppsExceptListed", tableName: "IgnoreSettings")
        }
      }

      Text("IgnoredAppsDescription", tableName: "IgnoreSettings")
        .fixedSize(horizontal: false, vertical: true)
        .foregroundStyle(.gray)
        .controlSize(.small)
    }.padding()
  }

  private func remove(_ app: String?) {
    guard let app else { return }

    ignoredApps.removeAll(where: { $0 == app })
    selection = nil
  }
}

#Preview {
  IgnoreApplicationsSettingsView()
    .environment(\.locale, .init(identifier: "en"))
}

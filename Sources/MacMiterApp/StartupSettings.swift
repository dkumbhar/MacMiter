import MacMiterCore
import SwiftUI

struct StartupSettings: View {
    let model: LaunchAtLoginModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(isOn: Binding(get: { model.isRequested }, set: { model.setEnabled($0) })) {
                FeatureLabel("Launch MacMiter at login", .launchAtLogin, size: 25)
            }
                .disabled(model.status == .unavailable)
            switch model.status {
            case .unavailable:
                Text("Open the packaged MacMiter.app to manage this setting.")
                    .font(.caption).foregroundStyle(.secondary)
            case .approvalRequired:
                Text("macOS needs your approval before MacMiter can start at login. Turn on MacMiter in Login Items, then come back.")
                    .font(.caption).foregroundStyle(.secondary)
                Button("Open Login Items…") { model.openSettings() }
            case .off, .enabled:
                Text("MacMiter runs in the menu bar and doesn’t require a Dock icon.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let error = model.errorMessage {
                Text(error).font(.caption).foregroundStyle(.secondary)
                if model.status != .approvalRequired { Button("Open Login Items…") { model.openSettings() } }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(.background, in: RoundedRectangle(cornerRadius: 10))
        .onAppear { model.refresh() }
    }
}

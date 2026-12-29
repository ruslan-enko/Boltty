import AppKit
import SwiftUI

struct AgentInstallButton: View {
  let name: String
  let id: String
  let install: AgentSettingsRow.Install
  let press: () -> Void

  var body: some View {
    if install.isRunning {
      HStack(spacing: 6) {
        ProgressView().controlSize(.mini)
        Text("Installing…")
          .font(BolttyInterfaceTypography.callout)
          .foregroundStyle(.secondary)
      }
    } else {
      Button(install.failure == nil ? String(localized: "Install") : String(localized: "Try Again"), action: press)
      .bolttyQuietButton()
      .help(install.command)
      .accessibilityLabel("Install \(name)")
      .accessibilityIdentifier("boltty.agent.\(id).install")
    }
  }
}

extension AgentInstallButton {
  init(model: BolttyAISettingsModel, agent: AgentId, install: AgentSettingsRow.Install) {
    self.init(name: agent.displayName, id: agent.rawValue, install: install) { model.install(agent) }
  }
}

struct CopyCommandButton: View {
  let command: String
  @State private var copied = false
  @State private var confirmation: CopyConfirmation?

  var body: some View {
    Button {
      let confirmation = confirmation ?? CopyConfirmation { shown in copied = shown }
      self.confirmation = confirmation
      confirmation.copy(command)
    } label: {
      ZStack {
        Text("Copy Command").opacity(copied ? 0 : 1)
        Text("Copied").opacity(copied ? 1 : 0)
      }
    }
    .accessibilityLabel(copied ? Text("Copied") : Text("Copy Command"))
  }
}

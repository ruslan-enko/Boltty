import AppKit
import SwiftUI

struct AgentInstallButton: View {
  @ObservedObject var model: BolttyAISettingsModel
  let agent: AgentId
  let install: AgentSettingsRow.Install

  var body: some View {
    if install.isRunning {
      HStack(spacing: 6) {
        ProgressView().controlSize(.mini)
        Text("Installing…")
          .font(BolttyInterfaceTypography.callout)
          .foregroundStyle(.secondary)
      }
    } else {
      Button(install.failure == nil ? String(localized: "Install") : String(localized: "Try Again")) {
        model.install(agent)
      }
      .bolttyQuietButton()
      .help(install.command)
      .accessibilityLabel("Install \(agent.displayName)")
      .accessibilityIdentifier("boltty.agent.\(agent.rawValue).install")
    }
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

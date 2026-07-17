import AppKit
import SwiftUI

struct HelperContentView: View {
    @ObservedObject var server: HelperServer

    var body: some View {
        Form {
            Section("Connection") {
                LabeledContent("Local network") {
                    Label(
                        server.isRunning ? "Available" : "Stopped",
                        systemImage: server.isRunning ? "checkmark.circle.fill" : "stop.circle"
                    )
                    .foregroundStyle(server.isRunning ? .green : .secondary)
                }
            }

            Section("Pairing") {
                LabeledContent("Code") {
                    HStack(spacing: 10) {
                        Text(server.pairingCode)
                            .font(.system(size: 28, weight: .semibold, design: .monospaced))
                            .textSelection(.enabled)

                        Button {
                            server.refreshPairingCode()
                        } label: {
                            Image(systemName: "arrow.clockwise")
                        }
                        .buttonStyle(.borderless)
                        .help("Generate a new pairing code")
                    }
                }
            }

            Section("Permission") {
                LabeledContent("Accessibility") {
                    Label(
                        server.hasAccessibilityPermission ? "Enabled" : "Required",
                        systemImage: server.hasAccessibilityPermission ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"
                    )
                    .foregroundStyle(server.hasAccessibilityPermission ? .green : .orange)
                }

                if !server.hasAccessibilityPermission {
                    Button {
                        server.requestAccessibilityPermission()
                    } label: {
                        Label("Enable Accessibility", systemImage: "gear")
                    }
                }
            }

            Section("Paired Phones") {
                if server.pairedDeviceNames.isEmpty {
                    Label("No paired phones", systemImage: "iphone.slash")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(server.pairedDeviceNames, id: \.self) { name in
                        Label(name, systemImage: "iphone")
                    }
                }
            }

            Section("Activity") {
                Text(server.status)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Remote Mac Helper")
        .toolbar {
            ToolbarItem {
                Button {
                    server.isRunning ? server.stop() : server.start()
                } label: {
                    Image(systemName: server.isRunning ? "stop.fill" : "play.fill")
                }
                .help(server.isRunning ? "Stop sharing" : "Start sharing")
            }
        }
        .onAppear {
            server.start()
            server.refreshAccessibilityPermission()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            server.refreshAccessibilityPermission()
        }
    }
}

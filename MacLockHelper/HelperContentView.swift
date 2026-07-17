import AppKit
import SwiftUI

struct HelperContentView: View {
    @ObservedObject var server: HelperServer

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Mac Lock Helper")
                        .font(.largeTitle.weight(.semibold))
                    Text(server.isRunning ? "Visible to your iPhone on the local network" : "Stopped")
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Button {
                    server.isRunning ? server.stop() : server.start()
                } label: {
                    Label(server.isRunning ? "Stop" : "Start", systemImage: server.isRunning ? "stop.fill" : "play.fill")
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("Pairing Code")
                    .font(.headline)
                Text(server.pairingCode)
                    .font(.system(size: 46, weight: .bold, design: .monospaced))
                    .textSelection(.enabled)
                Button {
                    server.refreshPairingCode()
                } label: {
                    Label("New Code", systemImage: "arrow.clockwise")
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                Text("Lock Permission")
                    .font(.headline)

                Label(
                    server.hasAccessibilityPermission ? "Accessibility enabled" : "Accessibility required",
                    systemImage: server.hasAccessibilityPermission ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"
                )
                .foregroundStyle(server.hasAccessibilityPermission ? .green : .orange)

                if !server.hasAccessibilityPermission {
                    Button {
                        server.requestAccessibilityPermission()
                    } label: {
                        Label("Enable Accessibility", systemImage: "gear")
                    }
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                Text("Paired Phones")
                    .font(.headline)

                if server.pairedDeviceNames.isEmpty {
                    Text("No phones paired yet.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(server.pairedDeviceNames, id: \.self) { name in
                        HStack {
                            Image(systemName: "iphone")
                            Text(name)
                        }
                    }
                }
            }

            Spacer()

            Text(server.status)
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .padding(24)
        .onAppear {
            server.start()
            server.refreshAccessibilityPermission()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            server.refreshAccessibilityPermission()
        }
    }
}

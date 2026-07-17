import SwiftUI

struct PhoneContentView: View {
    @StateObject private var controller = PhoneController()
    @State private var pairingCode = ""

    var body: some View {
        NavigationStack {
            List {
                Section("Discovered Macs") {
                    if controller.discoveredMacs.isEmpty {
                        Text(controller.isBrowsing ? "Searching on local network..." : "Discovery stopped")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(controller.discoveredMacs) { mac in
                            Button {
                                controller.select(mac)
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(mac.name)
                                        Text(controller.isPaired(mac) ? "Paired" : "Not paired")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if controller.selectedMac?.id == mac.id {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundStyle(.blue)
                                    }
                                }
                            }
                        }
                    }
                }

                if let selectedMac = controller.selectedMac {
                    Section("Selected Mac") {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(selectedMac.name)
                                .font(.headline)
                            Text(selectedMac.endpointSummary)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }

                        if controller.isPaired(selectedMac) {
                            NavigationLink {
                                TrackpadContentView(controller: controller, macName: selectedMac.name)
                            } label: {
                                Label("Use as Trackpad", systemImage: "rectangle.and.hand.point.up.left.fill")
                            }

                            Button(role: .destructive) {
                                Task { await controller.lockSelectedMac() }
                            } label: {
                                Label("Lock Mac", systemImage: "lock.fill")
                            }
                            .disabled(controller.isBusy)
                        } else {
                            TextField("Pairing code shown on Mac", text: $pairingCode)
                                .keyboardType(.numberPad)
                                .textContentType(.oneTimeCode)

                            Button {
                                Task { await controller.pairSelectedMac(code: pairingCode) }
                            } label: {
                                Label("Pair", systemImage: "link")
                            }
                            .disabled(pairingCode.count < 6 || controller.isBusy)
                        }
                    }
                }

                Section("Status") {
                    Text(controller.status)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Remote Mac")
            .toolbar {
                Button {
                    controller.restartBrowsing()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .accessibilityLabel("Refresh")
            }
            .onAppear {
                controller.startBrowsing()
            }
        }
    }
}

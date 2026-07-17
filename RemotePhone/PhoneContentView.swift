import SwiftUI

struct PhoneContentView: View {
    @StateObject private var controller = PhoneController()
    @State private var pairingCode = ""
    @State private var showingUnpairConfirmation = false

    var body: some View {
        NavigationStack {
            List {
                Section("Macs") {
                    if controller.discoveredMacs.isEmpty {
                        ContentUnavailableView {
                            Label("No Macs Found", systemImage: "desktopcomputer")
                        } description: {
                            Text(controller.isBrowsing ? "Searching the local network." : "Discovery is stopped.")
                        }
                    } else {
                        ForEach(controller.discoveredMacs) { mac in
                            Button {
                                controller.select(mac)
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: "desktopcomputer")
                                        .foregroundStyle(.secondary)
                                        .frame(width: 24)

                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(mac.name)
                                            .foregroundStyle(.primary)
                                        Text(controller.isPaired(mac) ? "Paired" : "Not paired")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }

                                    Spacer()

                                    if controller.selectedMac?.id == mac.id {
                                        Image(systemName: "checkmark")
                                            .fontWeight(.semibold)
                                            .foregroundStyle(.tint)
                                    }
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                if let selectedMac = controller.selectedMac {
                    Section(controller.isReauthenticationRequired(selectedMac) ? "Authentication Required" : "Controls") {
                        if controller.isPaired(selectedMac) {
                            NavigationLink {
                                TrackpadContentView(controller: controller)
                            } label: {
                                Label("Trackpad", systemImage: "rectangle.and.hand.point.up.left.fill")
                            }

                            Button(role: .destructive) {
                                Task { await controller.lockSelectedMac() }
                            } label: {
                                Label("Lock Mac", systemImage: "lock.fill")
                            }
                            .disabled(controller.isBusy)

                            Button(role: .destructive) {
                                showingUnpairConfirmation = true
                            } label: {
                                Label("Unpair Mac", systemImage: "link.badge.minus")
                            }
                        } else {
                            if controller.isReauthenticationRequired(selectedMac) {
                                Label {
                                    Text("The saved pairing is no longer valid. Enter the new code shown on the Mac.")
                                        .foregroundStyle(.secondary)
                                } icon: {
                                    Image(systemName: "key.slash")
                                        .foregroundStyle(.orange)
                                }
                            }

                            TextField("Six-digit pairing code", text: $pairingCode)
                                .keyboardType(.numberPad)
                                .textContentType(.oneTimeCode)
                                .onChange(of: pairingCode) {
                                    pairingCode = String(pairingCode.filter(\.isNumber).prefix(6))
                                }

                            Button {
                                Task {
                                    await controller.pairSelectedMac(code: pairingCode)
                                    if controller.isPaired(selectedMac) {
                                        pairingCode = ""
                                    }
                                }
                            } label: {
                                Label(
                                    controller.isReauthenticationRequired(selectedMac) ? "Pair Again" : "Pair with \(selectedMac.name)",
                                    systemImage: "link"
                                )
                            }
                            .disabled(pairingCode.count < 6 || controller.isBusy)
                        }
                    }
                }

                Section("Status") {
                    Label {
                        Text(controller.status)
                            .foregroundStyle(.secondary)
                    } icon: {
                        Image(systemName: controller.isBusy ? "arrow.trianglehead.2.clockwise.rotate.90" : "info.circle")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Remote Mac")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        controller.restartBrowsing()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .accessibilityLabel("Refresh Macs")
                }
            }
            .onAppear {
                controller.startBrowsing()
            }
            .onChange(of: controller.selectedMac?.id) {
                pairingCode = ""
            }
            .onChange(of: controller.reauthenticationMacID) {
                pairingCode = ""
            }
            .confirmationDialog(
                "Unpair \(controller.selectedMac?.name ?? "this Mac")?",
                isPresented: $showingUnpairConfirmation,
                titleVisibility: .visible
            ) {
                Button("Unpair", role: .destructive) {
                    if let mac = controller.selectedMac {
                        controller.unpair(mac)
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("You will need the pairing code from the Mac helper to connect again.")
            }
        }
    }
}

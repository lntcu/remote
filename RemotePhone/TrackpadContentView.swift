import SwiftUI

struct TrackpadContentView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var controller: PhoneController

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: controller.isTrackpadConnected ? "checkmark.circle.fill" : "circle.dotted")
                    .foregroundStyle(controller.isTrackpadConnected ? .green : .secondary)

                Text(controller.trackpadStatus)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)

                Spacer(minLength: 0)
            }

            TrackpadSurface(
                onMove: { x, y in
                    controller.sendTrackpadEvent(.move, deltaX: Int((x * 1.5).rounded()), deltaY: Int((y * 1.5).rounded()))
                },
                onScroll: { x, y in
                    controller.sendTrackpadEvent(.scroll, deltaX: Int(x.rounded()), deltaY: Int(y.rounded()))
                },
                onLeftClick: {
                    controller.sendTrackpadEvent(.leftClick)
                },
                onRightClick: {
                    controller.sendTrackpadEvent(.rightClick)
                }
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay {
                if !controller.isTrackpadConnected {
                    ContentUnavailableView {
                        Label(
                            controller.isTrackpadConnecting ? "Connecting" : authenticationRequired ? "Pair Again" : "Trackpad Unavailable",
                            systemImage: controller.isTrackpadConnecting ? "antenna.radiowaves.left.and.right" : authenticationRequired ? "key.slash" : "wifi.slash"
                        )
                    } description: {
                        if authenticationRequired {
                            Text("Enter the new pairing code shown on the Mac.")
                        }
                    } actions: {
                        if authenticationRequired {
                            Button("Enter Pairing Code") {
                                dismiss()
                            }
                            .buttonStyle(.borderedProminent)
                        }
                    }
                }
            }
            .allowsHitTesting(controller.isTrackpadConnected)

            HStack(spacing: 10) {
                Button {
                    controller.sendTrackpadEvent(.leftClick)
                } label: {
                    Label("Click", systemImage: "cursorarrow.click")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)

                Button {
                    controller.sendTrackpadEvent(.rightClick)
                } label: {
                    Label("Right Click", systemImage: "contextualmenu.and.cursorarrow")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
            .controlSize(.large)
            .disabled(!controller.isTrackpadConnected)
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 12)
        .navigationTitle("Trackpad")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await controller.startTrackpad()
        }
        .onDisappear {
            controller.stopTrackpad()
        }
    }

    private var authenticationRequired: Bool {
        guard let mac = controller.selectedMac else { return false }
        return controller.isReauthenticationRequired(mac)
    }
}

import SwiftUI
import UIKit

struct TrackpadContentView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var controller: PhoneController

    var body: some View {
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
        .navigationTitle("Trackpad")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(action: rotateToLandscape) {
                    Image(systemName: "rectangle.portrait.rotate")
                }
                .accessibilityLabel("Rotate to Landscape")
            }
        }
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

    private func rotateToLandscape() {
        guard let windowScene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive }) else {
            return
        }

        windowScene.requestGeometryUpdate(
            .iOS(interfaceOrientations: .landscapeRight)
        )
    }
}

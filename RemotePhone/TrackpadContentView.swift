import SwiftUI

struct TrackpadContentView: View {
    @ObservedObject var controller: PhoneController
    let macName: String

    var body: some View {
        VStack(spacing: 16) {
            HStack(spacing: 8) {
                Circle()
                    .fill(controller.isTrackpadConnected ? Color.green : Color.orange)
                    .frame(width: 9, height: 9)
                Text(controller.trackpadStatus)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                Spacer()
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
                    ProgressView(controller.isTrackpadConnecting ? "Connecting" : "Disconnected")
                        .padding(16)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
                }
            }
            .allowsHitTesting(controller.isTrackpadConnected)

            HStack(spacing: 12) {
                Button {
                    controller.sendTrackpadEvent(.leftClick)
                } label: {
                    Label("Click", systemImage: "cursorarrow.click")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(!controller.isTrackpadConnected)

                Button {
                    controller.sendTrackpadEvent(.rightClick)
                } label: {
                    Label("Right Click", systemImage: "contextualmenu.and.cursorarrow")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .disabled(!controller.isTrackpadConnected)
            }
            .controlSize(.large)
        }
        .padding(16)
        .navigationTitle(macName)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await controller.startTrackpad()
        }
        .onDisappear {
            controller.stopTrackpad()
        }
    }
}

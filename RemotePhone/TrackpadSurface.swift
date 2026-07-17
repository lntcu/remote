import SwiftUI
import UIKit

struct TrackpadSurface: UIViewRepresentable {
    let onMove: (CGFloat, CGFloat) -> Void
    let onScroll: (CGFloat, CGFloat) -> Void
    let onLeftClick: () -> Void
    let onRightClick: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .secondarySystemBackground
        view.layer.cornerRadius = 8
        view.layer.cornerCurve = .continuous
        view.isMultipleTouchEnabled = true
        view.accessibilityLabel = "Mac trackpad"

        let move = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleMove(_:)))
        move.maximumNumberOfTouches = 1

        let scroll = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleScroll(_:)))
        scroll.minimumNumberOfTouches = 2
        scroll.maximumNumberOfTouches = 2

        let leftClick = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleLeftClick))
        leftClick.numberOfTouchesRequired = 1

        let rightClick = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleRightClick))
        rightClick.numberOfTouchesRequired = 2

        move.delegate = context.coordinator
        scroll.delegate = context.coordinator
        leftClick.delegate = context.coordinator
        rightClick.delegate = context.coordinator

        view.addGestureRecognizer(move)
        view.addGestureRecognizer(scroll)
        view.addGestureRecognizer(leftClick)
        view.addGestureRecognizer(rightClick)
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.parent = self
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: TrackpadSurface

        init(parent: TrackpadSurface) {
            self.parent = parent
        }

        @objc func handleMove(_ recognizer: UIPanGestureRecognizer) {
            guard recognizer.state == .changed else { return }
            let translation = recognizer.translation(in: recognizer.view)
            recognizer.setTranslation(.zero, in: recognizer.view)
            parent.onMove(translation.x, translation.y)
        }

        @objc func handleScroll(_ recognizer: UIPanGestureRecognizer) {
            guard recognizer.state == .changed else { return }
            let translation = recognizer.translation(in: recognizer.view)
            recognizer.setTranslation(.zero, in: recognizer.view)
            parent.onScroll(translation.x, translation.y)
        }

        @objc func handleLeftClick() {
            parent.onLeftClick()
        }

        @objc func handleRightClick() {
            parent.onRightClick()
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            false
        }
    }
}

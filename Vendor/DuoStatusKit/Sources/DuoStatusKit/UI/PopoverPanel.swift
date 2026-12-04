import AppKit

/// Borderless, fully transparent panel that replaces NSPopover so each
/// SwiftUI tile can float as its own glass shape.
@MainActor
final class PopoverPanel: NSPanel {
    var onResignKey: (@MainActor () -> Void)?
    var onCancel: (@MainActor () -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    init(contentViewController: NSViewController) {
        super.init(
            contentRect: .zero,
            styleMask: [.borderless],
            backing: .buffered,
            defer: true
        )
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        setAccessibilitySubrole(.dialog)
        self.contentViewController = contentViewController
    }

    override func resignKey() {
        super.resignKey()
        onResignKey?()
    }

    override func cancelOperation(_ sender: Any?) {
        onCancel?()
    }

    /// Sizes the panel and places it centered under the status item,
    /// clamped to the visible area of the screen.
    func present(below button: NSStatusBarButton, drawnFrame: CGRect?, screen: NSScreen?, size: NSSize) {
        let buttonFrame: CGRect
        if let drawnFrame {
            buttonFrame = drawnFrame
        } else if let buttonWindow = button.window {
            buttonFrame = buttonWindow.convertToScreen(button.convert(button.bounds, to: nil))
        } else {
            return
        }
        present(anchoredTo: buttonFrame, screen: screen, size: size)
    }

    /// External bars may be at either edge of a screen. Keep the panel on-screen.
    func present(anchoredTo anchor: CGRect, screen: NSScreen?, size: NSSize) {
        setContentSize(size)
        let visible = (screen ?? NSScreen.main)?.visibleFrame ?? .zero
        let x = max(visible.minX + 8, min(anchor.midX - size.width / 2, visible.maxX - size.width - 8))
        let below = anchor.minY - size.height - 6
        let above = anchor.maxY + 6
        let preferred = below >= visible.minY + 8 ? below : above
        let y = max(visible.minY + 8, min(preferred, visible.maxY - size.height - 8))
        setFrameOrigin(NSPoint(x: x, y: y))
        // The native Control Center always draws its glass in the dark
        // appearance; the variant decides whether to force it.
        appearance = PopoverGlassVariant.current.forcedAppearance
        makeKeyAndOrderFront(nil)
    }
}

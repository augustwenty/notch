import AppKit
import SwiftUI

extension NSScreen {
    /// Size of the hardware camera housing, or nil on displays without one.
    var hardwareNotchSize: CGSize? {
        guard safeAreaInsets.top > 0,
              let left = auxiliaryTopLeftArea, let right = auxiliaryTopRightArea else { return nil }
        return CGSize(width: frame.width - left.width - right.width, height: safeAreaInsets.top)
    }

    var menuBarHeight: CGFloat {
        let h = frame.maxY - visibleFrame.maxY
        return h > 0 ? h : NSStatusBar.system.thickness
    }

    /// Prefer the built-in notched display; otherwise the display with the menu bar.
    static var notchHost: NSScreen? {
        screens.first { $0.hardwareNotchSize != nil } ?? screens.first
    }
}

/// Borderless, non-activating panel pinned to the top-center of the screen, above the menu bar.
final class NotchPanel: NSPanel {
    /// Room for a full stack of notifications below the notch.
    static let expandedSize = CGSize(width: 440,
                                     height: NotchView.stackHeight(for: NotchModel.maxVisible) + 20)

    init(model: NotchModel) {
        super.init(contentRect: .zero,
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isFloatingPanel = true
        level = .popUpMenu                     // above the menu bar
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        ignoresMouseEvents = true
        isMovable = false
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        contentView = NSHostingView(rootView: NotchView(model: model))
        reposition(model: model)
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    func reposition(model: NotchModel) {
        guard let screen = NSScreen.notchHost else { return }
        if let notch = screen.hardwareNotchSize {
            model.collapsedSize = notch
            model.hasHardwareNotch = true
        } else {
            model.collapsedSize = CGSize(width: 190, height: screen.menuBarHeight)
            model.hasHardwareNotch = false
        }
        let size = CGSize(width: Self.expandedSize.width,
                          height: model.collapsedSize.height + Self.expandedSize.height)
        setFrame(NSRect(x: screen.frame.midX - size.width / 2,
                        y: screen.frame.maxY - size.height,
                        width: size.width, height: size.height), display: true)
    }
}

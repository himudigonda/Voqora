import AppKit
import SwiftUI

enum DictationHUDLayout {
    static let cardWidth: CGFloat = 420
    static let previewWidth: CGFloat = 420
    static let pillHeight: CGFloat = 44
    static let shadowInset: CGFloat = 20
    static let bottomMargin: CGFloat = 24
    static let fallbackSize = NSSize(width: 320, height: 100)
}

final class DictationHUDPresenter: DictationHUDPresenting {
    private let rootView: AnyView
    private var panel: NSPanel?
    private var hideTask: Task<Void, Never>?
    private var contentSize = CGSize.zero

    init(rootView: some View) {
        self.rootView = AnyView(rootView)
    }

    func show() {
        hideTask?.cancel()
        hideTask = nil
        let hudPanel = panel ?? makePanel()
        panel = hudPanel
        position(hudPanel)
        hudPanel.orderFrontRegardless()
    }

    func hide(after delay: TimeInterval) {
        hideTask?.cancel()
        hideTask = Task { [weak self] in
            if delay > 0 {
                try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            }
            guard !Task.isCancelled else { return }
            self?.panel?.orderOut(nil)
        }
    }

    private func makePanel() -> NSPanel {
        let hudPanel = NSPanel(
            contentRect: NSRect(origin: .zero, size: frameSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        hudPanel.isFloatingPanel = true
        hudPanel.level = .statusBar
        hudPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        hudPanel.hidesOnDeactivate = false
        hudPanel.becomesKeyOnlyIfNeeded = true
        hudPanel.isMovable = false
        hudPanel.isOpaque = false
        hudPanel.backgroundColor = .clear
        hudPanel.hasShadow = false
        hudPanel.isReleasedWhenClosed = false
        let measured = rootView.onPreferenceChange(DictationHUDSizeKey.self) { [weak self] size in
            self?.contentChanged(size)
        }
        let hostingView = NSHostingView(rootView: measured)
        hostingView.sizingOptions = []
        hostingView.frame = NSRect(origin: .zero, size: frameSize)
        hudPanel.contentView = hostingView
        return hudPanel
    }

    private var frameSize: NSSize {
        guard contentSize.width > 0, contentSize.height > 0 else { return DictationHUDLayout.fallbackSize }
        return NSSize(width: ceil(contentSize.width), height: ceil(contentSize.height))
    }

    private func contentChanged(_ size: CGSize) {
        guard size != contentSize else { return }
        contentSize = size
        guard let panel, panel.isVisible else { return }
        position(panel)
    }

    private func position(_ hudPanel: NSPanel) {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let visible = screen.visibleFrame
        let size = frameSize
        let origin = NSPoint(
            x: (visible.midX - size.width / 2).rounded(),
            y: visible.minY + DictationHUDLayout.bottomMargin - DictationHUDLayout.shadowInset
        )
        hudPanel.setFrame(NSRect(origin: origin, size: size), display: true)
    }
}

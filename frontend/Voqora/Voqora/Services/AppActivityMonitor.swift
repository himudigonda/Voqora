import AppKit
import Combine

@MainActor
final class AppActivityMonitor: ObservableObject {
    static let shared = AppActivityMonitor()

    @Published private(set) var isBackgrounded: Bool = false

    private var cancellables = Set<AnyCancellable>()

    /// - Parameter isActive: whether the app is frontmost right now. A login-item
    ///   launch never becomes active, so no "resign" notification ever arrives;
    ///   starting at "foreground" kept foreground-rate polling running forever.
    init(isActive: Bool = NSApplication.shared.isActive) {
        isBackgrounded = !isActive
        NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)
            .sink { [weak self] _ in self?.isBackgrounded = true }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in self?.isBackgrounded = false }
            .store(in: &cancellables)
    }
}

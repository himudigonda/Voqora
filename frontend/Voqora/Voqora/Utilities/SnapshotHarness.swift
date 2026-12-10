#if DEBUG
    import AppKit
    import Combine
    import ScreenCaptureKit
    import SwiftUI

    @MainActor
    final class SnapshotOnboarding: ObservableObject {
        static let shared = SnapshotOnboarding()
        @Published var step: Int?
    }

    @MainActor
    enum SnapshotHarness {
        private static let onboardingPrefix = "onboarding."

        private static let directoryKey = "VOQORA_SNAPSHOT_DIR"
        private static let tabsKey = "VOQORA_SNAPSHOT_TABS"
        private static let sizesKey = "VOQORA_SNAPSHOT_SIZES"
        private static let themesKey = "VOQORA_SNAPSHOT_THEMES"
        private static let cachedKey = "VOQORA_SNAPSHOT_CACHED"
        private static let defaultSize = NSSize(width: 1280, height: 820)
        private static let maxPagesPerScreen = 12
        private static var started = false
        private static var captureNotes: [String] = []

        private static var environment: [String: String] {
            ProcessInfo.processInfo.environment
        }

        static var isActive: Bool {
            guard let path = environment[directoryKey] else { return false }
            return !path.isEmpty
        }

        private static var allTabs: [String] {
            TabKey.all
        }

        static func parseSizes(_ value: String?) -> [NSSize] {
            let sizes = (value ?? "").split(separator: ",").compactMap { token -> NSSize? in
                let parts = token.lowercased().split(separator: "x").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
                guard parts.count == 2, parts[0] > 0, parts[1] > 0 else { return nil }
                return NSSize(width: parts[0], height: parts[1])
            }
            return sizes.isEmpty ? [defaultSize] : sizes
        }

        private static var requestedThemes: [String] {
            let wanted = (environment[themesKey] ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { ["light", "dark"].contains($0) }
            return wanted.isEmpty ? ["light", "dark"] : wanted
        }

        private static var requestedTabs: [String] {
            guard let list = environment[tabsKey], !list.isEmpty else { return allTabs }
            let wanted = list.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            return wanted.filter { !$0.isEmpty }
        }

        static func runIfRequested(vm: DashboardViewModel, launchManager: LaunchManager) {
            guard isActive, !started, let path = environment[directoryKey] else { return }
            started = true
            let directory = URL(fileURLWithPath: path, isDirectory: true)
            Task { @MainActor in
                await run(vm: vm, launchManager: launchManager, directory: directory)
            }
        }

        private static func run(vm: DashboardViewModel, launchManager: LaunchManager, directory: URL) async {
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            var report: [String] = []

            await waitUntil(timeout: 60) { launchManager.isReady }
            report.append("launchReady=\(launchManager.isReady)")
            await waitUntil(timeout: 30) { vm.isBackendOnline }
            report.append("backendOnline=\(vm.isBackendOnline)")
            await sleep(1.5)

            let originalTheme = vm.appTheme
            let originalTab = vm.selectedTab

            let sizes = parseSizes(environment[sizesKey])
            for size in sizes {
                if let window = snapshotWindow() {
                    NSApp.activate(ignoringOtherApps: true)
                    window.makeKeyAndOrderFront(nil)
                    var frame = window.frame
                    frame.origin.y += frame.height - size.height
                    frame.size = size
                    window.setFrame(frame, display: true)
                    await sleep(0.8)
                } else {
                    report.append("error=no window")
                }
                let prefix = sizes.count > 1 ? "\(Int(size.width))x\(Int(size.height))-" : ""
                await captureThemes(vm: vm, prefix: prefix, directory: directory, report: &report)
            }

            SnapshotOnboarding.shared.step = nil
            vm.appTheme = originalTheme
            vm.selectedTab = originalTab
            await sleep(0.5)

            report.append(contentsOf: Set(captureNotes).sorted())
            let summary = report.joined(separator: "\n") + "\n"
            try? summary.write(to: directory.appendingPathComponent("done.txt"), atomically: true, encoding: .utf8)

            NSApp.terminate(nil)
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            exit(0)
        }

        private static func captureThemes(vm: DashboardViewModel, prefix: String, directory: URL, report: inout [String]) async {
            for theme in requestedThemes {
                vm.appTheme = theme
                await sleep(0.8)
                for tab in requestedTabs {
                    if tab.hasPrefix(onboardingPrefix) {
                        SnapshotOnboarding.shared.step = Int(tab.dropFirst(onboardingPrefix.count))
                    } else {
                        SnapshotOnboarding.shared.step = nil
                        vm.selectedTab = tab
                    }
                    await waitForTitle(VoqoraWindow.title(forTab: tab), in: snapshotWindow)
                    await settle(snapshotWindow())
                    guard let window = snapshotWindow() else {
                        report.append("fail \(theme)-\(tab): no window")
                        continue
                    }
                    let written = await captureScreen(window: window, name: "\(prefix)\(theme)-\(tab)", directory: directory)
                    report.append(written.isEmpty ? "fail \(prefix)\(theme)-\(tab)" : "ok \(written.joined(separator: ","))")
                }
            }
        }

        private static func snapshotWindow() -> NSWindow? {
            let candidates = NSApp.windows.filter { $0.isVisible && $0.canBecomeMain && $0.contentView != nil }
            return candidates.first { $0.identifier?.rawValue.hasPrefix("dashboard") == true } ?? candidates.first
        }

        private static func waitForTitle(_ title: String, in window: () -> NSWindow?) async {
            await waitUntil(timeout: 2) { window()?.title == title }
        }

        private static func settle(_ window: NSWindow?) async {
            await sleep(0.6)
            window?.contentView?.layoutSubtreeIfNeeded()
            window?.displayIfNeeded()
            CATransaction.flush()
            await sleep(0.6)
        }

        private static func captureScreen(window: NSWindow, name: String, directory: URL) async -> [String] {
            var written: [String] = []
            let scroller = primaryScrollView(in: window)
            let originalOffset = scroller?.contentView.bounds.origin
            let pageHeight = scroller?.contentView.bounds.height ?? 0
            let documentHeight = scroller?.documentView?.bounds.height ?? 0
            let pageCount = pageHeight > 0
                ? min(maxPagesPerScreen, max(1, Int((documentHeight / pageHeight).rounded(.up))))
                : 1

            for page in 0 ..< pageCount {
                if page > 0, let scroller {
                    scroll(scroller, toPage: page, pageHeight: pageHeight)
                    await sleep(0.5)
                }
                let fileName = page == 0 ? "\(name).png" : "\(name)-p\(page + 1).png"
                if await writePNG(of: window, to: directory.appendingPathComponent(fileName)) {
                    written.append(fileName)
                }
            }

            if let scroller, let originalOffset {
                scroller.contentView.scroll(to: originalOffset)
                scroller.reflectScrolledClipView(scroller.contentView)
            }
            return written
        }

        private static func primaryScrollView(in window: NSWindow) -> NSScrollView? {
            guard let root = window.contentView else { return nil }
            return scrollViews(in: root)
                .filter { $0.frame.width > 500 && ($0.documentView?.bounds.height ?? 0) > $0.contentView.bounds.height + 1 }
                .max { ($0.documentView?.bounds.height ?? 0) < ($1.documentView?.bounds.height ?? 0) }
        }

        private static func scrollViews(in view: NSView) -> [NSScrollView] {
            var found: [NSScrollView] = []
            if let scroll = view as? NSScrollView {
                found.append(scroll)
            }
            for child in view.subviews {
                found.append(contentsOf: scrollViews(in: child))
            }
            return found
        }

        private static func scroll(_ scroller: NSScrollView, toPage page: Int, pageHeight: CGFloat) {
            guard let document = scroller.documentView else { return }
            let maxOffset = max(0, document.bounds.height - pageHeight)
            let offset = min(maxOffset, CGFloat(page) * pageHeight * 0.9)
            let y = document.isFlipped ? offset : document.bounds.height - pageHeight - offset
            scroller.contentView.scroll(to: NSPoint(x: scroller.contentView.bounds.origin.x, y: y))
            scroller.reflectScrolledClipView(scroller.contentView)
        }

        private static func writePNG(of window: NSWindow, to url: URL) async -> Bool {
            if environment[cachedKey] != "1", let data = await compositedPNG(of: window) {
                return (try? data.write(to: url, options: .atomic)) != nil
            }
            return writeCachedPNG(of: window, to: url)
        }

        private static func compositedPNG(of window: NSWindow) async -> Data? {
            guard window.windowNumber > 0 else { return nil }
            let content: SCShareableContent
            do {
                content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
            } catch {
                captureNotes.append("snapshot capture unavailable: \(error)")
                return nil
            }
            let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
            let frame = window.frame
            let globalRect = CGRect(x: frame.minX, y: primaryHeight - frame.maxY, width: frame.width, height: frame.height)
            guard let display = content.displays.first(where: { $0.frame.contains(CGPoint(x: globalRect.midX, y: globalRect.midY)) }) else {
                captureNotes.append("snapshot capture: no display under window \(window.windowNumber)")
                return nil
            }
            let configuration = SCStreamConfiguration()
            configuration.sourceRect = globalRect.offsetBy(dx: -display.frame.minX, dy: -display.frame.minY)
            configuration.width = Int(frame.width)
            configuration.height = Int(frame.height)
            configuration.showsCursor = false
            let filter = SCContentFilter(display: display, excludingWindows: [])
            let image: CGImage
            do {
                image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
            } catch {
                captureNotes.append("snapshot capture failed: \(error)")
                return nil
            }
            guard CGFloat(image.width) >= window.frame.width * 0.9 else {
                captureNotes.append("snapshot capture: \(image.width)px for a \(window.frame.width)pt window")
                return nil
            }
            return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
        }

        private static func writeCachedPNG(of window: NSWindow, to url: URL) -> Bool {
            guard let view = window.contentView?.superview ?? window.contentView else { return false }
            let bounds = view.bounds
            guard let rep = NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: Int(bounds.width),
                pixelsHigh: Int(bounds.height),
                bitsPerSample: 8,
                samplesPerPixel: 4,
                hasAlpha: true,
                isPlanar: false,
                colorSpaceName: .deviceRGB,
                bytesPerRow: 0,
                bitsPerPixel: 0
            ) else { return false }
            rep.size = bounds.size
            view.cacheDisplay(in: bounds, to: rep)
            guard let data = rep.representation(using: .png, properties: [:]) else { return false }
            return (try? data.write(to: url, options: .atomic)) != nil
        }

        private static func waitUntil(timeout: TimeInterval, _ condition: () -> Bool) async {
            let deadline = Date().addingTimeInterval(timeout)
            while !condition(), Date() < deadline {
                await sleep(0.25)
            }
        }

        private static func sleep(_ seconds: TimeInterval) async {
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
        }
    }
#endif

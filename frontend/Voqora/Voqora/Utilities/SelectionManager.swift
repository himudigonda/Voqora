import AppKit

@MainActor
enum SelectionManager {
    private static var inFlightTask: Task<String?, Never>?
    nonisolated static let axMessagingTimeout: Float = 1.5
    private nonisolated static let axQueue = DispatchQueue(label: "com.himudigonda.Voqora.SelectionManager.ax", qos: .userInitiated)

    static var axSelectedTextReader: @Sendable (String) -> String? = { axSelectedText(frontAppName: $0) }

    static func getSelectedText() async -> String? {
        if let existing = inFlightTask {
            VoqoraLog.debug("SelectionManager", "getSelectedText already in flight, awaiting existing call")
            return await existing.value
        }
        let task = Task<String?, Never> {
            defer { inFlightTask = nil }
            return await performGetSelectedText()
        }
        inFlightTask = task
        return await task.value
    }

    private static func performGetSelectedText() async -> String? {
        let frontApp = NSWorkspace.shared.frontmostApplication
        let frontAppName = frontApp?.localizedName ?? frontApp?.bundleIdentifier ?? "unknown"

        if let text = await readAXSelectedText(frontAppName: frontAppName) {
            VoqoraLog.info("SelectionManager", "Found text via AX", ["app": frontAppName, "chars": "\(text.count)"])
            return text
        }

        VoqoraLog.warn("SelectionManager", "AX returned no text, falling back to Clipboard (Cmd+C)", ["app": frontAppName])
        if let text = await getSelectedTextViaClipboard() {
            VoqoraLog.info("SelectionManager", "Found text via Clipboard fallback", ["app": frontAppName, "chars": "\(text.count)"])
            return text
        }

        VoqoraLog.warn("SelectionManager", "No selected text available via AX or Clipboard fallback", ["app": frontAppName])
        return nil
    }

    private static func readAXSelectedText(frontAppName: String) async -> String? {
        let reader = axSelectedTextReader
        return await withCheckedContinuation { continuation in
            axQueue.async {
                continuation.resume(returning: reader(frontAppName))
            }
        }
    }

    private nonisolated static func axSelectedText(frontAppName: String) -> String? {
        let systemWideElement = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(systemWideElement, axMessagingTimeout)
        var focusedElement: AnyObject?

        let result = AXUIElementCopyAttributeValue(systemWideElement, kAXFocusedUIElementAttribute as CFString, &focusedElement)

        guard result == .success, let focusedElement else {
            VoqoraLog.warn("SelectionManager", "AX focused-element lookup failed", ["app": frontAppName, "axError": "\(result.rawValue)"])
            return nil
        }
        guard CFGetTypeID(focusedElement) == AXUIElementGetTypeID() else {
            VoqoraLog.warn("SelectionManager", "Focused accessibility value was not an element", ["app": frontAppName])
            return nil
        }

        var selectedText: AnyObject?
        let element = unsafeBitCast(focusedElement, to: AXUIElement.self)
        let textResult = AXUIElementCopyAttributeValue(element, kAXSelectedTextAttribute as CFString, &selectedText)

        guard textResult == .success, let text = selectedText as? String, !text.isEmpty else {
            VoqoraLog.warn("SelectionManager", "AX selected-text lookup failed or was empty", ["app": frontAppName, "axError": "\(textResult.rawValue)"])
            return nil
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func getSelectedTextViaClipboard() async -> String? {
        await PasteboardGate.shared.acquire()
        defer { PasteboardGate.shared.release() }
        let pasteboard = NSPasteboard.general
        let savedItems = snapshotPasteboard(pasteboard)
        let oldChangeCount = pasteboard.changeCount

        guard let source = CGEventSource(stateID: .combinedSessionState) else {
            VoqoraLog.error("SelectionManager", "Could not create CGEventSource for Cmd+C fallback")
            return nil
        }

        let cmdKey: CGKeyCode = 0x37
        let cKey = KeyboardLayoutKeyCodes.copy

        let cmdDown = CGEvent(keyboardEventSource: source, virtualKey: cmdKey, keyDown: true)
        let cDown = CGEvent(keyboardEventSource: source, virtualKey: cKey, keyDown: true)
        let cUp = CGEvent(keyboardEventSource: source, virtualKey: cKey, keyDown: false)
        let cmdUp = CGEvent(keyboardEventSource: source, virtualKey: cmdKey, keyDown: false)

        cmdDown?.flags = .maskCommand
        cDown?.flags = .maskCommand
        cUp?.flags = .maskCommand
        cmdUp?.flags = .maskCommand // Cmd should stay up at the end

        cmdDown?.post(tap: .cghidEventTap)
        cDown?.post(tap: .cghidEventTap)
        cUp?.post(tap: .cghidEventTap)
        cmdUp?.post(tap: .cghidEventTap)

        var copiedText: String?
        var copiedChangeCount: Int?
        for _ in 0 ..< 50 {
            try? await Task.sleep(nanoseconds: 20_000_000)
            if pasteboard.changeCount != oldChangeCount {
                copiedChangeCount = pasteboard.changeCount
                copiedText = pasteboard.string(forType: .string)
                break
            }
        }

        if Self.isSafeToRestorePasteboard(
            originalChangeCount: oldChangeCount,
            copiedChangeCount: copiedChangeCount,
            currentChangeCount: pasteboard.changeCount
        ) {
            restorePasteboard(savedItems, pasteboard: pasteboard)
        }

        guard let text = copiedText, !text.isEmpty else {
            VoqoraLog.warn("SelectionManager", "Cmd+C fallback timed out with no pasteboard change (frontmost app has no selection, or ignored the synthetic copy)")
            return nil
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func isSafeToRestorePasteboard(originalChangeCount: Int, copiedChangeCount: Int?, currentChangeCount: Int) -> Bool {
        currentChangeCount == originalChangeCount || currentChangeCount == copiedChangeCount
    }

    static func snapshotPasteboard(_ pasteboard: NSPasteboard) -> [[NSPasteboard.PasteboardType: Data]] {
        (pasteboard.pasteboardItems ?? []).map { item in
            var dict: [NSPasteboard.PasteboardType: Data] = [:]
            for type in item.types {
                if let data = item.data(forType: type) {
                    dict[type] = data
                }
            }
            return dict
        }
    }

    static func restorePasteboard(_ items: [[NSPasteboard.PasteboardType: Data]], pasteboard: NSPasteboard) {
        pasteboard.clearContents()
        guard !items.isEmpty else { return }
        let restoredItems = items.map { dict -> NSPasteboardItem in
            let item = NSPasteboardItem()
            for (type, data) in dict {
                item.setData(data, forType: type)
            }
            return item
        }
        pasteboard.writeObjects(restoredItems)
    }
}

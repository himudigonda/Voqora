import Combine
import Foundation

@MainActor
final class SpeechEngineStore: ObservableObject {
    static let shared = SpeechEngineStore()

    @Published private(set) var engines: [SpeechEngine] = []
    @Published private(set) var state: VoicesLoadState = .idle
    @Published private(set) var actionError: String?
    @Published private(set) var revision = 0

    private let service: any SpeechEngineServing
    private let pollInterval: Duration
    private let directory: EngineVoiceDirectory
    private var pollTask: Task<Void, Never>?
    private var generation = 0
    static let maxPollInterval: Duration = .seconds(30)

    init(
        service: (any SpeechEngineServing)? = nil,
        pollInterval: Duration = .seconds(1),
        directory: EngineVoiceDirectory = .shared
    ) {
        self.service = service ?? SpeechEngineService()
        self.pollInterval = pollInterval
        self.directory = directory
    }

    var supertonicVoices: [SpeechEngineVoice] {
        SpeechEngineCatalog.installedVoices(for: SpeechEngineID.supertonic, in: engines)
    }

    var mingVoices: [SpeechEngineVoice] {
        SpeechEngineCatalog.installedVoices(for: SpeechEngineID.ming, in: engines)
    }

    func voice(id: String) -> SpeechEngineVoice? {
        SpeechEngineCatalog.voice(id, in: engines)
    }

    func engine(id: String) -> SpeechEngine? {
        SpeechEngineCatalog.engine(id, in: engines)
    }

    func displayName(forVoice voice: String) -> String? {
        SpeechEngineCatalog.displayName(forVoice: voice, in: engines, directory: directory)
    }

    func resolvedVoice(_ voice: String) -> String {
        guard state == .loaded else { return voice }
        return SpeechEngineCatalog.resolve(voice: voice, in: engines)
    }

    @discardableResult
    func refresh() async -> Bool {
        let request = nextGeneration()
        do {
            let latest = try await service.list()
            guard request == generation else { return true }
            apply(latest)
            state = .loaded
            return true
        } catch {
            VoqoraLog.warn("SpeechEngineStore", "Speech engines failed to load", ["status": BackendAPIError.logLabel(for: error)])
            if state != .loaded {
                state = .failed(error.localizedDescription)
            }
            return false
        }
    }

    private var installsInFlight: Set<String> = []

    func install(_ id: String) async {
        guard installsInFlight.insert(id).inserted else { return }
        defer { installsInFlight.remove(id) }
        actionError = nil
        do {
            try await replace(service.install(id: id))
            beginPollingIfNeeded()
        } catch {
            VoqoraLog.warn("SpeechEngineStore", "Speech engine install failed", ["status": BackendAPIError.logLabel(for: error)])
            actionError = error.localizedDescription
        }
    }

    func uninstall(_ id: String) async {
        actionError = nil
        do {
            try await replace(service.uninstall(id: id))
        } catch {
            VoqoraLog.warn("SpeechEngineStore", "Speech engine removal failed", ["status": BackendAPIError.logLabel(for: error)])
            actionError = error.localizedDescription
        }
    }

    func dismissActionError() {
        actionError = nil
    }

    func stopPolling() {
        pollTask?.cancel()
        pollTask = nil
    }

    func waitForPolling() async {
        await pollTask?.value
    }

    private func beginPollingIfNeeded() {
        guard pollTask == nil, engines.contains(where: \.downloading) else { return }
        pollTask = Task { [weak self] in
            var delay = self?.pollInterval ?? .seconds(1)
            while let self, !Task.isCancelled {
                let reached = await refresh()
                guard engines.contains(where: \.downloading) else { break }
                delay = reached ? pollInterval : min(delay * 2, Self.maxPollInterval)
                try? await Task.sleep(for: delay)
            }
            if !Task.isCancelled {
                self?.pollTask = nil
            }
        }
    }

    private func nextGeneration() -> Int {
        generation &+= 1
        return generation
    }

    private func apply(_ latest: [SpeechEngine]) {
        guard latest != engines else { return }
        directory.record(latest.filter(\.installed).flatMap(\.voices))
        engines = latest
        revision &+= 1
    }

    private func replace(_ updated: SpeechEngine) {
        _ = nextGeneration()
        var next = engines
        if let index = next.firstIndex(where: { $0.id == updated.id }) {
            next[index] = updated
        } else {
            next.append(updated)
        }
        apply(next)
        if state != .loaded {
            state = .loaded
        }
    }
}

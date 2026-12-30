import AppKit
import Foundation
import UniformTypeIdentifiers

@MainActor
extension AudiobookViewModel {
    var pendingDocument: URL? {
        get { pendingSource?.documentURL }
        set { pendingSource = newValue.map(AudiobookImportSource.document) }
    }

    var queuedUploadCount: Int {
        uploadQueue.count
    }

    func presentEstimate(for document: URL, voice: String, speed: Double, engine: String) {
        presentEstimate(for: .document(document), voice: voice, speed: speed, engine: engine)
    }

    func presentEstimate(
        for source: AudiobookImportSource,
        voice: String,
        speed: Double,
        engine: String,
        pauseScale: Double? = nil,
        delivery: SpeechDelivery? = nil
    ) {
        let upload = QueuedUpload(
            source: source,
            voice: voice,
            speed: speed,
            engine: engine,
            pauseScale: PauseScale.clamped(pauseScale ?? defaultBookPauseScale),
            delivery: delivery ?? SpeechDelivery.stored(forVoice: voice)
        )
        if pendingSource != nil || uploadInProgress {
            uploadQueue.append(upload)
            showToast("Queued \(source.displayName)", kind: .info)
            return
        }
        pendingSource = source
        requestEstimate(upload, replacing: nil)
    }

    func importVoice(fallback: String) -> String {
        defaultBookVoice.isEmpty ? fallback : defaultBookVoice
    }

    func importSpeed(fallback: Double) -> Double {
        defaultBookSpeed > 0 ? defaultBookSpeed : fallback
    }

    var pendingNarrationVoice: String? {
        pendingUpload?.voice
    }

    var pendingPauseScale: Double? {
        pendingUpload?.pauseScale
    }

    var pendingSpeed: Double? {
        pendingUpload?.speed
    }

    var pendingDelivery: SpeechDelivery? {
        pendingUpload?.delivery
    }

    func updatePendingNarration(
        voice: String? = nil,
        speed: Double? = nil,
        pauseScale: Double? = nil,
        delivery: SpeechDelivery? = nil
    ) {
        guard var upload = pendingUpload, pendingSource != nil, !startingProcessing else { return }
        let newVoice = voice ?? upload.voice
        let newSpeed = speed ?? upload.speed
        let newPauseScale = pauseScale.map(PauseScale.clamped) ?? upload.pauseScale
        let newDelivery = SpeechDelivery.deliverable(delivery ?? upload.delivery, forVoice: newVoice)
        let unchanged = newVoice == upload.voice
            && abs(newSpeed - upload.speed) < 0.001
            && abs(newPauseScale - upload.pauseScale) < 0.001
            && newDelivery == SpeechDelivery.deliverable(upload.delivery, forVoice: upload.voice)
        guard !unchanged else { return }
        upload.voice = newVoice
        upload.speed = newSpeed
        upload.pauseScale = newPauseScale
        upload.delivery = newDelivery
        if pauseScale != nil {
            defaultBookPauseScale = newPauseScale
        }
        requestEstimate(upload, replacing: pendingEstimate)
    }

    func retitlePending(_ title: String) {
        guard var upload = pendingUpload, case let .document(staged) = upload.source,
              !startingProcessing, !uploadInProgress
        else { return }
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let currentTitle = upload.title
            ?? AudiobookImportStaging.displayName(from: pendingEstimate?.title ?? staged.lastPathComponent)
        guard !trimmed.isEmpty, trimmed != currentTitle else { return }
        do {
            let renamed = try AudiobookCreateStaging.stageCopy(of: staged, titled: trimmed)
            AudiobookImportStaging.discard(staged)
            upload.source = .document(renamed)
            upload.title = trimmed
            pendingSource = upload.source
            requestEstimate(upload, replacing: pendingEstimate)
        } catch {
            showToast("Could not rename this audiobook: \(error.localizedDescription)", kind: .error)
        }
    }

    func estimate(retitled title: String) async -> AudiobookEstimateResponse? {
        retitlePending(title)
        let source = pendingSource
        while uploadInProgress, let estimateTask {
            await estimateTask.value
        }
        return pendingSource == source ? pendingEstimate : nil
    }

    func presentEstimate(
        forText text: String,
        title: String?,
        voice: String,
        speed: Double,
        engine: String,
        pauseScale: Double? = nil,
        delivery: SpeechDelivery? = nil
    ) {
        do {
            let staged = try AudiobookCreateStaging.stageText(text, title: title)
            presentEstimate(
                for: .document(staged),
                voice: voice,
                speed: speed,
                engine: engine,
                pauseScale: pauseScale,
                delivery: delivery
            )
        } catch {
            showToast("Could not prepare that text: \(error.localizedDescription)", kind: .error)
        }
    }

    func refreshEstimate() {
        guard let upload = pendingUpload, pendingSource != nil, !startingProcessing else { return }
        requestEstimate(upload, replacing: pendingEstimate)
    }

    static func isEstimateStale(_ estimate: AudiobookEstimateResponse, credential: LLMCredential?) -> Bool {
        guard let credential else { return estimate.llmProvider != nil }
        if estimate.llmProvider != credential.provider.rawValue {
            return true
        }
        guard let model = estimate.llmModel else { return false }
        return model != credential.resolvedModel
    }

    private func requestEstimate(_ upload: QueuedUpload, replacing previous: AudiobookEstimateResponse?) {
        pendingUpload = upload
        pendingEstimate = nil
        loadingError = nil
        uploadGeneration &+= 1
        let generation = uploadGeneration
        uploadInProgress = true
        let credential = cleanupCredential
        estimateTask = Task {
            defer {
                if generation == uploadGeneration {
                    uploadInProgress = false
                }
            }
            if let previous {
                try? await service.delete(previous.bookID)
            }
            guard generation == uploadGeneration else { return }
            do {
                let estimate = try await fetchEstimate(for: upload, cleanup: credential)
                guard generation == uploadGeneration else {
                    try? await service.delete(estimate.bookID)
                    return
                }
                pendingEstimate = estimate
                if previous == nil {
                    MetricsService.shared.trackAudiobookUpload(pages: estimate.pageCount, fileKind: Self.fileKind(of: upload.source))
                }
            } catch {
                guard generation == uploadGeneration else { return }
                switch upload.source {
                case .document:
                    loadingError = error.localizedDescription
                    showToast("Could not read this document. Check the file and try again.", kind: .error)
                case .webPage:
                    loadingError = WebPageImportMessage.message(for: error)
                    VoqoraLog.warn("AudiobookViewModel", "Web page import failed", ["failureCode": Self.webImportFailureCode(for: error)])
                }
            }
        }
    }

    private func fetchEstimate(for upload: QueuedUpload, cleanup: LLMCredential?) async throws -> AudiobookEstimateResponse {
        switch upload.source {
        case let .document(document):
            try await service.upload(
                document: document,
                voice: upload.voice,
                speed: upload.speed,
                engine: upload.engine,
                pauseScale: upload.pauseScale,
                delivery: upload.delivery,
                title: upload.title,
                cleanup: cleanup
            )
        case let .webPage(url):
            try await service.importWebPage(
                url,
                voice: upload.voice,
                speed: upload.speed,
                engine: upload.engine,
                pauseScale: upload.pauseScale,
                delivery: upload.delivery,
                cleanup: cleanup
            )
        }
    }

    static func fileKind(of source: AudiobookImportSource) -> String {
        switch source {
        case let .document(url): url.pathExtension.lowercased()
        case .webPage: "url"
        }
    }

    static func webImportFailureCode(for error: Error) -> String {
        guard let failure = error as? AudiobookAPIFailure else { return "web_import_transport_failed" }
        return failure.code ?? "web_import_http_\(failure.statusCode)"
    }

    func importDocument(_ url: URL, defaultVoice: String, defaultSpeed: Double) {
        guard AudiobookImportStaging.supports(url) else {
            showToast("Voqora audiobooks support \(AudiobookImportStaging.supportedFormatsDescription) files.", kind: .info)
            return
        }
        do {
            let staged = try AudiobookImportStaging.stageDocument(from: url)
            let voice = importVoice(fallback: defaultVoice)
            presentEstimate(
                for: staged,
                voice: voice,
                speed: importSpeed(fallback: defaultSpeed),
                engine: SpeechEngineID.engine(forVoice: voice)
            )
        } catch {
            showToast("Could not prepare that document: \(error.localizedDescription)", kind: .error)
        }
    }

    func importDroppedDocuments(_ providers: [NSItemProvider], defaultVoice: String, defaultSpeed: Double) -> Bool {
        let fileProviders = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        guard !fileProviders.isEmpty else { return false }
        Task {
            var unreadableCount = 0
            var unsupportedCount = 0
            for provider in fileProviders {
                guard let url = await AudiobookImportStaging.fileURL(from: provider) else {
                    unreadableCount += 1
                    continue
                }
                guard AudiobookImportStaging.supports(url) else {
                    unsupportedCount += 1
                    continue
                }
                importDocument(url, defaultVoice: defaultVoice, defaultSpeed: defaultSpeed)
            }
            if unsupportedCount > 0 {
                showToast("Voqora audiobooks support \(AudiobookImportStaging.supportedFormatsDescription) files.", kind: .info)
            } else if unreadableCount > 0 {
                showToast("Voqora could not read that dropped file.", kind: .error)
            }
        }
        return true
    }

    func cancelUpload() {
        let stagedDocument = pendingDocument
        uploadGeneration &+= 1
        uploadInProgress = false
        if let est = pendingEstimate {
            Task { try? await service.delete(est.bookID) }
        }
        pendingSource = nil
        pendingUpload = nil
        pendingEstimate = nil
        loadingError = nil
        AudiobookImportStaging.discard(stagedDocument)
        flushUploadQueue()
    }

    func discardPendingDraft() {
        let queuedDocuments = uploadQueue.compactMap(\.source.documentURL)
        uploadQueue.removeAll()
        queuedDocuments.forEach { AudiobookImportStaging.discard($0) }
        cancelUpload()
    }

    func flushUploadQueue() {
        guard !uploadQueue.isEmpty else { return }
        let next = uploadQueue.removeFirst()
        presentEstimate(
            for: next.source,
            voice: next.voice,
            speed: next.speed,
            engine: next.engine,
            pauseScale: next.pauseScale,
            delivery: next.delivery
        )
    }
}

import Foundation

@MainActor
extension AudiobookViewModel {
    private struct StartJob {
        let estimate: AudiobookEstimateResponse
        let cleanup: LLMCredential?
        let stagedDocument: URL?
        let isWebPage: Bool
        let importKind: String
    }

    func startProcessing(useCleanup: Bool) {
        guard let job = prepareStart(useCleanup: useCleanup) else { return }
        Task { await perform(job) }
    }

    @discardableResult
    func beginProcessing(useCleanup: Bool) async -> Bool {
        guard let job = prepareStart(useCleanup: useCleanup) else { return false }
        return await perform(job)
    }

    private func prepareStart(useCleanup: Bool) -> StartJob? {
        guard let estimate = pendingEstimate, !startingProcessing else { return nil }
        let cleanup = useCleanup ? cleanupCredential : nil
        guard !useCleanup || cleanup != nil else {
            showToast(Self.missingProviderMessage, kind: .error)
            return nil
        }
        startingProcessing = true
        return StartJob(
            estimate: estimate,
            cleanup: cleanup,
            stagedDocument: pendingDocument,
            isWebPage: pendingSource?.webPageURL != nil,
            importKind: pendingSource?.webPageURL != nil ? "web" : pendingSource.map(Self.fileKind(of:)) ?? "other"
        )
    }

    private func perform(_ job: StartJob) async -> Bool {
        defer { startingProcessing = false }
        let bookID = job.estimate.bookID
        do {
            try await service.start(bookID, cleanup: job.cleanup)
            UsageStatsStore.shared.recordDocumentAdded(pages: job.estimate.pageCount)
            let importKind = MetricsService.Bucket.importKind(job.importKind)
            UsageStatsStore.shared.recordImport(kind: importKind)
            MetricsService.shared.trackLibraryImport(kind: importKind)
            pendingSource = nil
            pendingUpload = nil
            pendingEstimate = nil
            AudiobookImportStaging.discard(job.stagedDocument)
            await refresh()
            subscribe(to: bookID)
            flushUploadQueue()
            return true
        } catch {
            showToast(error.localizedDescription, kind: .error)
            Task { try? await service.delete(bookID) }
            pendingSource = nil
            pendingUpload = nil
            pendingEstimate = nil
            AudiobookImportStaging.discard(job.stagedDocument)
            flushUploadQueue()
            return false
        }
    }

    static func retryDecision(
        requiresCleanup: Bool,
        startedWith: LLMProvider?,
        active: LLMProvider?,
        connected: [LLMProvider]
    ) -> RetryDecision {
        guard requiresCleanup else { return .proceed(nil) }
        guard let active else { return .needsProvider }
        if let startedWith, startedWith != active {
            return .confirmSwitch(startedWith: startedWith, active: active, startedWithConnected: connected.contains(startedWith))
        }
        return .proceed(active)
    }

    static func cleaningBookCount(
        provider: LLMProvider,
        activeProvider: LLMProvider?,
        books: [Audiobook],
        states: [String: ProcessingStatus]
    ) -> Int {
        books.count { book in
            guard book.requiresLLMCleanup, (states[book.bookID] ?? book.displayStatus).isProcessing else { return false }
            return book.cleanupProvider.map { $0 == provider } ?? (activeProvider == provider)
        }
    }

    func cleaningBookCount(using provider: LLMProvider) -> Int {
        Self.cleaningBookCount(
            provider: provider,
            activeProvider: providers.activeProvider,
            books: books,
            states: processingState
        )
    }

    func retry(_ book: Audiobook, using provider: LLMProvider? = nil) {
        if let provider {
            performRetry(book, cleanup: book.requiresLLMCleanup ? providers.credential(for: provider) : nil)
            return
        }
        switch Self.retryDecision(
            requiresCleanup: book.requiresLLMCleanup,
            startedWith: book.cleanupProvider,
            active: providers.activeProvider,
            connected: providers.connectedProviders
        ) {
        case .proceed:
            performRetry(book, cleanup: book.requiresLLMCleanup ? cleanupCredential : nil)
        case let .confirmSwitch(startedWith, active, startedWithConnected):
            retryPrompt = .switchProvider(
                book: book,
                startedWith: startedWith,
                active: active,
                startedWithConnected: startedWithConnected
            )
        case .needsProvider:
            retryPrompt = .needsProvider(book: book, connected: providers.connectedProviders)
        }
    }

    private func performRetry(_ book: Audiobook, cleanup: LLMCredential?) {
        guard !book.requiresLLMCleanup || cleanup != nil else {
            showToast(Self.missingProviderMessage, kind: .error)
            return
        }
        if nowPlaying?.bookID == book.bookID || pendingPlaybackBookID == book.bookID {
            stopPlayback()
        }
        Task {
            do {
                let count = try await service.retry(book.bookID, cleanup: cleanup)
                showToast(count > 0 ? "Retrying \(count) page(s)..." : "Restarting book...", kind: .info)
                await refresh()
                subscribe(to: book.bookID)
            } catch {
                showToast(error.localizedDescription, kind: .error)
            }
        }
    }

    func finishWithoutAI(_ book: Audiobook) {
        if nowPlaying?.bookID == book.bookID || pendingPlaybackBookID == book.bookID {
            stopPlayback()
        }
        Task {
            do {
                _ = try await service.retry(book.bookID, cleanup: nil, finishWithoutCleanup: true)
                showToast("Finishing without AI cleanup...", kind: .info)
                await refresh()
                subscribe(to: book.bookID)
            } catch {
                showToast(error.localizedDescription, kind: .error)
            }
        }
    }

    func resumeNeedsKey(_ book: Audiobook) {
        retry(book)
    }

    func fixProvider(for book: Audiobook) {
        guard let provider = book.providerToFix else {
            retry(book)
            return
        }
        beginProviderFix(ProviderFix(book: book, provider: provider))
    }

    func addProviderToResume(_ book: Audiobook) {
        beginProviderFix(ProviderFix(book: book, provider: nil))
    }

    private func beginProviderFix(_ fix: ProviderFix) {
        startedFix = FixSnapshot(connected: providers.connectedProviders, credential: fix.provider.flatMap(providers.credential(for:)), saveCount: providers.saveCount)
        providerFix = fix
    }

    func endProviderFix() {
        guard let fix = providerFix, let started = startedFix else {
            providerFix = nil
            return
        }
        finishedFix = FinishedFix(fix: fix, before: started)
        providerFix = nil
        startedFix = nil
    }

    func offerResumeAfterFix() {
        guard let finished = finishedFix else { return }
        finishedFix = nil
        let changed: Bool
        if let provider = finished.fix.provider {
            let now = providers.credential(for: provider)
            changed = now != nil && providers.saveCount != finished.before.saveCount
        } else {
            changed = providers.activeProvider != nil && providers.connectedProviders != finished.before.connected
        }
        if changed {
            resumeOffer = finished.fix
        }
    }

    func resumeAfterFix(_ fix: ProviderFix) {
        resumeOffer = nil
        retry(fix.book, using: fix.provider)
    }

    func reportGenerated(_ book: Audiobook) {
        guard observedProcessing.remove(book.bookID) != nil, book.kind != Audiobook.podcastKind else { return }
        let chapters = book.actual?.sections ?? book.sections.count
        let audioSeconds = book.actual?.audioSeconds ?? book.totalAudioSeconds
        let renderSeconds = book.actual?.processingSeconds ?? 0
        UsageStatsStore.shared.recordBookGenerated(chapters: chapters, audioSeconds: audioSeconds, renderSeconds: renderSeconds)
        MetricsService.shared.trackAudiobookGenerated(chapters: chapters, audioSeconds: audioSeconds, renderSeconds: renderSeconds, engine: book.engine)
    }

    func subscribe(to bookID: String) {
        observedProcessing.insert(bookID)
        sseTasks[bookID]?.cancel()
        let token = UUID()
        sseGeneration[bookID] = token
        sseTasks[bookID] = Task { [weak self] in
            defer {
                if self?.sseGeneration[bookID] == token {
                    self?.sseTasks[bookID] = nil
                    self?.sseGeneration[bookID] = nil
                }
            }
            guard let self else { return }
            for await event in subscribeToEvents(bookID) {
                guard sseGeneration[bookID] == token else { break }
                let type = event["type"] as? String ?? ""
                if type == "snapshot" {
                    if let status = event["status"] as? String {
                        let pageDone = ((event["phase_progress"] as? [String: Any])?["page_done"] as? Int) ?? 0
                        let pageTotal = ((event["phase_progress"] as? [String: Any])?["page_total"] as? Int) ?? 0
                        applyStatus(bookID: bookID, status: status, pageDone: pageDone, pageTotal: pageTotal, error: event["error"] as? String)
                    }
                } else if type == "phase_started" || type == "page_done" {
                    let phase = event["phase"] as? String ?? ""
                    let page = event["page"] as? Int ?? 0
                    let total = event["total"] as? Int ?? 0
                    applyPhase(bookID: bookID, phase: phase, page: page, total: total)
                } else if type == "stalled" {
                    applyStalled(bookID: bookID)
                } else if type == "done" {
                    let generation = beginCompletionFetch()
                    await refresh()
                    let book = await fetchDetailWithFallback(bookID: bookID)
                    if let status = (book ?? books.first { $0.bookID == bookID })?.displayStatus {
                        processingState[bookID] = status
                    }
                    if let book {
                        applyCompletion(book, generation: generation)
                    }
                    break
                } else if type == "needs_cost_approval" {
                    processingState[bookID] = .needsCostApproval(requiredCap: event["required_cap_usd"] as? Double)
                    await refresh()
                    break
                } else if type == "failed" || type == "cancelled" {
                    if type == "failed" {
                        applyStatus(bookID: bookID, status: type, pageDone: 0, pageTotal: 0, error: event["error"] as? String)
                    }
                    await refresh()
                    break
                }
            }
        }
    }

    private func fetchDetailWithFallback(bookID: String) async -> Audiobook? {
        for attempt in 0 ..< 3 {
            if let local = books.first(where: { $0.bookID == bookID }), local.status == "done" {
                return local
            }
            if let remote = try? await service.get(bookID), remote.status == "done" {
                return remote
            }
            try? await Task.sleep(nanoseconds: 200_000_000)
            if attempt < 2 {
                await refresh()
            }
        }
        if let local = books.first(where: { $0.bookID == bookID }) {
            return local
        }
        return try? await service.get(bookID)
    }

    func beginCompletionFetch() -> Int {
        completionGeneration &+= 1
        return completionGeneration
    }

    func applyCompletion(_ book: Audiobook, generation: Int) {
        reportGenerated(book)
        guard generation == completionGeneration else { return }
        completionSummary = book
        SoundPlayer.shared.play(.audiobookReady)
        PermissionsService.shared.scheduleNotification(
            title: "Audiobook Ready",
            body: book.displayTitle
        )
    }

    func applyStatus(bookID: String, status: String, pageDone: Int, pageTotal: Int, error: String?) {
        let s: ProcessingStatus = switch status {
        case "extracting": .extracting(page: pageDone, total: pageTotal)
        case "cleaning": .cleaning(page: pageDone, total: pageTotal)
        case "sectioning": .sectioning(page: pageDone, total: pageTotal)
        case "tts": .generating(page: pageDone, total: pageTotal)
        case "concatenating": .finishing
        case "ready": .notStarted
        case "done": .ready
        case "needs_key": .needsKey
        case "needs_cost_approval": .needsCostApproval(requiredCap: nil)
        case "failed": .failed(reason: error ?? ProcessingStatus.unknownFailureReason)
        case "cancelled": .cancelled
        default: .queued
        }
        setProcessingState(s, for: bookID)
    }

    func applyStalled(bookID: String) {
        setProcessingState(.reconnecting, for: bookID)
    }

    func setProcessingState(_ status: ProcessingStatus, for bookID: String) {
        guard processingState[bookID] != status else { return }
        processingState[bookID] = status
    }

    func applyPhase(bookID: String, phase: String, page: Int, total: Int) {
        let status: ProcessingStatus
        switch phase {
        case "extracting": status = .extracting(page: page, total: total)
        case "cleaning": status = .cleaning(page: page, total: total)
        case "sectioning": status = .sectioning(page: page, total: total)
        case "tts": status = .generating(page: page, total: total)
        case "concatenating": status = .finishing
        default: return
        }
        setProcessingState(status, for: bookID)
    }

    func resolveCostApproval(_ book: Audiobook, approveStandard: Bool) {
        let requiredCap = book.budget?.costApproval?.requiredCapUsd
        let cleanup = approveStandard ? providers.credential(for: .google) : nil
        guard !approveStandard || cleanup != nil else {
            showToast("Connect Google in Settings before approving Standard-tier work.", kind: .error)
            return
        }
        Task {
            do {
                try await service.resolveCostApproval(
                    book.bookID,
                    approve: approveStandard,
                    newCapUSD: approveStandard ? requiredCap : nil,
                    cleanup: cleanup
                )
                showToast(
                    approveStandard ? "Approved Standard-tier cleanup." : "Finishing remaining pages locally.",
                    kind: .info
                )
                await refresh()
                subscribe(to: book.bookID)
            } catch {
                showToast(error.localizedDescription, kind: .error)
            }
        }
    }
}

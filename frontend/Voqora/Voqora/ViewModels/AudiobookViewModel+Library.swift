import Foundation

@MainActor
extension AudiobookViewModel {
    func openPlayer(for bookID: String) {
        libraryPath = [.player(bookID)]
    }

    var isNowPlayingBarVisible: Bool {
        nowPlaying != nil && !isPlayerViewActive
    }

    var cleanupCredential: LLMCredential? {
        providers.activeCredential
    }

    func refresh() async {
        refreshGeneration &+= 1
        let generation = refreshGeneration
        do {
            let fresh = try await listBooks()
            guard generation == refreshGeneration else { return }
            if books != fresh {
                books = fresh
            }
            hasLoadedOnce = true
            loadFailed = false
            for book in fresh {
                if book.status == "done" {
                    reportGenerated(book)
                }
                if sseTasks[book.bookID] == nil {
                    setProcessingState(book.displayStatus, for: book.bookID)
                }
                if book.displayStatus.isProcessing, sseTasks[book.bookID] == nil {
                    subscribe(to: book.bookID)
                }
            }
        } catch {
            guard generation == refreshGeneration, !Task.isCancelled, !error.isCancellation else { return }
            if !loadFailed {
                showToast("Could not load library: \(error.localizedDescription)", kind: .error)
            }
            hasLoadedOnce = true
            loadFailed = true
        }
    }

    static func libraryPollInterval(hasActiveSSE: Bool, isBackgrounded: Bool) -> UInt64 {
        let baseInterval: UInt64 = hasActiveSSE ? 15_000_000_000 : 5_000_000_000
        return isBackgrounded ? max(baseInterval, 60_000_000_000) : baseInterval
    }

    func startPolling() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let hasActiveSSE = !sseTasks.isEmpty
                await refresh()
                let interval = Self.libraryPollInterval(
                    hasActiveSSE: hasActiveSSE,
                    isBackgrounded: AppActivityMonitor.shared.isBackgrounded
                )
                try? await Task.sleep(nanoseconds: interval)
            }
        }
    }

    func stopPolling() {
        pollTask?.cancel()
        pollTask = nil
    }

    static func dismissDelayNanoseconds(for kind: Toast.Kind) -> UInt64 {
        kind == .error ? 8_000_000_000 : 4_000_000_000
    }

    func showToast(_ message: String, kind: Toast.Kind = .info) {
        toastDismissTask?.cancel()
        let new = Toast(message: message, kind: kind)
        toast = new
        toastDismissTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: Self.dismissDelayNanoseconds(for: kind))
            if Task.isCancelled {
                return
            }
            if self?.toast?.id == new.id {
                self?.toast = nil
            }
        }
    }

    func dismissToast() {
        toastDismissTask?.cancel()
        toastDismissTask = nil
        toast = nil
    }

    func cancel(_ book: Audiobook) {
        Task {
            do {
                try await service.cancel(book.bookID)
            } catch {
                showToast(error.localizedDescription, kind: .error)
            }
            await refresh()
        }
    }

    func delete(_ book: Audiobook) {
        if nowPlaying?.bookID == book.bookID || pendingPlaybackBookID == book.bookID {
            stopPlayback()
        }
        resumePoints.removeObject(forKey: resumeKey(for: book.bookID))
        sseTasks[book.bookID]?.cancel()
        sseTasks.removeValue(forKey: book.bookID)
        sseGeneration.removeValue(forKey: book.bookID)
        Task {
            do {
                try await service.delete(book.bookID)
            } catch {
                showToast("Could not delete book", kind: .error)
                return
            }
            if lastPlayedBookID == book.bookID {
                lastPlayedBookID = ""
            }
            processingState.removeValue(forKey: book.bookID)
            await refresh()
        }
    }

    func deleteAllBooks() {
        Task { _ = await deleteAllBooksForErasure(showSuccess: true) }
    }

    @discardableResult
    func deleteAllBooksForErasure(showSuccess: Bool = false) async -> Bool {
        guard !deletingAllBooks else { return false }
        deletingAllBooks = true
        defer { deletingAllBooks = false }
        stopPlayback()
        sseTasks.values.forEach { $0.cancel() }
        sseTasks.removeAll()
        sseGeneration.removeAll()
        processingState.removeAll()
        do {
            try await service.deleteAll()
            refreshGeneration &+= 1
            books = []
            completionSummary = nil
            libraryPath = []
            lastPlayedBookID = ""
            if showSuccess {
                showToast("Deleted all local audiobooks and their source files.", kind: .success)
            }
            return true
        } catch {
            showToast("Could not delete every audiobook. Try again before removing Voqora data.", kind: .error)
            await refresh()
            return false
        }
    }
}

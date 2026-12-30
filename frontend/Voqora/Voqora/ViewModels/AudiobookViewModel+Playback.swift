import Foundation

@MainActor
extension AudiobookViewModel {
    var isPreparingPlayback: Bool {
        pendingPlaybackBookID != nil
    }

    func play(_ book: Audiobook, startingAt position: TimeInterval? = nil) {
        guard !isLoadingAudio || pendingPlaybackBookID != book.bookID else { return }

        if nowPlaying?.bookID == book.bookID {
            if audio.playbackCompleted {
            } else if !audio.isPlaying {
                audio.togglePause()
                return
            } else {
                return
            }
        }

        if nowPlaying != nil {
            stopPlayback()
        }

        isLoadingAudio = true
        clearTranscript()
        playbackGeneration &+= 1
        let generation = playbackGeneration
        pendingPlaybackBookID = book.bookID
        Task { [weak self] in
            guard let self else { return }
            defer {
                if generation == self.playbackGeneration {
                    self.isLoadingAudio = false
                    self.pendingPlaybackBookID = nil
                }
            }
            do {
                audio.stop()
                let url = try await localAudioURL(book.bookID)
                guard generation == playbackGeneration else { return }
                let resumeTime = Self.resumeStart(
                    savedSeconds: resumePoints.double(forKey: resumeKey(for: book.bookID)),
                    totalSeconds: book.totalAudioSeconds
                )
                try audio.loadAndPlayWAV(
                    at: url,
                    sessionID: book.bookID,
                    startingAt: position ?? resumeTime
                )
                audio.setPlaybackRate(Float(playbackRate))
                nowPlaying = book
                chapters = Self.chapters(for: book, document: .empty)
                lastPlayedBookID = book.bookID
                loadTranscript(for: book.bookID)
            } catch {
                guard generation == playbackGeneration else { return }
                showToast("Could not load audio: \(error.localizedDescription)", kind: .error)
            }
        }
    }

    func validatedAudioURL(for book: Audiobook) async throws -> URL {
        guard book.status == "done" else {
            throw AudiobookServiceError.audioNotReady
        }
        return try await localAudioURL(book.bookID)
    }

    func listenedFraction(for book: Audiobook) -> Double {
        guard book.totalAudioSeconds > 0 else { return 0 }
        let seconds = nowPlaying?.bookID == book.bookID
            ? audio.currentTime
            : resumePoints.double(forKey: resumeKey(for: book.bookID))
        return min(1, max(0, seconds / book.totalAudioSeconds))
    }

    static func resumeStart(savedSeconds: TimeInterval, totalSeconds: TimeInterval) -> TimeInterval {
        let finished = totalSeconds > 0 && savedSeconds >= totalSeconds * LibraryFilter.finishedThreshold
        return savedSeconds > 2.0 && !finished ? savedSeconds : 0
    }

    var continueListeningBook: Audiobook? {
        let ready = books.filter { $0.status == "done" && listenedFraction(for: $0) < LibraryFilter.finishedThreshold }
        if let last = ready.first(where: { $0.bookID == lastPlayedBookID }) {
            return last
        }
        return ready.first { resumePoints.double(forKey: resumeKey(for: $0.bookID)) > 0 }
    }

    func resumeKey(for bookID: String) -> String {
        "bookPos_\(bookID)"
    }

    func finishedPosition(for bookID: String) -> TimeInterval {
        max(books.first { $0.bookID == bookID }?.totalAudioSeconds ?? 0, audio.duration)
    }

    func togglePlayback() {
        if audio.isPlaying {
            saveResumePoint()
            audio.pause()
        } else {
            audio.resume()
        }
    }

    func isCurrent(_ book: Audiobook) -> Bool {
        nowPlaying?.bookID == book.bookID
    }

    func togglePlayback(of book: Audiobook) {
        if isCurrent(book) {
            togglePlayback()
        } else if !isLoadingAudio {
            play(book)
        }
    }

    func skip(by seconds: Double, in book: Audiobook) {
        guard isCurrent(book) else { return }
        skip(by: seconds)
    }

    func loadTranscript(for bookID: String) {
        transcriptTask?.cancel()
        transcriptState = .loading
        transcriptTask = Task { [weak self, service] in
            let transcript = try? await service.transcript(for: bookID, includingWords: true)
            let document = await Task.detached(priority: .userInitiated) {
                transcript.map(TranscriptDocument.init(transcript:))
            }.value
            guard let self, !Task.isCancelled, nowPlaying?.bookID == bookID else { return }
            if let book = nowPlaying {
                chapters = Self.chapters(for: book, document: document ?? .empty)
            }
            if let document, !document.isEmpty {
                follower.load(document)
                transcriptState = .loaded
            } else {
                follower.clear()
                transcriptState = .unavailable
            }
        }
    }

    private func clearTranscript() {
        transcriptTask?.cancel()
        transcriptTask = nil
        transcriptState = .idle
        chapters = []
        follower.clear()
    }

    func saveResumePoint() {
        guard let book = nowPlaying else { return }
        let key = resumeKey(for: book.bookID)
        let nearEnd = audio.duration > 0 && audio.currentTime >= audio.duration - 5.0
        let completed = audio.playbackCompleted && audio.completedSessionID == book.bookID
        if completed || nearEnd {
            resumePoints.set(finishedPosition(for: book.bookID), forKey: key)
        } else if audio.currentTime > 1.0 {
            resumePoints.set(audio.currentTime, forKey: key)
        }
    }

    func stopPlayback(fadeOverSeconds: TimeInterval? = nil) {
        playbackGeneration &+= 1
        pendingPlaybackBookID = nil
        isLoadingAudio = false
        saveResumePoint()
        if let book = nowPlaying, audio.currentTime > 5.0, !audio.playbackCompleted {
            MetricsService.shared.trackAudiobookPlay(
                bookIDHash: sha256Hex(book.bookID),
                secondsPlayed: audio.currentTime
            )
        }
        clearTranscript()
        if let fadeOverSeconds {
            audio.fadeOutAndStop(over: fadeOverSeconds)
        } else {
            audio.stop()
        }
        nowPlaying = nil
        cancelSleepTimer()
    }

    func pauseForSpeech(fadeOverSeconds: TimeInterval) {
        guard let book = nowPlaying else { return }
        lastPlayedBookID = book.bookID
        stopPlayback(fadeOverSeconds: fadeOverSeconds)
    }

    func seek(toSeconds seconds: Double) {
        audio.seek(toSeconds: seconds)
        saveResumePoint()
    }

    func skip(by seconds: Double) {
        audio.skip(by: seconds)
        saveResumePoint()
    }

    func play(fromLine line: TranscriptLine) {
        audio.seek(toSeconds: line.start)
        if !audio.isPlaying {
            audio.resume()
        }
        saveResumePoint()
    }

    func chapters(for book: Audiobook) -> [AudiobookSection] {
        nowPlaying?.bookID == book.bookID && !chapters.isEmpty ? chapters : book.sortedSections
    }

    func currentSection(in book: Audiobook) -> AudiobookSection? {
        chapters(for: book).section(at: audio.currentTime)
    }

    static func chapters(for book: Audiobook, document: TranscriptDocument) -> [AudiobookSection] {
        let sections = book.sortedSections
        let titled = sections.filter { AudiobookImportStaging.displayName(from: $0.title).caseInsensitiveCompare(book.displayTitle) != .orderedSame }
        if titled.count >= 2 {
            return sections
        }
        var headings: [AudiobookSection] = []
        for line in document.lines where line.isHeading && line.isNarrated && TranscriptText.isChapterTitle(line.text) {
            guard headings.last?.title.caseInsensitiveCompare(line.text) != .orderedSame else { continue }
            headings.append(AudiobookSection(title: line.text, startPage: line.page, endPage: line.page, startTime: line.start))
        }
        guard headings.count >= 2 else { return sections }
        if let first = headings.first, first.startTime > 1 {
            let opening = AudiobookSection(title: book.displayTitle, startPage: 1, endPage: first.startPage, startTime: 0)
            if first.title.caseInsensitiveCompare(book.displayTitle) == .orderedSame {
                headings[0] = opening
            } else {
                headings.insert(opening, at: 0)
            }
        }
        return headings
    }

    func setSpeed(_ speed: Double) {
        let clamped = min(2.0, max(0.75, (speed * 100).rounded() / 100))
        playbackRate = clamped
        audio.setPlaybackRate(Float(clamped))
    }

    func jumpToNextSection(in book: Audiobook) {
        guard isCurrent(book) else { return }
        let starts = chapters(for: book).map(\.startTime)
        if let next = PlaybackTrackNavigation.nextStart(in: starts, after: audio.currentTime) {
            seek(toSeconds: next)
        }
    }

    func jumpToPreviousSection(in book: Audiobook) {
        guard isCurrent(book) else { return }
        let starts = chapters(for: book).map(\.startTime)
        seek(toSeconds: PlaybackTrackNavigation.previousStart(in: starts, before: audio.currentTime))
    }

    func startSleepTimer(_ option: SleepDuration, currentBook: Audiobook?) {
        cancelSleepTimer()
        if let secs = option.seconds {
            sleepTimerEndsAt = Date().addingTimeInterval(secs)
            scheduleSleepTask(after: secs)
        } else if option == .endOfSection {
            guard let book = currentBook, sectionEnd(in: book) != nil else { return }
            sleepAtEndOfSection = true
        } else if option == .endOfBook {
            sleepUntilEndOfBook = true
        }
    }

    func cancelSleepTimer() {
        sleepTimerTask?.cancel()
        sleepTimerTask = nil
        sleepTimerEndsAt = nil
        sleepUntilEndOfBook = false
        sleepAtEndOfSection = false
    }

    func sectionEnd(in book: Audiobook) -> TimeInterval? {
        guard let section = currentSection(in: book) else { return nil }
        return chapters(for: book).first(where: { $0.startTime > section.startTime })?.startTime ?? book.totalAudioSeconds
    }

    private func scheduleSleepTask(after seconds: TimeInterval) {
        sleepTimerTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000))
            guard let self, !Task.isCancelled else { return }
            sleepTimerTask = nil
            pauseForSleep(fadeOverSeconds: 1.5)
        }
    }

    func pauseForSleep(fadeOverSeconds: TimeInterval) {
        cancelSleepTimer()
        saveResumePoint()
        audio.fadeOutAndPause(over: fadeOverSeconds)
    }
}

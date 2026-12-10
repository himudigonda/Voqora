import SwiftUI

struct NewAudiobookView: View {
    @EnvironmentObject var studio: StudioViewModel

    var body: some View {
        NewAudiobookContent(form: studio.audiobookForm)
    }
}

private struct NewAudiobookContent: View {
    @EnvironmentObject var vm: DashboardViewModel
    @EnvironmentObject var bookVM: AudiobookViewModel
    @EnvironmentObject var providers: LLMProviderStore
    @ObservedObject private var request = AudiobookCreateRequest.shared
    @ObservedObject var form: AudiobookCreateForm
    @State private var isChoosingFile = false
    @State private var isAddingProvider = false

    var body: some View {
        PageScaffold(
            title: "New Audiobook",
            subtitle: "Turn a document, a web page, or text you paste into an audiobook.",
            scrolls: false
        ) {
            FormColumns {
                NewAudiobookSourceSection(form: form) { isChoosingFile = true }
                NewAudiobookVoiceSection(form: form)
                NewAudiobookCleanupSection(form: form, addProvider: { isAddingProvider = true }, providerChosen: refreshEstimateIfStale)
            } side: {
                AudiobookSummaryCard(form: form) { createAudiobook() }
            }
        }
        .scrollsWhenNarrower(than: Theme.Space.formSideBySide)
        .fileImporter(isPresented: $isChoosingFile, allowedContentTypes: AudiobookImportStaging.documentTypes) { result in
            switch result {
            case let .success(url): form.load(.file(url), library: bookVM)
            case let .failure(error): bookVM.showToast("Could not open that document: \(error.localizedDescription)", kind: .error)
            }
        }
        .sheet(isPresented: $isAddingProvider, onDismiss: refreshEstimateIfStale) {
            AddProviderSheet(cleaningCount: bookVM.cleaningBookCount(using:))
                .environmentObject(vm)
                .environmentObject(providers)
        }
        .onAppear {
            form.configure(library: bookVM)
            consumePending()
        }
        .onChange(of: request.pending) { _, _ in consumePending() }
        .onChange(of: bookVM.startingProcessing) { _, isStarting in
            if !isStarting {
                consumePending()
            }
        }
        .onChange(of: form.voice) { _, _ in form.voiceDidChange() }
        .task(id: form.narrationKey) {
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            form.applyNarration(library: bookVM)
        }
    }

    private func consumePending() {
        guard let source = request.pending, !bookVM.startingProcessing else { return }
        request.pending = nil
        if bookVM.pendingSource != nil {
            bookVM.cancelUpload()
        }
        form.load(source, library: bookVM)
    }

    private func createAudiobook() {
        if form.useCleanup, providers.activeCredential == nil {
            bookVM.showToast(AudiobookViewModel.missingProviderMessage, kind: .error)
            return
        }
        Task {
            guard await form.create(library: bookVM) else { return }
            if bookVM.pendingSource == nil {
                vm.showLibrary()
            }
        }
    }

    private func refreshEstimateIfStale() {
        guard let estimate = bookVM.pendingEstimate,
              AudiobookViewModel.isEstimateStale(estimate, credential: providers.activeCredential)
        else { return }
        bookVM.refreshEstimate()
    }
}

import SwiftUI

struct AudiobookExportMenuItems: View {
    @ObservedObject var exports: AudiobookExportController
    @EnvironmentObject var shelfUploads: AudiobookshelfUploadController
    @EnvironmentObject var shelf: AudiobookshelfSettingsStore
    let book: Audiobook

    var body: some View {
        if exports.isExporting(book) {
            Button { exports.cancel() } label: {
                Label("Cancel Export", systemImage: "xmark.circle")
            }
        } else {
            Group {
                formatButtons(AudiobookExportFormat.audioFormats)
                Divider()
                formatButtons(AudiobookExportFormat.subtitleFormats)
            }
            .disabled(exports.active != nil || shelfUploads.isUploading(book) || book.status != "done")
        }
        if shelfUploads.isUploading(book) {
            Divider()
            Button { shelfUploads.cancel() } label: {
                Label("Cancel Upload", systemImage: "xmark.circle")
            }
        } else if shelf.isConfigured {
            Divider()
            Button { shelfUploads.upload(book) } label: {
                Label("Upload to Audiobookshelf", systemImage: "icloud.and.arrow.up")
            }
            .disabled(exports.active != nil || shelfUploads.active != nil || book.status != "done")
        }
    }

    private func formatButtons(_ formats: [AudiobookExportFormat]) -> some View {
        ForEach(formats) { format in
            Button { exports.export(book, as: format) } label: {
                Label(format.menuTitle, systemImage: format.systemImage)
            }
        }
    }
}

struct AudiobookExportButton: View {
    @ObservedObject var exports: AudiobookExportController
    @EnvironmentObject var shelfUploads: AudiobookshelfUploadController
    @Environment(\.voqoraTheme) private var theme
    let book: Audiobook

    private var isEnabled: Bool {
        book.status == "done"
    }

    var body: some View {
        Menu {
            AudiobookExportMenuItems(exports: exports, book: book)
        } label: {
            PlayerActionLabel(isActive: activeProgress != nil) {
                if let progress = activeProgress {
                    if progress > 0 {
                        ProgressView(value: progress)
                            .progressViewStyle(.circular)
                            .controlSize(.small)
                            .tint(theme.primary)
                    } else {
                        ProgressView()
                            .progressViewStyle(.circular)
                            .controlSize(.small)
                            .tint(theme.primary)
                    }
                } else {
                    Image(systemName: "square.and.arrow.up")
                }
            } caption: {
                Text("Export")
            }
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.4)
        .help(helpText)
        .accessibilityLabel(helpText)
    }

    private var activeProgress: Double? {
        exports.progress(for: book) ?? shelfUploads.progress(for: book)
    }

    private var helpText: String {
        if let progress = exports.progress(for: book) {
            return progress > 0 ? "Exporting, \(Int((progress * 100).rounded())) percent" : "Preparing export"
        }
        if let progress = shelfUploads.progress(for: book) {
            return "Uploading to Audiobookshelf, \(Int((progress * 100).rounded())) percent"
        }
        return "Export"
    }
}

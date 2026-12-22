import SwiftUI
import UIKit
import UniformTypeIdentifiers

extension View {
    /// Replaces `fileImporter`, which opens the file in place: in a re-signed app the system often
    /// refuses that and the tap on a file does nothing. Here the system hands over a copy.
    func backupImporter(isPresented: Binding<Bool>, onPick: @escaping (Result<URL, Error>) -> Void) -> some View {
        sheet(isPresented: isPresented) {
            BackupPicker { url in
                isPresented.wrappedValue = false
                if let url { onPick(.success(url)) }
            }
            .ignoresSafeArea()
        }
    }
}

private struct BackupPicker: UIViewControllerRepresentable {
    let onDone: (URL?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onDone: onDone) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        // Any file: a backup that went through a browser or a chat may have lost its type. The
        // content is checked when it is read.
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.json, .data], asCopy: true)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onDone: (URL?) -> Void
        init(onDone: @escaping (URL?) -> Void) { self.onDone = onDone }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) { onDone(urls.first) }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { onDone(nil) }
    }
}

/// A backup opened from Files or a share sheet ("Partager › Assiette"), once the app is set up.
/// Before that, the onboarding restores it (`OnboardingView`).
struct OpenedBackupModifier: ViewModifier {
    let isReady: Bool
    @Environment(AppState.self) private var appState
    @Environment(\.modelContext) private var modelContext
    @State private var backup: ProfileBackup?
    @State private var message: String?

    func body(content: Content) -> some View {
        content
            .onChange(of: appState.openedFile) { _, url in
                guard isReady, let url else { return }
                appState.openedFile = nil
                do { backup = try ProfileBackupService.readBackup(at: url) } catch { message = error.localizedDescription }
            }
            .confirmationDialog("Importer la sauvegarde", isPresented: Binding(get: { backup != nil }, set: { if !$0 { backup = nil } }),
                                titleVisibility: .visible, presenting: backup) { backup in
                Button("Fusionner avec mes données") { restore(backup, .merge) }
                Button("Remplacer toutes mes données", role: .destructive) { restore(backup, .replace) }
                Button("Annuler", role: .cancel) {}
            } message: { Text("Contenu : \($0.contentSummary).") }
            .alert("Sauvegarde", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(message ?? "") }
    }

    private func restore(_ backup: ProfileBackup, _ mode: ProfileImportMode) {
        do {
            message = try ProfileBackupService.importBackup(backup, mode: mode, context: modelContext).summary
        } catch {
            message = error.localizedDescription
        }
    }
}

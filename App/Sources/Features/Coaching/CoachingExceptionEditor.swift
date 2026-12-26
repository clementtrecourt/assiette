import SwiftData
import SwiftUI

/// Creates or edits an exception period (surgery, illness, travel…): date range + note.
/// The note field has the keyboard on appear; return saves.
struct CoachingExceptionEditor: View {
    /// nil = new period.
    let period: ExceptionPeriod?

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    @State private var start: Date
    @State private var end: Date
    @State private var note: String
    @State private var showDeleteConfirm = false
    @FocusState private var noteFocused: Bool

    init(period: ExceptionPeriod?) {
        self.period = period
        let today = Date.now.startOfDay
        _start = State(initialValue: period?.start ?? today)
        _end = State(initialValue: period?.end ?? today.adding(days: 6))
        _note = State(initialValue: period?.note ?? "")
    }

    private var dayCount: Int {
        let days = Calendar.current.dateComponents([.day], from: start.startOfDay, to: end.startOfDay).day ?? 0
        return max(1, days + 1)
    }

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    Section {
                        TextField("Opération, maladie, vacances…", text: $note)
                            .focused($noteFocused)
                            .submitLabel(.done)
                            .onSubmit(save)
                    } header: {
                        FormHeader("Motif")
                    }

                    Section {
                        DatePicker("Début", selection: $start, displayedComponents: .date)
                        DatePicker("Fin (incluse)", selection: $end, in: start..., displayedComponents: .date)
                    } header: {
                        FormHeader("Période")
                    } footer: {
                        FormFooter("\(dayCount) jour\(dayCount > 1 ? "s" : ""). Ces jours sont ignorés par l'estimation de la dépense, qui reste figée jusqu'au retour d'une semaine normale. Pendant la période, vous pouvez passer en mode manuel.")
                    }
                    // White would hide the selected day's (white) number.
                    .tint(Theme.calories)

                    if period != nil {
                        Section {
                            Button("Supprimer l'exception", role: .destructive) { showDeleteConfirm = true }
                                .foregroundStyle(Theme.overTarget)
                        }
                    }
                }
                .formRow()
            }
            .appForm()
            .navigationTitle(period == nil ? "Nouvelle exception" : "Exception")
            .toolbar { EditorToolbar(onCancel: { dismiss() }, onSave: save) }
            .onChange(of: start) { _, newStart in
                if end < newStart { end = newStart }
            }
            .task {
                try? await Task.sleep(for: .milliseconds(450))
                await openKeyboard { noteFocused = true } isUp: { noteFocused }
            }
            .confirmationDialog("Supprimer cette exception ?", isPresented: $showDeleteConfirm,
                                titleVisibility: .visible) {
                Button("Supprimer", role: .destructive) { deletePeriod() }
                Button("Annuler", role: .cancel) {}
            }
        }
        .appSheet([.large], background: Theme.background)
    }

    private func save() {
        let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
        let first = min(start, end).startOfDay
        let last = max(start, end).startOfDay
        if let period {
            period.start = first
            period.end = last
            period.note = trimmed
        } else {
            modelContext.insert(ExceptionPeriod(start: first, end: last, note: trimmed))
        }
        try? modelContext.save()
        CoachingStore.shared.refresh()
        dismiss()
    }

    private func deletePeriod() {
        if let period { modelContext.delete(period) }
        try? modelContext.save()
        CoachingStore.shared.refresh()
        dismiss()
    }
}

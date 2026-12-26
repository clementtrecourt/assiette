import SwiftData
import SwiftUI
import UIKit

/// Sheet to log a weighing (own NavigationStack).
struct ProgressAddWeightSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    @State private var date: Date = .now
    @State private var text: String
    @FocusState private var fieldFocused: Bool

    init(initialKg: Double?) {
        _text = State(initialValue: initialKg.map { Formatters.number($0, maxFractionDigits: 2) } ?? "")
    }

    private var parsedKg: Double? { ProgressWeightSync.parseKg(text) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    FieldRow("Poids", unit: "kg", dot: Theme.weight) {
                        TextField("0,0", text: $text)
                            .keyboardType(.decimalPad)
                            .focused($fieldFocused)
                    }
                    DatePicker("Date", selection: $date, in: ...Date.now, displayedComponents: [.date, .hourAndMinute])
                        .tint(Theme.calories)
                } footer: {
                    if !text.isEmpty && parsedKg == nil {
                        FormFooter("Saisissez un poids entre 20 et 400 kg.", color: Theme.overTarget)
                    } else {
                        FormFooter("Pour des mesures comparables, pesez-vous le matin, à jeun.")
                    }
                }
                .formRow()
            }
            .appForm()
            .navigationTitle("Nouvelle pesée")
            .toolbar { EditorToolbar(canSave: parsedKg != nil, onCancel: { dismiss() }, onSave: save) }
            .onAppear { fieldFocused = true }
            .task {
                // Fallback: inside a Form in a sheet, the field may not be in the window yet
                // at onAppear; retry once the presentation has settled (keyboard first).
                try? await Task.sleep(nanoseconds: 350_000_000)
                if !fieldFocused { fieldFocused = true }
            }
        }
        .appSheet([.medium, .large], background: Theme.background)
    }

    private func save() {
        guard let kg = parsedKg else { return }
        modelContext.insert(WeightEntry(date: date, kg: kg))
        ProgressWeightSync.syncProfileWeight(in: modelContext)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        dismiss()
    }
}

/// Row showing one weighing and the change since the previous one.
struct ProgressWeightRow: View {
    let entry: WeightEntry
    let previousKg: Double?

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(TodayDayFormat.title(for: entry.date))
                    .foregroundStyle(Theme.textPrimary)
                Text(entry.date.formatted(.dateTime.hour().minute().locale(Formatters.locale)))
                    .font(Theme.caption)
                    .monospacedDigit()
                    .foregroundStyle(Theme.textTertiary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(ProgressStats.kg(entry.kg))
                    .font(Theme.font(16, .medium, relativeTo: .body))
                    .monospacedDigit()
                    .foregroundStyle(Theme.textPrimary)
                if let previousKg {
                    Text(ProgressStats.signedKg(entry.kg - previousKg))
                        .font(Theme.caption)
                        .monospacedDigit()
                        .foregroundStyle(Theme.textTertiary)
                }
            }
        }
    }
}

/// Full history of weighings, with delete (pushed view, no NavigationStack).
struct ProgressWeightHistoryView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \WeightEntry.date, order: .reverse) private var weights: [WeightEntry]
    @State private var showingAdd = false
    @State private var undo: UndoNotice?

    var body: some View {
        List {
            if weights.isEmpty {
                ThemedUnavailableView(title: "Aucune pesée",
                                      systemImage: "scalemass",
                                      description: "Ajoutez votre première pesée pour suivre votre évolution.")
                    .listRowBackground(Color.clear)
            } else {
                Section {
                    ForEach(Array(weights.enumerated()), id: \.element.persistentModelID) { index, entry in
                        ProgressWeightRow(entry: entry,
                                          previousKg: index + 1 < weights.count ? weights[index + 1].kg : nil)
                    }
                    .onDelete(perform: delete)
                } footer: {
                    FormFooter("\(ProfileBackup.plural(weights.count, "pesée", "pesées")). Balayez une ligne vers la gauche pour la supprimer.")
                }
                .formRow()
            }
        }
        .appForm()
        .safeAreaInset(edge: .bottom, spacing: 0) { UndoStrip(notice: $undo) }
        .navigationTitle("Pesées")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Ajouter une pesée", systemImage: "plus") { showingAdd = true }
                    .labelStyle(.iconOnly)
            }
        }
        .sheet(isPresented: $showingAdd) {
            ProgressAddWeightSheet(initialKg: weights.first?.kg)
        }
    }

    private func delete(at offsets: IndexSet) {
        let context = modelContext
        let deleted = offsets.map { (date: weights[$0].date, kg: weights[$0].kg) }
        for entry in offsets.map({ weights[$0] }) { context.delete(entry) }
        ProgressWeightSync.syncProfileWeight(in: context)
        withAnimation(.quick) {
            undo = UndoNotice(text: deleted.count == 1 ? "Pesée supprimée" : "\(deleted.count) pesées supprimées") {
                for weight in deleted { context.insert(WeightEntry(date: weight.date, kg: weight.kg)) }
                ProgressWeightSync.syncProfileWeight(in: context)
            }
        }
    }
}

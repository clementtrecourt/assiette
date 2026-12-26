import PhotosUI
import SwiftData
import SwiftUI
import UIKit

/// Progress photos. They stay in the app's folder: never in backups or the server archive.
enum PhysiquePhotos {
    enum Side: String, CaseIterable, Identifiable {
        case front, profile
        var id: String { rawValue }
        var title: String { self == .front ? "Face" : "Profil" }
    }

    private static var folder: URL { URL.applicationSupportDirectory.appending(path: "Physique", directoryHint: .isDirectory) }

    private static func url(_ day: String, _ side: Side) -> URL { folder.appending(path: "\(day)-\(side.rawValue).jpg") }

    static func save(_ image: UIImage, day: String, side: Side) throws {
        let longest = max(image.size.width, image.size.height)
        let scale = min(1, 1600 / max(longest, 1))
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        let small = UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
        guard let data = small.jpegData(compressionQuality: 0.85) else { throw CocoaError(.fileWriteUnknown) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try data.write(to: url(day, side), options: [.atomic, .completeFileProtection])
    }

    static func image(_ day: String, _ side: Side) -> UIImage? { UIImage(contentsOfFile: url(day, side).path) }

    /// Days with a photo of that side, oldest first.
    static func days(_ side: Side) -> [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        let suffix = "-\(side.rawValue).jpg"
        return names.filter { $0.hasSuffix(suffix) }.map { String($0.dropLast(suffix.count)) }.sorted()
    }

    static func delete(_ day: String, _ side: Side) { try? FileManager.default.removeItem(at: url(day, side)) }

    static func erase() { try? FileManager.default.removeItem(at: folder) }
}

/// Weekly waist measurement and photos, read against the weight.
struct PhysiqueView: View {
    @Query private var weights: [WeightEntry]
    @State private var store = PlanStore.shared
    @State private var text = ""
    @State private var side = PhysiquePhotos.Side.front
    @State private var libraryItem: PhotosPickerItem?
    @State private var isShooting = false
    @State private var photoError: String?
    /// Bumped after each photo change: the files are not observable.
    @State private var photoTick = 0
    @FocusState private var isFocused: Bool
    @Environment(\.slideCover) private var slideCover

    init() {
        let start = Date.now.startOfDay.adding(days: -400)
        _weights = Query(filter: #Predicate<WeightEntry> { $0.date >= start }, sort: \WeightEntry.date)
    }

    private var today: String { EngineDayKey.string(.now) }

    private var cm: Double? {
        CustomFoodsNumber.parse(text).flatMap { (40...200).contains($0) ? $0 : nil }
    }

    var body: some View {
        ToolPage(title: AppTool.physique.title) {
            ToolCard {
                VStack(alignment: .leading, spacing: 8) {
                    FieldRow("Tour de taille", unit: "cm") { TextField("0", text: $text).keyboardType(.decimalPad) }.focused($isFocused)
                    ToolNote("Au nombril, le matin à jeun, ventre relâché. Une fois par semaine suffit.")
                }
            }
            verdict
            photos
            history
        } footer: {
            PinnedButton(title: "Enregistrer la mesure", isEnabled: cm != nil, action: save)
        }
        .task {
            await SlideCoverMotion.untilSettled(slideCover)
            if store.plan.waists.contains(where: { $0.day == today }) == false { await openKeyboard { isFocused = true } isUp: { isFocused } }
        }
        .onChange(of: libraryItem) { _, item in
            guard let item else { return }
            Task {
                defer { libraryItem = nil }
                guard let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) else {
                    photoError = "Cette photo n'a pas pu être lue."
                    return
                }
                keep(image)
            }
        }
        .fullScreenCover(isPresented: $isShooting) {
            PhysiqueCamera { image in
                isShooting = false
                if let image { keep(image) }
            }
            .ignoresSafeArea()
        }
    }

    @ViewBuilder
    private var verdict: some View {
        if let change = store.plan.waistChange() {
            let delta = change.last.cm - change.first.cm
            let limit = store.plan.waistLimitCm
            let isGain = store.plan.phase(on: .now)?.isGain ?? false
            let detail = "\(CoachingFormat.signed(delta, digits: 1)) cm depuis le \(day(change.first.day))\(weightChange(since: change.first.day))."
            if change.first.day == change.last.day {
                ToolVerdict(title: "Point de départ : \(cmText(change.last.cm))", detail: "La prochaine mesure donnera la direction.")
            } else if !isGain {
                ToolVerdict(title: cmText(change.last.cm), detail: detail)
            } else if delta >= limit {
                ToolVerdict(title: "Limite atteinte", detail: "\(detail) Votre plan arrête la prise à +\(Formatters.number(limit)) cm : passez en maintien.", color: Theme.overTarget)
            } else if delta >= limit * 0.4 {
                ToolVerdict(title: "À surveiller", detail: "\(detail) Encore \(Formatters.number(limit - delta)) cm avant la limite. Mesurez de nouveau avant de toucher aux calories.", color: Theme.fat)
            } else {
                ToolVerdict(title: "La prise reste propre", detail: detail, color: Theme.good)
            }
        } else {
            ToolVerdict(title: "Aucune mesure", detail: "Le tour de taille dit si le poids pris est surtout du gras. Commencez aujourd'hui.")
        }
    }

    private var photos: some View {
        let _ = photoTick
        let days = PhysiquePhotos.days(side)
        return ToolCard {
            VStack(spacing: 12) {
                ToolSegments(options: PhysiquePhotos.Side.allCases.map { ($0, $0.title) }, selection: $side)
                HStack(spacing: 10) {
                    photo(days.first, placeholder: "Première photo")
                    photo(days.count > 1 ? days.last : nil, placeholder: "Dernière photo")
                }
                HStack(spacing: 8) {
                    if UIImagePickerController.isSourceTypeAvailable(.camera) {
                        Button { isShooting = true } label: { CoachingChipLabel(title: "Photo", systemImage: "camera") }
                            .buttonStyle(.plain)
                    }
                    PhotosPicker(selection: $libraryItem, matching: .images) {
                        CoachingChipLabel(title: "Photothèque", systemImage: "photo")
                    }
                    .buttonStyle(.plain)
                }
                if let photoError { Text(photoError).font(Theme.caption).foregroundStyle(Theme.overTarget) }
                ToolNote("Les photos restent sur l'iPhone. Elles ne partent ni dans les sauvegardes Assiette ni vers le serveur.")
            }
        }
    }

    private func photo(_ key: String?, placeholder: String) -> some View {
        VStack(spacing: 6) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.raised2)
                if let key, let image = PhysiquePhotos.image(key, side) {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Image(systemName: "figure.stand").font(.system(size: 54, weight: .ultraLight)).foregroundStyle(Theme.textQuaternary)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 210)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contextMenu {
                if let key {
                    Button("Supprimer", systemImage: "trash", role: .destructive) {
                        PhysiquePhotos.delete(key, side)
                        photoTick += 1
                    }
                }
            }
            Text(key.map(day) ?? placeholder).font(Theme.caption).foregroundStyle(Theme.textSecondary)
        }
    }

    @ViewBuilder
    private var history: some View {
        let waists = store.plan.waists.sorted { $0.day > $1.day }
        if !waists.isEmpty {
            ToolCard {
                VStack(spacing: 0) {
                    ForEach(waists.prefix(12)) { waist in
                        InfoRow(label: day(waist.day), value: cmText(waist.cm))
                            .contextMenu {
                                Button("Supprimer", systemImage: "trash", role: .destructive) {
                                    store.plan.waists.removeAll { $0.day == waist.day }
                                }
                            }
                    }
                }
            }
        }
    }

    private func cmText(_ value: Double) -> String { "\(Formatters.number(value)) cm" }

    private func day(_ key: String) -> String { EngineDayKey.date(key).map(CoachingFormat.dayYear) ?? key }

    private func weightChange(since key: String) -> String {
        let byDay = ToolWeights.byDay(weights)
        guard let start = EngineDayKey.date(key), let before = EngineRoadmap.weekAverage(byDay, endingOn: start),
              let now = EngineRoadmap.weekAverage(byDay, endingOn: Date.now.startOfDay) else { return "" }
        return ", pour \(CoachingFormat.signed(now - before, digits: 1)) kg"
    }

    private func keep(_ image: UIImage) {
        do {
            try PhysiquePhotos.save(image, day: today, side: side)
            photoError = nil
            photoTick += 1
        } catch {
            photoError = "La photo n'a pas pu être enregistrée."
        }
    }

    private func save() {
        guard let cm else { return }
        var waists = store.plan.waists.filter { $0.day != today }
        waists.append(.init(day: today, cm: cm))
        store.plan.waists = waists.sorted { $0.day < $1.day }
        text = ""
        isFocused = false
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }
}

/// System camera with a centre line and a waist line, so photos can be framed the same way.
private struct PhysiqueCamera: UIViewControllerRepresentable {
    let onDone: (UIImage?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onDone: onDone) }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        let bounds = UIScreen.main.bounds
        let guide = GuideView(frame: CGRect(x: 0, y: 0, width: bounds.width, height: bounds.width * 4 / 3 + 60))
        guide.backgroundColor = .clear
        guide.isUserInteractionEnabled = false
        picker.cameraOverlayView = guide
        return picker
    }

    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let onDone: (UIImage?) -> Void
        init(onDone: @escaping (UIImage?) -> Void) { self.onDone = onDone }

        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            onDone(info[.originalImage] as? UIImage)
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { onDone(nil) }
    }

    private final class GuideView: UIView {
        override func draw(_ rect: CGRect) {
            let path = UIBezierPath()
            path.move(to: CGPoint(x: rect.midX, y: 60))
            path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
            path.move(to: CGPoint(x: rect.width * 0.2, y: rect.midY + 30))
            path.addLine(to: CGPoint(x: rect.width * 0.8, y: rect.midY + 30))
            path.setLineDash([6, 6], count: 2, phase: 0)
            UIColor.white.withAlphaComponent(0.55).setStroke()
            path.stroke()
        }
    }
}

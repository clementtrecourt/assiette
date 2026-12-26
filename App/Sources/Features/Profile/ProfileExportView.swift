import SwiftData
import SwiftUI

/// Pushed screen that writes the export files to the temp directory and offers them via ShareLink.
struct ProfileExportView: View {
    @Environment(\.modelContext) private var modelContext

    private struct Files {
        var csv: URL
        var json: URL
        var entryCount: Int
        var summary: String
    }

    @State private var files: Files?
    @State private var errorMessage: String?

    var body: some View {
        Form {
            Group {
                if let files {
                    Section {
                        ShareLink(item: files.csv) {
                            exportRow(title: "Journal (CSV)", detail: files.csv.lastPathComponent, systemImage: "tablecells")
                        }
                        .disabled(files.entryCount == 0)
                    } header: {
                        FormHeader("Tableur")
                    } footer: {
                        FormFooter(files.entryCount == 0
                             ? "Votre journal est vide."
                             : "\(ProfileBackup.plural(files.entryCount, "entrée", "entrées")), séparateur point-virgule, compatible Excel et Numbers. Colonnes : date, repas, aliment, marque, quantité, kcal, protéines, glucides, lipides, fibres.")
                    }
                    Section {
                        ShareLink(item: files.json) {
                            exportRow(title: "Sauvegarde complète (JSON)", detail: files.json.lastPathComponent, systemImage: "externaldrive.fill")
                        }
                    } header: {
                        FormHeader("Sauvegarde")
                    } footer: {
                        FormFooter("Contenu : \(files.summary). Restaurez-la depuis Profil › Données › Importer une sauvegarde, ou lors de la configuration initiale.")
                    }
                } else if let errorMessage {
                    Section {
                        Label(errorMessage, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(Theme.overTarget)
                        Button("Réessayer") { generate() }
                    }
                } else {
                    Section {
                        HStack(spacing: 12) {
                            ProgressView().tint(Theme.textTertiary)
                            Text("Préparation des fichiers…").foregroundStyle(Theme.textSecondary)
                        }
                    }
                }
            }
            .formRow()
        }
        .appForm()
        .navigationTitle("Exporter")
        .task { generate() }
        .refreshable { generate() }
    }

    private func exportRow(title: String, detail: String, systemImage: String) -> some View {
        HStack(spacing: 14) {
            Image(systemName: systemImage)
                .font(.system(size: 18, weight: .medium))
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail)
                    .font(Theme.caption)
                    .foregroundStyle(Theme.textTertiary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Image(systemName: "square.and.arrow.up")
                .font(.system(size: 16, weight: .medium))
        }
        .foregroundStyle(Theme.textPrimary)
        .padding(.vertical, 4)
    }

    private func generate() {
        do {
            let result = try ProfileBackupService.writeExportFiles(context: modelContext)
            files = Files(csv: result.csv, json: result.json, entryCount: result.entryCount,
                          summary: result.backup.contentSummary)
            errorMessage = nil
        } catch {
            files = nil
            errorMessage = "Impossible de préparer l'export : \(error.localizedDescription)"
        }
    }
}

/// About screen: version, dataset, licenses and links.
struct ProfileAboutView: View {
    static var appVersion: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "—"
        let build = info?["CFBundleVersion"] as? String
        if let build, build != version { return "\(version) (\(build))" }
        return version
    }

    private let database = FoodDatabase.shared
    @State private var showsFluentLicense = false

    var body: some View {
        Form {
            Group {
                Section {
                    VStack(spacing: 8) {
                        Image(systemName: "fork.knife")
                            .font(.system(size: 26, weight: .medium))
                            .foregroundStyle(Theme.onAccent)
                            .frame(width: 60, height: 60)
                            .background(Theme.accent, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        Text("Assiette").font(Theme.title)
                        Text("Version \(Self.appVersion)")
                            .font(Theme.callout)
                            .monospacedDigit()
                            .foregroundStyle(Theme.textSecondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                }

                Section {
                    if database.isAvailable {
                        InfoRow(label: "Aliments", value: Formatters.number(Double(database.count), maxFractionDigits: 0))
                        InfoRow(label: "Jeu de données", value: database.datasetVersion)
                    } else {
                        Label(database.openError ?? "Base d'aliments indisponible.", systemImage: "exclamationmark.triangle")
                            .foregroundStyle(Theme.overTarget)
                    }
                    InfoRow(label: "Widget", value: WidgetStatus.text)
                } header: {
                    FormHeader("Application")
                }

                Section {
                    link("opennutrition.app", "https://www.opennutrition.app")
                    link("openfoodfacts.org", "https://world.openfoodfacts.org")
                    link("Licence ODbL", "https://opendatacommons.org/licenses/odbl/1-0/")
                    Button { showsFluentLicense = true } label: { linkLabel("Licence Fluent Emoji (MIT)", "chevron.right") }
                        .buttonStyle(.plain)
                } header: {
                    FormHeader("Sources et licences")
                } footer: {
                    FormFooter("Les données nutritionnelles proviennent d'OpenNutrition, mises à disposition sous la licence Open Database License (ODbL) v1.0. Vous êtes libre de partager, modifier et utiliser cette base, à condition de citer la source, de partager à l'identique les bases dérivées et de les garder ouvertes.\n\nLes produits récupérés en ligne par code-barres proviennent d'Open Food Facts (© contributeurs Open Food Facts), également sous licence ODbL ; les images et contenus éventuels sont sous licence CC BY-SA.\n\nLes illustrations des aliments proviennent d'OpenNutrition et de Fluent Emoji (© Microsoft Corporation), sous licence MIT. Polices DM Sans, Unbounded et Archivo, sous licence SIL Open Font License 1.1.\n\nLes objectifs sont des estimations (formule de Mifflin-St Jeor) et ne remplacent pas l'avis d'un professionnel de santé.")
                }
            }
            .formRow()
        }
        .appForm()
        .navigationTitle("À propos")
        .slideCover(isPresented: $showsFluentLicense) {
            ProfileAboutLicenseSheet(title: "Fluent Emoji",
                                     resource: "FluentEmoji-LICENSE",
                                     sourceURL: URL(string: "https://github.com/microsoft/fluentui-emoji"))
        }
    }

    private func link(_ title: String, _ address: String) -> some View {
        Link(destination: URL(string: address)!) { linkLabel(title, "arrow.up.right.square") }
    }

    private func linkLabel(_ title: String, _ accessory: String) -> some View {
        HStack {
            Text(title).foregroundStyle(Theme.textPrimary)
            Spacer(minLength: 8)
            Image(systemName: accessory)
                .font(.system(size: accessory == "chevron.right" ? 13 : 16, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.2))
        }
        .contentShape(Rectangle())
    }
}

/// License text bundled as `<resource>.txt` (e.g. FluentEmoji-LICENSE.txt), shown from About.
private struct ProfileAboutLicenseSheet: View {
    let title: String
    let resource: String
    let sourceURL: URL?

    @Environment(\.dismiss) private var dismiss

    private var text: String {
        guard let url = Bundle.main.url(forResource: resource, withExtension: "txt"),
              let content = try? String(contentsOf: url, encoding: .utf8) else {
            return "Texte de la licence introuvable dans l'application."
        }
        return content
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(text)
                        .font(.system(.footnote, design: .monospaced))
                        .foregroundStyle(Theme.textBody)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if let sourceURL {
                        Link(destination: sourceURL) {
                            Label(sourceURL.host ?? sourceURL.absoluteString, systemImage: "safari")
                        }
                        .font(Theme.body)
                        .tint(Theme.textPrimary)
                    }
                }
                .padding(16)
            }
            .themedBackground()
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { EditorToolbar(cancelTitle: "Fermer", onCancel: { dismiss() }) }
        }
    }
}

import SwiftUI
import UIKit

@main struct CrimipediaApp: App {
    @StateObject private var store = ArchiveStore()
    @StateObject private var dossier = PersonalArchive()
    @StateObject private var memory = ArchiveNavigationMemory(reset: ProcessInfo.processInfo.arguments.contains("--reset-navigation"))
    @Environment(\.scenePhase) private var scenePhase
    init() {
        let appearance = UINavigationBarAppearance(); appearance.configureWithOpaqueBackground()
        appearance.backgroundColor = UIColor(red: 0.045, green: 0.055, blue: 0.067, alpha: 1)
        appearance.titleTextAttributes = [.foregroundColor: UIColor.white, .font: UIFont(name: "Roboto-Bold", size: 18) ?? .boldSystemFont(ofSize: 18)]
        UINavigationBar.appearance().standardAppearance = appearance; UINavigationBar.appearance().scrollEdgeAppearance = appearance
    }
    var body: some Scene {
        WindowGroup {
            ArchiveRoot().environmentObject(store).environmentObject(dossier).environmentObject(memory)
                .environment(\.locale, Locale(identifier: "es_ES")).preferredColorScheme(.dark)
                .tint(ArchiveTheme.accent).font(ArchiveTheme.text()).task {
                    await store.load()
                    if store.payload != nil { dossier.configure(aliases: store.dossierAliases); memory.validatePaths(knownIDs: Set(store.byID.keys)) }
                }
                .onChange(of: scenePhase) { _, phase in if phase != .active { memory.flush() } }
        }
    }
}
struct ArchiveRoot: View {
    @EnvironmentObject private var store: ArchiveStore
    @EnvironmentObject private var dossier: PersonalArchive
    @EnvironmentObject private var memory: ArchiveNavigationMemory
    private var section: ArchiveSection { memory.section }
    private var path: Binding<[String]> { memory.binding(for: section, \.path) }
    var body: some View {
        NavigationStack(path: path) {
            Group {
                if let failure = store.failure { ContentUnavailableView("Archivo no disponible", systemImage: "exclamationmark.triangle", description: Text(failure)) }
                else if store.payload == nil { ProgressView("Abriendo Crimipedia…").frame(maxWidth: .infinity, maxHeight: .infinity) }
                else {
                    switch section {
                    case .map: MainMapScreen { id in memory.update(.map) { $0.path.append(id) } }
                    case .about: ArchiveAboutScreen()
                    case .dossier: DossierScreen()
                    default: CatalogScreen(section: section).id(section)
                    }
                }
            }
            .background(ArchiveTheme.canvas).navigationTitle(section.rawValue).navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: String.self) { id in
                if let record = store.byID[id] {
                    if record.personId != nil { PersonScreen(record: record) }
                    else { CaseScreen(record: record) }
                } else { ContentUnavailableView("Expediente no disponible", systemImage: "doc.questionmark") }
            }
        }
        .id(section)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            ArchiveBottomNavigation(selection: section) { next in
                memory.select(next)
            }
        }
        .alert("Expediente personal", isPresented: Binding(get: { dossier.storageError != nil }, set: { if !$0 { dossier.storageError = nil } })) {
            Button("Aceptar") { dossier.storageError = nil }
        } message: { Text(dossier.storageError ?? "") }
    }
}

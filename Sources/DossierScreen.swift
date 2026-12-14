import SwiftUI
import UniformTypeIdentifiers

struct DossierScreen: View {
    @EnvironmentObject private var store: ArchiveStore
    @EnvironmentObject private var dossier: PersonalArchive
    @EnvironmentObject private var memory: ArchiveNavigationMemory
    @State private var exported: DossierFile?
    @State private var exportSheet = false
    @State private var importSheet = false
    @State private var error: String?
    private var context: ArchiveCategoryContext { memory.context(for: .dossier) }
    private var query: Binding<String> { memory.binding(for: .dossier, \.query) }
    private var collection: Binding<String> { memory.binding(for: .dossier, \.facet) }
    var collections: [String] { ["Todas"] + Array(Set(dossier.document.notes.values.map(\.collection).filter { !$0.isEmpty })).sorted() }
    var records: [ArchiveRecord] {
        let candidates = dossier.document.saved.compactMap { store.byDossierKey[$0] ?? store.byID[$0] }.filter { record in
            context.facet == "Todas" || dossier.note(for: record.id)?.collection == context.facet
        }
        return store.prepared.ordered(candidates, query: ArchiveSearch.Query(context.query))
    }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("Tu selección se guarda en este iPhone. Las copias también son compatibles con Crimipedia para Windows.").font(ArchiveTheme.text(14)).foregroundStyle(ArchiveTheme.muted)
                HStack { Button("Guardar copia") { do { exported = DossierFile(data: try dossier.export()); exportSheet = true } catch { self.error = error.localizedDescription } }; Spacer(); Button("Restaurar copia") { importSheet = true } }.font(ArchiveTheme.text(15))
                if collections.count > 1 { Picker("Colección", selection: collection) { ForEach(collections, id: \.self) { Text($0) } } }
                if let key = dossier.document.resumeKey, let record = store.byDossierKey[key] {
                    NavigationLink(value: record.id) { Label("Continuar: " + record.displayTitle, systemImage: "arrow.uturn.forward") }.font(ArchiveTheme.text(14))
                }
                if let storageError = dossier.storageError { Text(storageError).foregroundStyle(ArchiveTheme.yellow) }
                if let recoveryNotice = dossier.recoveryNotice { Text(recoveryNotice).font(ArchiveTheme.text(13)).foregroundStyle(ArchiveTheme.muted) }
                if records.isEmpty { ContentUnavailableView("Expediente personal", systemImage: "bookmark", description: Text("Guarda una ficha con el botón del marcador para encontrarla aquí y añadir tus notas.")) }
                LazyVStack(spacing: 10) { ForEach(records) { record in NavigationLink(value: record.id) { RecordCard(record: record, query: ArchiveSearch.Query(context.query)) }.buttonStyle(.plain).id(record.id) } }.scrollTargetLayout()
                let unavailable = dossier.document.saved.filter { store.byDossierKey[$0] == nil && store.byID[$0] == nil }.count
                if unavailable > 0 { Text("\(unavailable) fichas de la copia no están en esta edición. Se conservan en tus próximas copias.").font(ArchiveTheme.text(13)).foregroundStyle(ArchiveTheme.muted) }
            }.padding(20)
        }.background(ArchiveTheme.canvas).scrollPosition(id: memory.binding(for: .dossier, \.scrollID), anchor: .top)
            .scrollDismissesKeyboard(.interactively)
            .searchable(text: query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Buscar en mi expediente")
            .fileExporter(isPresented: $exportSheet, document: exported, contentType: .json, defaultFilename: "Crimipedia-expediente") { result in if case .failure(let failure) = result { error = failure.localizedDescription } }
            .fileImporter(isPresented: $importSheet, allowedContentTypes: [.json]) { result in
                do { let url = try result.get(); let access = url.startAccessingSecurityScopedResource(); defer { if access { url.stopAccessingSecurityScopedResource() } }; try dossier.restore(Data(contentsOf: url)) }
                catch { self.error = error.localizedDescription }
            }
            .alert("Expediente personal", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) { Button("Aceptar") { error = nil } } message: { Text(error ?? "") }
    }
}
struct ArchiveAboutScreen: View {
    @EnvironmentObject private var memory: ArchiveNavigationMemory
    private let sections: [(String, String)] = [
        ("Mapa", "Explora los expedientes por su ubicación principal. Los números agrupan marcadores próximos. Al elegir un caso se abre su ficha completa. Las ubicaciones de detención y hallazgo se consultan dentro del expediente. Crímenes utiliza verde, Terrorismo rojo y Violaciones amarillo. El callejero de Apple Maps se carga por Internet cuando el mapa está visible. Sin conexión o al elegir Mapa local se muestran las coordenadas sobre cartografía básica Natural Earth, sin detalle de calles."),
        ("Crímenes", "Homicidios y asesinatos no terroristas ocurridos en España, separados de Terrorismo y Violaciones. Las fichas reúnen las imágenes, el resumen, la cronología y los lugares documentados."),
        ("Terrorismo", "Víctimas y hechos clasificados como terrorismo. El encabezado muestra los nombres de las víctimas. La atribución registrada no equivale por sí sola a una condena individual."),
        ("Violaciones", "Selección de agresores sexuales con condenas documentadas por hechos reiterados sin homicidio. Se conservan los nombres y los alias periodísticos conocidos. No constituye un censo completo."),
        ("Personas", "Perfiles nominales de víctimas y victimarios. Abrir Expediente lleva al caso vinculado. Cuando falta un retrato se utiliza un crespón negro o una silueta con capucha, manteniendo el nombre de la persona."),
        ("Expediente personal", "Selecciones, notas y colecciones guardadas en este iPhone. Las copias se pueden intercambiar con Crimipedia para Windows. Las notas diferentes se conservan al restaurar y las fichas que falten en una edición siguen en la copia. Conserva una copia antes de eliminar o reinstalar la aplicación."),
        ("Sobre el archivo", "Crimipedia 9.29 · adaptación nativa para iPhone y iPad. La barra inferior se mantiene visible dentro de las fichas y se desliza horizontalmente para acceder a las siete categorías. Cada categoría conserva tu búsqueda, filtros y punto de lectura. Datos e imágenes integrados, sin enlaces de prensa. Las fichas y las fotografías se consultan sin conexión; solo el callejero de Apple Maps utiliza Internet. La cabecera de cada expediente permanece fija al seleccionar otras ubicaciones. Se conserva la precisión de las fechas conocidas; dos lugares sin fechas individuales no se muestran como un recorrido demostrado. Los registros históricos pueden estar incompletos.\n\nCartografía online: Apple Maps. Respaldo local: Natural Earth. Tipografía Roboto; créditos de fotografías y licencias conservados dentro del archivo integrado.")
    ]
    var body: some View {
        ScrollView { VStack(alignment: .leading, spacing: 25) { ForEach(Array(sections.enumerated()), id: \.offset) { _, item in VStack(alignment: .leading, spacing: 10) { Text(item.0).font(ArchiveTheme.bold(22)).accessibilityIdentifier("about-heading-" + item.0); Text(item.1).font(ArchiveTheme.text(16)).foregroundStyle(ArchiveTheme.muted).lineSpacing(4) }.id(item.0) } }.padding(22).scrollTargetLayout() }.background(ArchiveTheme.canvas).accessibilityIdentifier("aboutArchiveContent").scrollPosition(id: memory.binding(for: .about, \.scrollID), anchor: .top)
    }
}

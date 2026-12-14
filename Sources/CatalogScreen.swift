import SwiftUI

enum ArchiveCatalogFilter {
    static func apply(_ source: [ArchiveRecord], section: ArchiveSection, context: ArchiveCategoryContext, index: ArchivePreparedIndex, byID: [String: ArchiveRecord]) -> [ArchiveRecord] {
        let query = ArchiveSearch.Query(context.query)
        let start = ArchiveDates.calendar.startOfDay(for: context.begin), end = ArchiveDates.endOfDay(context.end)
        let filtered = source.filter { record in
            if context.facet != "Todas" {
                if section == .people && record.status != context.facet { return false }
                if section == .terrorism && !record.organizations.contains(context.facet) { return false }
                if section != .people && section != .terrorism && !record.provinces.contains(context.facet) { return false }
            }
            if context.hasRange && !index.overlaps(record, start: start, end: end) { return false }
            if context.judgment != "Todas" {
                let documented = record.personId == nil ? record.hasDocumentedJudgment : record.linked.compactMap { byID[$0] }.contains(where: \.hasDocumentedJudgment)
                if (context.judgment == "Con resolución") != documented { return false }
            }
            return true
        }
        return index.ordered(filtered, query: query, order: context.order)
    }
}

struct CatalogScreen: View {
    let section: ArchiveSection
    @EnvironmentObject private var store: ArchiveStore
    @EnvironmentObject private var memory: ArchiveNavigationMemory
    @State private var dateSheet = false
    @State private var visible: [ArchiveRecord] = []
    private var context: ArchiveCategoryContext { memory.context(for: section) }
    private func binding<Value: Equatable>(_ key: WritableKeyPath<ArchiveCategoryContext, Value>) -> Binding<Value> { memory.binding(for: section, key) }
    private var facets: [String] { store.prepared.facets[section.rawValue] ?? ["Todas"] }
    private var facetTitle: String { section == .terrorism ? "Grupo" : section == .people ? "Papel" : "Provincia" }
    private var filterID: String { [context.query, context.facet, context.judgment, String(context.order), String(context.hasRange), String(context.begin.timeIntervalSince1970), String(context.end.timeIntervalSince1970)].joined(separator: "|") }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("\(visible.count.formatted(.number.locale(Locale(identifier: "es_ES")))) \(section == .people ? "personas" : section == .sexual ? "perfiles" : "expedientes")").font(ArchiveTheme.text(14)).foregroundStyle(ArchiveTheme.muted).accessibilityIdentifier("catalogCount")
                VStack(spacing: 10) {
                    HStack { Text(facetTitle).foregroundStyle(ArchiveTheme.muted); Spacer(); Picker(facetTitle, selection: binding(\.facet)) { ForEach(facets, id: \.self) { Text($0) } }.tint(.white) }
                    Button { dateSheet = true } label: { HStack { Text("Fecha").foregroundStyle(ArchiveTheme.muted); Spacer(); Text(context.hasRange ? context.begin.formatted(date: .numeric, time: .omitted) + " — " + context.end.formatted(date: .numeric, time: .omitted) : "Inicio/Fin").multilineTextAlignment(.trailing); Image(systemName: "calendar") }.foregroundStyle(.white) }.accessibilityIdentifier("dateRange")
                    HStack { Text("Resolución").foregroundStyle(ArchiveTheme.muted); Spacer(); Picker("Resolución", selection: binding(\.judgment)) { Text("Todas").tag("Todas"); Text("Documentada").tag("Con resolución"); Text("No documentada").tag("Sin resolución") }.tint(.white) }
                    if context.facet != "Todas" || context.judgment != "Todas" || context.hasRange || !context.query.isEmpty {
                        Button("Limpiar filtros") { memory.update(section) { $0.facet = "Todas"; $0.judgment = "Todas"; $0.hasRange = false; $0.query = ""; $0.scrollID = nil } }.font(ArchiveTheme.text(14)).frame(maxWidth: .infinity, alignment: .trailing)
                    }
                }.padding(14).background(ArchiveTheme.surface, in: RoundedRectangle(cornerRadius: 12))
                HStack {
                    Text("Orden").font(ArchiveTheme.text(14)).foregroundStyle(ArchiveTheme.muted); Spacer()
                    Picker("Orden", selection: binding(\.order)) { Text(section == .crimes ? "Víctima A–Z" : "Nombre A–Z").tag(0); Text(section == .crimes ? "Víctima Z–A" : "Nombre Z–A").tag(1); Text("Fecha antigua").tag(2); Text("Fecha reciente").tag(3) }.labelsHidden().tint(ArchiveTheme.muted).accessibilityLabel("Orden del catálogo")
                }
                if !ArchiveSearch.Query(context.query).isEmpty { Text("Prioridad a nombres y alias coincidentes").font(ArchiveTheme.text(12)).foregroundStyle(ArchiveTheme.muted) }
                LazyVStack(spacing: 9) {
                    ForEach(visible) { record in
                        NavigationLink(value: record.id) { RecordCard(record: record, query: ArchiveSearch.Query(context.query)) }.buttonStyle(.plain).id(record.id).accessibilityIdentifier("record-" + record.id)
                    }
                }.scrollTargetLayout()
                if visible.isEmpty { ContentUnavailableView.search(text: context.query) }
            }.padding(18)
        }
        .scrollPosition(id: binding(\.scrollID), anchor: .top)
        .accessibilityIdentifier("catalogContent").scrollDismissesKeyboard(.interactively)
        .searchable(text: binding(\.query), placement: .navigationBarDrawer(displayMode: .always), prompt: section == .crimes ? "Buscar un crimen" : "Buscar en el archivo")
        .onChange(of: filterID) { _, _ in memory.update(section) { $0.scrollID = nil } }
        .task(id: filterID) {
            let snapshot = context, source = store.records(in: section), index = store.prepared, known = store.byID, currentSection = self.section
            do {
                try await Task.sleep(for: .milliseconds(150)); try Task.checkCancellation()
                let result = await Task.detached(priority: .userInitiated) { ArchiveCatalogFilter.apply(source, section: currentSection, context: snapshot, index: index, byID: known) }.value
                try Task.checkCancellation(); visible = result
            } catch {}
        }
        .sheet(isPresented: $dateSheet) {
            DateRangeSheet(begin: context.begin, end: context.end) { start, finish in memory.update(section) { $0.begin = min(start, finish); $0.end = max(start, finish); $0.hasRange = true } } clear: { memory.update(section) { $0.hasRange = false } }
        }
    }
}

struct RecordCard: View {
    let record: ArchiveRecord
    var query = ArchiveSearch.Query("")
    @EnvironmentObject private var store: ArchiveStore
    var body: some View {
        HStack(spacing: 12) {
            if let pid = record.personId {
                LocalPicture(path: store.person(pid)?.portrait ?? (record.isVictim ? "ribbon.png" : "hood.png"), maxPixel: 180, fallback: record.isVictim ? "ribbon.png" : "hood.png").frame(width: 58, height: 68)
            }
            VStack(alignment: .leading, spacing: 6) {
                let tag = record.personId != nil ? record.status : record.section == "Terrorismo" ? "VÍCTIMA DE TERRORISMO" : record.section == "Violaciones" ? record.knownAs : record.pressCaption
                if !tag.isEmpty { Text(tag).font(ArchiveTheme.bold(11)).foregroundStyle(ArchiveTheme.muted) }
                Text(record.displayTitle).font(ArchiveTheme.bold(17)).foregroundStyle(.white).fixedSize(horizontal: false, vertical: true)
                if record.personId == nil { Text([record.date, record.place].filter { !$0.isEmpty }.joined(separator: " · ")).font(ArchiveTheme.text(13)).foregroundStyle(ArchiveTheme.muted).lineLimit(2) }
                if let reason = store.prepared.reason(record, query: query) { Text(reason).font(ArchiveTheme.text(11)).foregroundStyle(ArchiveTheme.muted) }
            }
            Spacer(minLength: 2); Image(systemName: "chevron.right").font(.caption).foregroundStyle(ArchiveTheme.muted)
        }.padding(14).frame(maxWidth: .infinity, alignment: .leading).background(ArchiveTheme.surface, in: RoundedRectangle(cornerRadius: 12))
    }
}
struct DateRangeSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State var begin: Date
    @State var end: Date
    let apply: (Date, Date) -> Void
    let clear: () -> Void
    var body: some View {
        NavigationStack {
            ScrollView { VStack(alignment: .leading, spacing: 18) { Text("INICIO").font(ArchiveTheme.bold(12)); DatePicker("Inicio", selection: $begin, displayedComponents: .date).datePickerStyle(.graphical); Text("FIN").font(ArchiveTheme.bold(12)); DatePicker("Fin", selection: $end, displayedComponents: .date).datePickerStyle(.graphical) }.padding(20) }
                .navigationTitle("Inicio/Fin").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .topBarLeading) { Button("Borrar") { clear(); dismiss() } }; ToolbarItem(placement: .topBarTrailing) { Button("Aplicar") { apply(begin, end); dismiss() }.bold() } }
        }.tint(ArchiveTheme.accent)
    }
}

import SwiftUI

// Vertical detail pages inherit their width from the available container. A
// panoramic image must never enlarge the scroll viewport or linked buttons.
private struct DetailScrollView<Content: View>: View {
    let identifier: String
    let recordID: String
    let content: Content
    @EnvironmentObject private var memory: ArchiveNavigationMemory
    init(identifier: String, recordID: String, @ViewBuilder content: () -> Content) {
        self.identifier = identifier
        self.recordID = recordID
        self.content = content()
    }
    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                content.frame(width: geometry.size.width, alignment: .leading)
            }
            .frame(width: geometry.size.width)
            .scrollPosition(id: memory.detailPosition(for: recordID), anchor: .top)
            .accessibilityIdentifier(identifier)
        }
    }
}

struct CaseScreen: View {
    let record: ArchiveRecord
    @EnvironmentObject private var store: ArchiveStore
    @EnvironmentObject private var dossier: PersonalArchive
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var selectedLocation: String?
    @State private var zoomStep = 0
    @State private var resetStep = 0
    @State private var animate = false
    @State private var mapActive = false
    @State private var activeStep = 0
    @State private var mapChoices: [ArchiveLocation] = []
    @State private var showMapChoices = false
    private var locations: [ArchiveLocation] { store.detailLocations(for: record) }
    private var milestones: [ArchiveMilestone] { store.milestones(for: record) }
    private var sections: [(String, String)] {
        var values: [(String, String)] = []
        if !record.summary.isEmpty { values.append(("Resumen", "summary")) }
        if !record.events.isEmpty { values.append(("Cronología", "timeline")) }
        if !locations.isEmpty { values.append(("Ubicaciones", "locations")) }
        return values
    }
    var body: some View {
        ScrollViewReader { proxy in
            DetailScrollView(identifier: "caseContent", recordID: record.id) {
                VStack(alignment: .leading, spacing: 24) {
                    RecordHero(record: record).id("hero")
                    if !sections.isEmpty {
                        ScrollView(.horizontal) {
                            HStack(spacing: 22) {
                                ForEach(sections.indices, id: \.self) { position in
                                    let item = sections[position]
                                    Button(item.0) { withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.25)) { proxy.scrollTo(item.1, anchor: .top) } }
                                        .font(ArchiveTheme.bold(14)).accessibilityIdentifier("jump-" + item.1)
                                }
                            }.padding(.horizontal, 20).padding(.vertical, 11)
                        }.scrollIndicators(.hidden).background(ArchiveTheme.surface.opacity(0.55))
                    }
                    ParticipantGallery(participants: record.participants).padding(.horizontal, 20).id("portraits")
                    if !record.summary.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("Resumen").font(ArchiveTheme.bold(21))
                            Text(record.summary).font(ArchiveTheme.text(17)).lineSpacing(5).textSelection(.enabled).accessibilityIdentifier("caseSummary")
                        }.padding(.horizontal, 20).id("summary")
                    }
                    if !record.events.isEmpty {
                        timeline { index in
                            choose(index)
                            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.25)) { proxy.scrollTo("locations", anchor: .top) }
                        }.padding(.horizontal, 20).id("timeline")
                    }
                    if !locations.isEmpty { locationContent.padding(.horizontal, 20).id("locations") }
                    if dossier.contains(record.id) { LocalNotes(record: record).padding(.horizontal, 20).id("notes") }
                }.padding(.bottom, 32).scrollTargetLayout()
            }
        }
        .background(ArchiveTheme.canvas).navigationBarTitleDisplayMode(.inline).navigationTitle("")
        .task { dossier.remember(record.id) }
        .onAppear { if selectedLocation == nil, !milestones.isEmpty { choose(0) } }
        .task(id: animate) {
            guard animate, !reduceMotion, milestones.count > 1 else { return }
            choose(activeStep, pause: false)
            do {
                while !Task.isCancelled {
                    try await Task.sleep(for: .seconds(3.2)); try Task.checkCancellation()
                    choose((activeStep + 1) % milestones.count, pause: false)
                }
            } catch {}
        }
        .onDisappear { animate = false }
        .onChange(of: selectedLocation) { _, value in if let index = milestones.firstIndex(where: { $0.location.id == value }) { activeStep = index } }
        .confirmationDialog("Ubicaciones en este punto", isPresented: $showMapChoices, titleVisibility: .visible) {
            ForEach(mapChoices) { point in Button([point.role, point.place, point.date].filter { !$0.isEmpty }.joined(separator: " · ")) { animate = false; selectedLocation = point.id } }
            Button("Cancelar", role: .cancel) {}
        }
        .toolbar { ToolbarItem(placement: .topBarTrailing) { Button { dossier.toggle(record.id) } label: { Image(systemName: dossier.contains(record.id) ? "bookmark.fill" : "bookmark") }.accessibilityLabel(dossier.contains(record.id) ? "Quitar del expediente" : "Añadir al expediente") } }
    }
    private func timeline(onSelect: @escaping (Int) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            Divider(); Text("Cronología").font(ArchiveTheme.bold(21))
            ForEach(Array(record.events.enumerated()), id: \.offset) { _, step in
                let index = milestones.firstIndex(where: { $0.event.id == step.id })
                let selected = index != nil && selectedLocation == step.locationId
                HStack(alignment: .top, spacing: 15) {
                    Group {
                        if let index { Text(String(index + 1)).font(ArchiveTheme.bold(11)).frame(width: 23, height: 23).background(ArchiveTheme.color(record.section).opacity(selected ? 0.5 : 0.14), in: Circle()) }
                        else { Circle().fill(ArchiveTheme.muted).frame(width: 7, height: 7).frame(width: 23, height: 23) }
                    }.foregroundStyle(ArchiveTheme.color(record.section))
                    VStack(alignment: .leading, spacing: 8) {
                        Text([step.date, step.title].filter { !$0.isEmpty }.joined(separator: " — ")).font(ArchiveTheme.bold(16))
                        if !step.place.isEmpty || !step.note.isEmpty { Text([step.place, step.note].filter { !$0.isEmpty }.joined(separator: "\n")).font(ArchiveTheme.text(15)).foregroundStyle(ArchiveTheme.muted).lineSpacing(3) }
                        if let index { Button("Mostrar hito " + String(index + 1)) { onSelect(index) }.font(ArchiveTheme.text(13)).tint(ArchiveTheme.color(record.section)) }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
    private var locationContent: some View {
        VStack(alignment: .leading, spacing: 13) {
            Divider(); Text("Ubicaciones").font(ArchiveTheme.bold(21))
            HStack {
                Button { zoomStep -= 1 } label: { Image(systemName: "minus.magnifyingglass") }.accessibilityLabel("Alejar mapa")
                Button { zoomStep += 1 } label: { Image(systemName: "plus.magnifyingglass") }.accessibilityLabel("Acercar mapa")
                Spacer(); Button("Centrar") { animate = false; resetStep += 1 }
            }.font(ArchiveTheme.text(15))
            HybridMap(points: locations, route: milestones.map(\.location), identity: record.id, selectedID: selectedLocation, zoomStep: zoomStep, resetStep: resetStep, animate: false, onActivityChange: { active in mapActive = active; if !active { animate = false } }) { points in
                animate = false
                if points.count > 1 { mapChoices = points; showMapChoices = true } else { selectedLocation = points.first?.id }
            }.frame(height: 365).accessibilityLabel("Mapa de las ubicaciones del expediente")
            if !milestones.isEmpty {
                let index = min(activeStep, milestones.count - 1), milestone = milestones[index]
                VStack(alignment: .leading, spacing: 9) {
                    Text("Hito \(index + 1) de \(milestones.count) · \(milestone.location.place)").font(ArchiveTheme.bold(15)).accessibilityIdentifier("activeMilestone")
                    Text([milestone.event.date, milestone.event.title].filter { !$0.isEmpty }.joined(separator: " · ")).font(ArchiveTheme.text(13)).foregroundStyle(ArchiveTheme.muted)
                    if milestones.count > 1 {
                        HStack {
                            Button("Anterior") { choose(max(0, activeStep - 1)) }.disabled(activeStep == 0)
                            Spacer(); Button(animate ? "Pausar" : "Reproducir") { animate.toggle() }.disabled(reduceMotion || !mapActive)
                            Spacer(); Button("Siguiente") { choose(min(milestones.count - 1, activeStep + 1)) }.disabled(activeStep == milestones.count - 1)
                        }.font(ArchiveTheme.text(14)).accessibilityIdentifier("milestoneControls")
                        Text("Conexión esquemática de hitos; no representa un trayecto exacto.").font(ArchiveTheme.text(11)).foregroundStyle(ArchiveTheme.muted)
                    }
                }.padding(13).background(ArchiveTheme.surface, in: RoundedRectangle(cornerRadius: 12))
            }
            ForEach(locations) { point in
                Button { animate = false; selectedLocation = point.id } label: {
                    HStack(alignment: .top) {
                        Circle().fill(ArchiveTheme.color(record.section)).frame(width: 9, height: 9).padding(.top, 5)
                        VStack(alignment: .leading, spacing: 5) { Text(point.place).font(ArchiveTheme.bold(15)); Text([point.role, point.quality, point.date].filter { !$0.isEmpty }.joined(separator: " · ")).font(ArchiveTheme.text(13)).foregroundStyle(ArchiveTheme.muted) }
                        Spacer(); if selectedLocation == point.id { Image(systemName: "checkmark") }
                    }.foregroundStyle(.white).padding(.vertical, 7)
                }.buttonStyle(.plain)
            }
        }
    }
    private func choose(_ index: Int, pause: Bool = true) {
        guard milestones.indices.contains(index) else { return }
        if pause { animate = false }; activeStep = index; selectedLocation = milestones[index].location.id
    }
}
struct RecordHero: View {
    let record: ArchiveRecord
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("EXPEDIENTE CRIMINOLÓGICO").font(ArchiveTheme.bold(11)).foregroundStyle(ArchiveTheme.accent)
            if !record.pressCaption.isEmpty { Text(record.pressCaption).font(ArchiveTheme.bold(13)).foregroundStyle(ArchiveTheme.muted) }
            Text(record.displayTitle).font(ArchiveTheme.bold(29)).fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("recordTitle")
            Text(record.personId == nil ? record.subtitle : "Personas").font(ArchiveTheme.text(15)).foregroundStyle(ArchiveTheme.muted)
            if record.personId == nil { Text([record.date, record.place].filter { !$0.isEmpty }.joined(separator: " · ")).font(ArchiveTheme.text(14)).foregroundStyle(ArchiveTheme.muted) }
        }
        .padding(20)
        .frame(maxWidth: .infinity, minHeight: record.header == nil ? 240 : 260, alignment: .bottomLeading)
        .background {
            // Backgrounds do not contribute intrinsic dimensions to the hero.
            // Bound fill in both axes before clipping panoramic locality photos.
            GeometryReader { geometry in
                ZStack(alignment: .bottomLeading) {
                    if let header = record.header {
                        LocalPicture(path: header.file, fit: false)
                            .frame(width: geometry.size.width, height: 260)
                            .clipped().overlay(Color.black.opacity(0.25))
                    }
                    LinearGradient(colors: [.black.opacity(0.45), .black.opacity(0.35), ArchiveTheme.canvas], startPoint: .top, endPoint: .bottom)
                }
                .frame(width: geometry.size.width, height: geometry.size.height, alignment: .bottomLeading)
                .clipped()
            }
        }
        .clipped().accessibilityElement(children: .contain)
    }
}
struct ParticipantPortrait: View {
    let person: ArchivePerson
    let victim: Bool
    var body: some View {
        VStack(alignment: .center, spacing: 8) {
            ArchivePortraitImage(path: person.portrait ?? (victim ? "ribbon.png" : "hood.png"), name: person.name, fallback: victim ? "ribbon.png" : "hood.png")
            Text(victim ? "VÍCTIMA" : "VICTIMARIO").font(ArchiveTheme.bold(11)).foregroundStyle(victim ? ArchiveTheme.teal : ArchiveTheme.muted)
            Text(person.name).font(ArchiveTheme.text(15)).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity, alignment: .top).accessibilityElement(children: .combine)
    }
}

struct PersonScreen: View {
    let record: ArchiveRecord
    @EnvironmentObject private var store: ArchiveStore
    @EnvironmentObject private var dossier: PersonalArchive
    var body: some View {
        DetailScrollView(identifier: "personContent", recordID: record.id) {
            VStack(alignment: .leading, spacing: 22) {
                RecordHero(record: record)
                VStack(alignment: .leading, spacing: 20) {
                    ArchivePortraitImage(path: record.personId.flatMap { store.person($0)?.portrait } ?? (record.isVictim ? "ribbon.png" : "hood.png"), name: record.title, fallback: record.isVictim ? "ribbon.png" : "hood.png").frame(maxWidth: 288).frame(maxWidth: .infinity, alignment: .center)
                    Text(record.profileLabels.isEmpty ? record.status.uppercased() : record.profileLabels.joined(separator: "\n")).font(ArchiveTheme.bold(13)).foregroundStyle(record.isVictim ? ArchiveTheme.teal : ArchiveTheme.muted)
                    Text(record.title).font(ArchiveTheme.bold(24))
                    ForEach(record.linked, id: \.self) { id in
                        if let linked = store.byID[id] {
                            NavigationLink(value: id) {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text("Abrir Expediente").font(ArchiveTheme.bold(17))
                                Text(linked.displayTitle).font(ArchiveTheme.text(14)).foregroundStyle(ArchiveTheme.muted)
                                }.frame(maxWidth: .infinity, alignment: .leading).padding(16)
                                    .background(ArchiveTheme.surface).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                                .accessibilityLabel("Abrir Expediente: " + linked.displayTitle)
                                .accessibilityIdentifier("openCase-" + id)
                                .id("linked-" + id)
                        }
                    }
                    if dossier.contains(record.id) { LocalNotes(record: record) }
                }.padding(.horizontal, 20).padding(.bottom, 32).scrollTargetLayout()
            }.scrollTargetLayout()
        }
            .background(ArchiveTheme.canvas).navigationTitle("").navigationBarTitleDisplayMode(.inline)
            .task { dossier.remember(record.id) }
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button { dossier.toggle(record.id) } label: { Image(systemName: dossier.contains(record.id) ? "bookmark.fill" : "bookmark") }.accessibilityLabel("Guardar o retirar del expediente") } }
    }
}
struct LocalNotes: View {
    let record: ArchiveRecord
    @EnvironmentObject private var dossier: PersonalArchive
    @State private var note = ""
    @State private var collection = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Divider(); Text("Mi anotación").font(ArchiveTheme.bold(20))
            TextField("Colección", text: $collection).textFieldStyle(.roundedBorder)
            TextEditor(text: $note).frame(minHeight: 120).scrollContentBackground(.hidden).padding(8).background(ArchiveTheme.surface).accessibilityLabel("Nota personal")
            Button("Guardar anotación") { dossier.annotate(record.id, note: note, collection: collection) }.buttonStyle(.bordered)
        }.onAppear { note = dossier.note(for: record.id)?.note ?? ""; collection = dossier.note(for: record.id)?.collection ?? "" }
    }
}

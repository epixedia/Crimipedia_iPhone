import Foundation
import SwiftUI

struct ArchiveCategoryContext: Codable, Equatable, Sendable {
    var query = ""
    var facet = "Todas"
    var judgment = "Todas"
    var order = 0
    var hasRange = false
    var begin = Date()
    var end = Date()
    var scrollID: String?
    var path: [String] = []
    var mapSections = ["Crímenes", "Terrorismo", "Violaciones"]
}
struct ArchiveNavigationDocument: Codable {
    var version = 1
    var section: ArchiveSection = .crimes
    var categories: [String: ArchiveCategoryContext] = [:]
    var detailPositions: [String: String] = [:]
}

@MainActor final class ArchiveNavigationMemory: ObservableObject {
    @Published private(set) var document = ArchiveNavigationDocument()
    private let file: URL
    private let fallbackContext = ArchiveCategoryContext()
    private var pendingSave: Task<Void, Never>?
    init(file destination: URL? = nil, reset: Bool = false) {
        file = destination ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("crimipedia-navigation.json")
        var initial = ArchiveNavigationDocument()
        if !reset, let bytes = try? Data(contentsOf: file), bytes.count <= 512 * 1024,
              let saved = try? JSONDecoder().decode(ArchiveNavigationDocument.self, from: bytes), saved.version == 1,
              saved.categories.count <= ArchiveSection.allCases.count, saved.detailPositions.count <= 10000,
              saved.categories.values.allSatisfy({ $0.path.count <= 64 && $0.query.count <= 4096 }) { initial = saved }
        for section in ArchiveSection.allCases where initial.categories[section.rawValue] == nil { initial.categories[section.rawValue] = ArchiveCategoryContext() }
        document = initial
    }
    var section: ArchiveSection { document.section }
    func context(for section: ArchiveSection) -> ArchiveCategoryContext { document.categories[section.rawValue] ?? fallbackContext }
    func select(_ section: ArchiveSection) { guard section != document.section else { return }; document.section = section; scheduleSave() }
    func update(_ section: ArchiveSection, _ update: (inout ArchiveCategoryContext) -> Void) {
        var next = context(for: section); update(&next)
        guard next != document.categories[section.rawValue] else { return }
        document.categories[section.rawValue] = next; scheduleSave()
    }
    func binding<Value: Equatable>(for section: ArchiveSection, _ key: WritableKeyPath<ArchiveCategoryContext, Value>) -> Binding<Value> {
        Binding(get: { self.context(for: section)[keyPath: key] }, set: { value in self.update(section) { $0[keyPath: key] = value } })
    }
    func detailPosition(for id: String) -> Binding<String?> {
        Binding(get: { self.document.detailPositions[id] }, set: { value in
            guard self.document.detailPositions[id] != value else { return }
            self.document.detailPositions[id] = value; self.scheduleSave()
        })
    }
    func validatePaths(knownIDs: Set<String>) {
        var next = document
        for key in next.categories.keys {
            let path = next.categories[key]?.path ?? []
            next.categories[key]?.path = Array(path.prefix(while: { knownIDs.contains($0) }))
        }
        document = next; scheduleSave()
    }
    func flush() { pendingSave?.cancel(); pendingSave = nil; try? JSONEncoder().encode(document).write(to: file, options: .atomic) }
    private func scheduleSave() {
        pendingSave?.cancel()
        pendingSave = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(350)); try Task.checkCancellation(); self?.flush() } catch {}
        }
    }
}

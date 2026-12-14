import Foundation
import CoreFoundation
import SwiftUI
import UniformTypeIdentifiers

struct DossierNote: Codable, Equatable { var note: String = ""; var collection: String = "" }
struct DossierDocument: Codable {
    var format = "crimipedia-dossier"
    var version = 2
    var saved: Set<String> = []
    var notes: [String: DossierNote] = [:]
    var resumeKey: String?
    enum CodingKeys: String, CodingKey { case format, version, saved, notes, resumeKey }
    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(format, forKey: .format); try values.encode(version, forKey: .version)
        try values.encode(saved.sorted(), forKey: .saved); try values.encode(notes, forKey: .notes)
        if let resumeKey { try values.encode(resumeKey, forKey: .resumeKey) } else { try values.encodeNil(forKey: .resumeKey) }
    }
}
enum PortableDossier {
    static func decode(_ data: Data) throws -> DossierDocument {
        guard data.count <= 16 * 1024 * 1024 else { throw CocoaError(.fileReadTooLarge) }
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let number = object["version"] as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
              let version = object["version"] as? Int, [1, 2].contains(version) else { throw CocoaError(.fileReadCorruptFile) }
        if version == 2 && object["format"] as? String != "crimipedia-dossier" { throw CocoaError(.fileReadCorruptFile) }
        if version == 1, let format = object["format"] as? String, format != "crimipedia-dossier" { throw CocoaError(.fileReadCorruptFile) }
        let windows = version == 1 && object["fichas"] != nil
        guard let values = object[windows ? "fichas" : "saved"] as? [String], values.count <= 10000,
              values.allSatisfy({ !$0.isEmpty && $0.utf8.count <= 2048 }) else { throw CocoaError(.fileReadCorruptFile) }
        var result = DossierDocument(); result.saved = Set(values)
        let noteValue = object[windows ? "anotaciones" : "notes"]
        if !windows && !(noteValue is [String: Any]) { throw CocoaError(.fileReadCorruptFile) }
        var pairs: [(String, Any)] = []
        if let dictionary = noteValue as? [String: Any] { pairs = dictionary.map { ($0.key, $0.value) } }
        else if windows, let array = noteValue as? [[String: Any]] {
            for entry in array {
                guard let key = entry["Key"] as? String, let value = entry["Value"] else { throw CocoaError(.fileReadCorruptFile) }
                pairs.append((key, value))
            }
        } else if noteValue != nil && !(noteValue is NSNull) { throw CocoaError(.fileReadCorruptFile) }
        guard pairs.count <= 10000 else { throw CocoaError(.fileReadCorruptFile) }
        for (key, value) in pairs {
            guard !key.isEmpty, key.utf8.count <= 2048, let note = value as? [String: Any] else { throw CocoaError(.fileReadCorruptFile) }
            let textKey = windows ? "nota" : "note", collectionKey = windows ? "coleccion" : "collection"
            let text = note[textKey] as? String ?? (windows && (note[textKey] == nil || note[textKey] is NSNull) ? "" : nil)
            let collection = note[collectionKey] as? String ?? (windows && (note[collectionKey] == nil || note[collectionKey] is NSNull) ? "" : nil)
            guard let text, let collection,
                  text.utf8.count <= 1024 * 1024, collection.utf8.count <= 4096 else { throw CocoaError(.fileReadCorruptFile) }
            let incoming = DossierNote(note: text, collection: collection)
            result.notes[key] = result.notes[key].map { merge($0, incoming) } ?? incoming
        }
        if let resume = object[windows ? "retomar" : "resumeKey"], !(resume is NSNull) {
            guard let key = resume as? String, !key.isEmpty, key.utf8.count <= 2048 else { throw CocoaError(.fileReadCorruptFile) }
            result.resumeKey = key
        }
        return result
    }
    static func merge(_ local: DossierNote, _ incoming: DossierNote) -> DossierNote {
        guard local != incoming else { return local }
        var result = local
        if !incoming.note.isEmpty && incoming.note != local.note {
            let addition = "— Nota importada —\n" + incoming.note
            if local.note.isEmpty { result.note = incoming.note }
            else if !containsCompleteBlock(incoming.note, in: local.note, prefix: "\n\n— Nota importada —\n") { result.note += "\n\n" + addition }
        }
        if result.collection.isEmpty { result.collection = incoming.collection }
        else if !incoming.collection.isEmpty && incoming.collection != result.collection {
            let label = "Colección importada: " + incoming.collection
            if !containsCompleteBlock(label, in: result.note, prefix: "\n\n") { result.note += (result.note.isEmpty ? "" : "\n\n") + label }
        }
        return result
    }
    private static func containsCompleteBlock(_ block: String, in text: String, prefix: String) -> Bool {
        let boundaries = ["\n\n— Nota importada —\n", "\n\nColección importada: "]
        if text == block || boundaries.contains(where: { text.hasPrefix(block + $0) }) { return true }
        let entry = prefix + block
        return text.hasSuffix(entry) || boundaries.contains(where: { text.contains(entry + $0) })
    }
    static func canonicalized(_ document: DossierDocument, aliases: [String: String]) -> DossierDocument {
        func key(_ value: String) -> String {
            var current = value, visited = Set<String>()
            while let next = aliases[current], next != current, visited.insert(current).inserted { current = next }
            return current
        }
        var result = DossierDocument(); result.saved = Set(document.saved.map(key)); result.resumeKey = document.resumeKey.map(key)
        for id in document.notes.keys.sorted() {
            let canonical = key(id), incoming = document.notes[id]!
            result.notes[canonical] = result.notes[canonical].map { merge($0, incoming) } ?? incoming
        }
        return result
    }
}

struct DossierFile: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    var data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws { guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }; self.data = data }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

@MainActor final class PersonalArchive: ObservableObject {
    @Published private(set) var document = DossierDocument()
    @Published var storageError: String?
    @Published private(set) var recoveryNotice: String?
    private let file: URL
    private var unreadableOriginal = false
    private var aliases: [String: String] = [:]
    init(file destination: URL? = nil) {
        file = destination ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("expediente-crimipedia.json")
        if FileManager.default.fileExists(atPath: file.path) {
            do { document = try PortableDossier.decode(Data(contentsOf: file)) }
            catch { unreadableOriginal = true; storageError = "No se ha podido leer el expediente guardado. Se conserva el archivo original: \(error.localizedDescription)" }
        }
    }
    func configure(aliases: [String: String]) {
        self.aliases = aliases
        guard !unreadableOriginal else { return }
        let next = PortableDossier.canonicalized(document, aliases: aliases)
        if next.saved != document.saved || next.notes != document.notes || next.resumeKey != document.resumeKey { save(next) }
    }
    func key(for id: String) -> String { PortableDossier.canonicalized(DossierDocument(saved: [id]), aliases: aliases).saved.first ?? id }
    func contains(_ id: String) -> Bool { document.saved.contains(key(for: id)) }
    func note(for id: String) -> DossierNote? { document.notes[key(for: id)] }
    func toggle(_ id: String) {
        var next = document; let canonical = key(for: id)
        if next.saved.contains(canonical) { next.saved.remove(canonical) } else { next.saved.insert(canonical) }
        save(next)
    }
    func annotate(_ id: String, note: String, collection: String) { var next = document; next.notes[key(for: id)] = DossierNote(note: note, collection: collection); save(next) }
    func remember(_ id: String) { let canonical = key(for: id); guard document.resumeKey != canonical else { return }; var next = document; next.resumeKey = canonical; save(next) }
    func export() throws -> Data {
        guard !unreadableOriginal else { throw CocoaError(.fileReadCorruptFile) }
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(document)
    }
    func restore(_ data: Data) throws {
        let incoming = PortableDossier.canonicalized(try PortableDossier.decode(data), aliases: aliases)
        var next = document; next.saved.formUnion(incoming.saved)
        for (key, value) in incoming.notes { next.notes[key] = next.notes[key].map { PortableDossier.merge($0, value) } ?? value }
        if next.resumeKey == nil { next.resumeKey = incoming.resumeKey }
        try commit(next, recovering: true)
    }
    private func save(_ next: DossierDocument) {
        do { try commit(next) }
        catch { storageError = "No se pudo guardar el expediente. Los cambios no se han aplicado: \(error.localizedDescription)" }
    }
    private func commit(_ next: DossierDocument, recovering: Bool = false) throws {
        guard !unreadableOriginal || recovering else { throw CocoaError(.fileReadCorruptFile) }
        let data = try JSONEncoder().encode(next); _ = try PortableDossier.decode(data)
        var backup: URL?
        if unreadableOriginal {
            let destination = file.deletingLastPathComponent().appendingPathComponent("expediente-recuperacion-" + UUID().uuidString + ".json")
            try FileManager.default.copyItem(at: file, to: destination); backup = destination
        }
        try data.write(to: file, options: .atomic)
        document = next; storageError = nil; unreadableOriginal = false
        if let backup { recoveryNotice = "Expediente restaurado. Se conserva una copia del archivo anterior: " + backup.lastPathComponent }
    }
}

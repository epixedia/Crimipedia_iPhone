import Foundation
import SwiftUI
import UniformTypeIdentifiers

enum ArchiveSection: String, Codable, CaseIterable, Identifiable {
    case map = "Mapa", crimes = "Crímenes", terrorism = "Terrorismo", sexual = "Violaciones", people = "Personas", dossier = "Expediente personal", about = "Sobre el archivo"
    var id: String { rawValue }
    var symbol: String {
        switch self { case .map: return "map"; case .crimes: return "doc.text"; case .terrorism: return "burst"; case .sexual: return "shield"; case .people: return "person.2"; case .dossier: return "bookmark"; case .about: return "info.circle" }
    }
}
struct ArchivePeriod: Codable, Sendable { let start: String; let end: String }
struct ArchiveHeader: Codable, Sendable { let place: String; let file: String; let focus: Double }
struct ArchiveEvent: Codable, Sendable, Identifiable {
    let date: String; let title: String; let place: String; let note: String; let kind: String; let locationId: String?
    private enum CodingKeys: String, CodingKey { case date, title, place, note, kind, locationId }
    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        date = try fields.decode(String.self, forKey: .date)
        title = try fields.decode(String.self, forKey: .title)
        place = try fields.decode(String.self, forKey: .place)
        // Historical events may omit observations. Their dates and titles remain required.
        note = try fields.decodeIfPresent(String.self, forKey: .note) ?? ""
        kind = try fields.decode(String.self, forKey: .kind)
        locationId = try fields.decodeIfPresent(String.self, forKey: .locationId)
    }
    var id: String { date + "|" + title + "|" + (locationId ?? "") }
    var hasGeographicPurpose: Bool {
        if ["Inicio", "Hallazgo", "Detención", "Desaparición"].contains(kind) { return true }
        return kind == "Hechos" && !["fallecimiento", "sentencia", "juicio", "tribunal"].contains(where: title.lowercased().contains)
    }
}
struct ArchiveParticipant: Codable, Sendable, Identifiable {
    let personId: String; let role: String
    var id: String { personId }
}
struct ArchivePerson: Codable, Sendable, Identifiable { let id: String; let name: String; let portrait: String? }
struct ArchiveJudgment: Codable, Sendable {
    let personId: String; let penalty: String; let role: String; let date: String; let court: String
}
struct ArchiveRecord: Codable, Sendable, Identifiable {
    let id: String; let caseId: String?; let personId: String?; let section: String; let hidden: Bool
    let title: String; let name: String; let date: String; let dateEnd: String; let place: String; let status: String
    let provinces: [String]; let organizations: [String]; let crimeTypes: [String]; let knownAs: String; let summary: String
    let hasJudgment: Bool; let events: [ArchiveEvent]; let participants: [ArchiveParticipant]; let header: ArchiveHeader?
    let focusPersonId: String?; let linked: [String]; let profileLabels: [String]; let search: String; let dates: [ArchivePeriod]
    let judgments: [ArchiveJudgment]?
    let victimNames: [String]?
    let pressName: String?
    let sortName: String?
    let dossierKey: String?
    let judgmentDocumented: Bool?
    var displayTitle: String {
        guard section == "Crímenes", personId == nil, let names = victimNames, !names.isEmpty else { return title }
        return ArchivePresentation.joinNames(names)
    }
    var orderingName: String { sortName?.isEmpty == false ? sortName! : displayTitle }
    var pressCaption: String {
        guard section == "Crímenes", personId == nil, let pressName, !pressName.isEmpty else { return "" }
        return ArchivePresentation.isDistinctAlias(pressName, from: displayTitle) ? pressName : ""
    }
    var canonicalKey: String { dossierKey?.isEmpty == false ? dossierKey! : personId.map { "person:" + $0 } ?? caseId.map { "case:" + $0 } ?? id }
    var hasDocumentedJudgment: Bool { judgmentDocumented ?? hasJudgment }
    var subtitle: String {
        if section == "Violaciones" { return ["Agresor Sexual", knownAs].filter { !$0.isEmpty }.joined(separator: " · ") }
        return ([section] + (section == "Terrorismo" ? organizations : crimeTypes)).filter { !$0.isEmpty }.joined(separator: " · ")
    }
    var isVictim: Bool { status == "Víctima" }
    var sortDate: Date { dates.compactMap { ArchiveDates.bounds($0.start)?.0 }.min() ?? .distantFuture }
}
struct ArchiveLocation: Codable, Sendable, Identifiable {
    let id: String; let caseId: String; let recordId: String; let name: String; let place: String; let label: String
    let role: String; let quality: String; let date: String; let lat: Double; let lon: Double
    let section: String; let hidden: Bool; let primary: Bool
    var isJudicialLocation: Bool {
        let purpose = role.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "es_ES"))
        return ["juzgad", "tribunal", "sentencia", "audiencia"].contains(where: purpose.contains)
    }
}
struct ArchivePayload: Codable, Sendable {
    let version: String; let records: [ArchiveRecord]; let people: [String: ArchivePerson]; let locations: [ArchiveLocation]
}
enum ArchiveDates {
    static let calendar = Calendar(identifier: .gregorian)
    private static let regex = try! NSRegularExpression(pattern: #"(?<![0-9])([12][0-9]{3})(?:/([0-9]{2})(?:/([0-9]{2}))?)?(?![0-9/])"#)
    static func bounds(_ value: String) -> (Date, Date)? {
        let matches = regex.matches(in: value, range: NSRange(value.startIndex..<value.endIndex, in: value))
        let parts = matches.compactMap { match -> (Date, Date)? in
            func group(_ index: Int) -> String? { guard let range = Range(match.range(at: index), in: value) else { return nil }; return String(value[range]) }
            guard let year = group(1).flatMap(Int.init) else { return nil }
            let month = group(2).flatMap(Int.init) ?? 1; let day = group(3).flatMap(Int.init) ?? 1
            guard (1...12).contains(month), (1...31).contains(day), let low = calendar.date(from: DateComponents(year: year, month: month, day: day)) else { return nil }
            let components = calendar.dateComponents([.year, .month, .day], from: low)
            guard components.year == year, components.month == month, components.day == day else { return nil }
            if group(3) != nil, let interval = calendar.dateInterval(of: .day, for: low) { return (low, interval.end.addingTimeInterval(-1)) }
            if group(2) != nil, let interval = calendar.dateInterval(of: .month, for: low) { return (low, interval.end.addingTimeInterval(-1)) }
            guard let interval = calendar.dateInterval(of: .year, for: low) else { return nil }
            return (low, interval.end.addingTimeInterval(-1))
        }
        guard let low = parts.map(\.0).min(), let high = parts.map(\.1).max() else { return nil }; return (low, high)
    }
    static func endOfDay(_ day: Date, using calendar: Calendar = ArchiveDates.calendar) -> Date {
        calendar.dateInterval(of: .day, for: day)?.end.addingTimeInterval(-1) ?? day
    }
    static func overlaps(_ record: ArchiveRecord, start: Date, end: Date) -> Bool {
        record.dates.contains { period in
            guard let low = bounds(period.start)?.0, let high = bounds(period.end)?.1 else { return false }
            return low <= end && high >= start
        }
    }
}

@MainActor final class ArchiveStore: ObservableObject {
    @Published private(set) var payload: ArchivePayload?
    @Published private(set) var failure: String?
    private(set) var byID: [String: ArchiveRecord] = [:]
    private(set) var byCase: [String: [ArchiveLocation]] = [:]
    private(set) var mainLocations: [ArchiveLocation] = []
    private(set) var prepared = ArchivePreparedIndex()
    private(set) var dossierAliases: [String: String] = [:]
    private(set) var byDossierKey: [String: ArchiveRecord] = [:]
    func load() async {
        guard payload == nil && failure == nil else { return }
        do {
            let loaded = try await Task.detached(priority: .userInitiated) {
                let result = try JSONDecoder().decode(ArchivePayload.self, from: Data(contentsOf: OfflineAssets.url("catalog.json")))
                return (result, ArchivePreparedIndex(records: result.records))
            }.value
            let result = loaded.0
            var index: [String: ArchiveRecord] = [:]
            for record in result.records {
                guard index[record.id] == nil else { throw CocoaError(.fileReadCorruptFile) }
                index[record.id] = record
            }
            byID = index
            byCase = Dictionary(grouping: result.locations, by: \.caseId)
            mainLocations = result.locations.filter { $0.primary && !$0.hidden && !$0.isJudicialLocation }
            prepared = loaded.1
            byDossierKey = Dictionary(result.records.map { ($0.canonicalKey, $0) }, uniquingKeysWith: { first, next in
                let firstIsCanonical = first.id == first.canonicalKey, nextIsCanonical = next.id == next.canonicalKey
                if firstIsCanonical != nextIsCanonical { return firstIsCanonical ? first : next }
                return first.hidden && !next.hidden ? next : first
            })
            if let url = Bundle.main.url(forResource: "dossier-aliases-9.29", withExtension: "json"),
               let data = try? Data(contentsOf: url), let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                dossierAliases = (object["aliases"] as? [String: String]) ?? (object as? [String: String]) ?? [:]
            }
            for record in result.records { dossierAliases[record.id] = record.canonicalKey }
            payload = result
        } catch let error as DecodingError {
            failure = Self.catalogDiagnostic(error)
        } catch {
            failure = "No se pudo leer el catálogo integrado: \(error.localizedDescription)"
        }
    }
    private static func catalogDiagnostic(_ error: DecodingError) -> String {
        func path(_ keys: [CodingKey]) -> String {
            keys.reduce("$") { value, key in
                if let index = key.intValue { return value + "[\(index)]" }
                return value + "." + key.stringValue
            }
        }
        switch error {
        case .keyNotFound(let key, let context):
            return "El catálogo integrado tiene un campo obligatorio ausente: \(path(context.codingPath + [key]))."
        case .valueNotFound(_, let context):
            return "El catálogo integrado tiene un valor obligatorio vacío: \(path(context.codingPath))."
        case .typeMismatch(_, let context):
            return "El catálogo integrado contiene un tipo de dato incorrecto en \(path(context.codingPath))."
        case .dataCorrupted(let context):
            return "El catálogo integrado no tiene un formato válido en \(path(context.codingPath))."
        @unknown default:
            return "No se pudo interpretar el catálogo integrado."
        }
    }
    func records(in section: ArchiveSection) -> [ArchiveRecord] { prepared.sections[section.rawValue] ?? [] }
    func person(_ id: String) -> ArchivePerson? { payload?.people[id] }
    func locations(for record: ArchiveRecord) -> [ArchiveLocation] { byCase[record.caseId ?? ""] ?? [] }
    func detailLocations(for record: ArchiveRecord) -> [ArchiveLocation] { locations(for: record).filter { !$0.isJudicialLocation } }
    func route(for record: ArchiveRecord) -> [ArchiveLocation] {
        // A malformed duplicate must not cause Dictionary's runtime trap.
        let locations = Dictionary(detailLocations(for: record).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var result: [ArchiveLocation] = []
        for event in record.events where event.hasGeographicPurpose && ArchiveDates.bounds(event.date) != nil {
            if event.date.range(of: #"[12][0-9]{3}.*(?: - | / ).*[12][0-9]{3}"#, options: .regularExpression) != nil { continue }
            guard let id = event.locationId, let point = locations[id] else { continue }
            if result.last?.lat != point.lat || result.last?.lon != point.lon { result.append(point) }
        }
        return result
    }
}


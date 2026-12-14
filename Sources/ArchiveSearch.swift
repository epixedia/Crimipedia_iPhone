import Foundation

enum ArchivePresentation {
    static func joinNames(_ names: [String]) -> String {
        let values = names.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard values.count > 1 else { return values.first ?? "" }
        return values.dropLast().joined(separator: ", ") + " y " + values.last!
    }
    static func isDistinctAlias(_ alias: String, from name: String) -> Bool {
        var value = ArchiveSearch.normalize(alias)
        for prefix in ["caso ", "crimen de ", "asesinato de "] where value.hasPrefix(prefix) { value.removeFirst(prefix.count); break }
        return !value.isEmpty && value != ArchiveSearch.normalize(name)
    }
}

enum ArchiveSearch {
    struct Query: Sendable, Equatable {
        let normalized: String
        let words: [String]
        init(_ text: String) { normalized = ArchiveSearch.normalize(text); words = normalized.split(separator: " ").map(String.init) }
        var isEmpty: Bool { words.isEmpty }
    }
    struct Entry: Sendable {
        let name: String
        let alias: String
        let place: String
        let all: String
        init(_ record: ArchiveRecord) {
            name = ArchiveSearch.normalize(record.displayTitle)
            alias = ArchiveSearch.normalize([record.pressName ?? "", record.knownAs].joined(separator: " "))
            place = ArchiveSearch.normalize(record.place)
            all = ArchiveSearch.normalize([record.search, record.displayTitle, record.pressName ?? "", record.knownAs, record.place].joined(separator: " "))
        }
        func rank(_ query: Query) -> Int? {
            guard query.words.allSatisfy(all.contains) else { return nil }
            if query.isEmpty || name == query.normalized { return 0 }
            if query.words.allSatisfy(name.contains) { return 1 }
            if query.words.allSatisfy(alias.contains) { return 2 }
            if query.words.allSatisfy(place.contains) { return 3 }
            return 4
        }
        func reason(_ query: Query) -> String? {
            guard !query.isEmpty, rank(query) == 4,
                  !query.words.allSatisfy((name + " " + alias + " " + place).contains) else { return nil }
            return "Coincidencia en los datos vinculados"
        }
    }
    static func normalize(_ value: String) -> String {
        value.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "es_ES"))
            .components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.joined(separator: " ")
    }
    static func matches(_ record: ArchiveRecord, query: Query) -> Bool { Entry(record).rank(query) != nil }
}

struct ArchivePreparedIndex: Sendable {
    var sections: [String: [ArchiveRecord]] = [:]
    var facets: [String: [String]] = [:]
    var entries: [String: ArchiveSearch.Entry] = [:]
    var periods: [String: [ClosedRange<Date>]] = [:]
    var dates: [String: Date] = [:]
    init(records: [ArchiveRecord] = []) {
        for record in records {
            entries[record.id] = ArchiveSearch.Entry(record)
            let ranges = record.dates.compactMap { period -> ClosedRange<Date>? in
                guard let low = ArchiveDates.bounds(period.start)?.0, let high = ArchiveDates.bounds(period.end)?.1, low <= high else { return nil }
                return low...high
            }
            periods[record.id] = ranges; dates[record.id] = ranges.map(\.lowerBound).min() ?? .distantFuture
            if !record.hidden { sections[record.section, default: []].append(record) }
        }
        for (section, values) in sections {
            facets[section] = section == "Personas" ? ["Todas", "Víctima", "Victimario", "Sospechoso"] : ["Todas"] + Array(Set(values.flatMap { section == "Terrorismo" ? $0.organizations : $0.provinces })).sorted()
        }
    }
    func rank(_ record: ArchiveRecord, query: ArchiveSearch.Query) -> Int? { entries[record.id]?.rank(query) }
    func reason(_ record: ArchiveRecord, query: ArchiveSearch.Query) -> String? { entries[record.id]?.reason(query) }
    func overlaps(_ record: ArchiveRecord, start: Date, end: Date) -> Bool { (periods[record.id] ?? []).contains { $0.lowerBound <= end && $0.upperBound >= start } }
    func ordered(_ records: [ArchiveRecord], query: ArchiveSearch.Query, order: Int = 0) -> [ArchiveRecord] {
        let matches = records.compactMap { record -> (ArchiveRecord, Int)? in rank(record, query: query).map { (record, $0) } }
        return matches.sorted { a, b in
            if order == 0 || order == 1 {
                let firstUnknown = a.0.section == "Crímenes" && a.0.victimNames?.isEmpty == true
                let secondUnknown = b.0.section == "Crímenes" && b.0.victimNames?.isEmpty == true
                if firstUnknown != secondUnknown { return !firstUnknown }
            }
            if !query.isEmpty && a.1 != b.1 { return a.1 < b.1 }
            if order == 2 || order == 3 {
                let first = dates[a.0.id] ?? .distantFuture, second = dates[b.0.id] ?? .distantFuture
                if first == .distantFuture && second != .distantFuture { return false }
                if second == .distantFuture && first != .distantFuture { return true }
                if first != second { return order == 2 ? first < second : first > second }
            }
            let compare = a.0.orderingName.localizedStandardCompare(b.0.orderingName)
            return compare == .orderedSame ? a.0.id < b.0.id : order == 1 ? compare == .orderedDescending : compare == .orderedAscending
        }.map(\.0)
    }
}

struct ArchiveMilestone: Identifiable, Sendable {
    let event: ArchiveEvent
    let location: ArchiveLocation
    var id: String { event.id + "|" + location.id }
}

extension ArchiveStore {
    func milestones(for record: ArchiveRecord) -> [ArchiveMilestone] {
        let known = Dictionary(detailLocations(for: record).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var result: [ArchiveMilestone] = []
        for event in record.events where event.hasGeographicPurpose && ArchiveDates.bounds(event.date) != nil {
            if event.date.range(of: #"[12][0-9]{3}.*(?: - | / ).*[12][0-9]{3}"#, options: .regularExpression) != nil { continue }
            guard let id = event.locationId, let point = known[id] else { continue }
            if result.last?.location.lat != point.lat || result.last?.location.lon != point.lon { result.append(ArchiveMilestone(event: event, location: point)) }
        }
        return result
    }
}

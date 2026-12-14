import SwiftUI

// Every portrait uses one bounded 4:5 viewport. Fit preserves heads and chins;
// centering is explicit and placeholders retain their transparent background.
struct ArchivePortraitImage: View {
    let path: String
    let name: String
    var fallback: String? = nil
    var body: some View {
        Color.clear.aspectRatio(4.0 / 5.0, contentMode: .fit)
            .overlay {
                LocalPicture(path: path, maxPixel: 960, fit: true, fallback: fallback)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            }.clipped().accessibilityLabel(name)
    }
}

struct ParticipantGallery: View {
    let participants: [ArchiveParticipant]
    @EnvironmentObject private var store: ArchiveStore
    @Environment(\.horizontalSizeClass) private var sizeClass
    var body: some View {
        let columns = sizeClass == .regular ? 3 : 2
        LazyVStack(spacing: 22) {
            ForEach(Array(stride(from: 0, to: participants.count, by: columns)), id: \.self) { first in
                HStack(alignment: .top, spacing: 16) {
                    ForEach(Array(participants[first..<min(first + columns, participants.count)])) { part in
                        if let person = store.person(part.personId) {
                            let profileID = "person:" + part.personId
                            if store.byID[profileID] != nil {
                                NavigationLink(value: profileID) { ParticipantPortrait(person: person, victim: part.role == "victim") }.buttonStyle(.plain).frame(maxWidth: 176).accessibilityLabel("Abrir perfil de " + person.name).accessibilityIdentifier("participant-" + part.personId)
                            } else { ParticipantPortrait(person: person, victim: part.role == "victim").frame(maxWidth: 176) }
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .center)
            }
        }.frame(maxWidth: 720).frame(maxWidth: .infinity, alignment: .center)
    }
}

import SwiftUI

extension ArchiveSection {
    var navigationLabel: String {
        switch self { case .dossier: return "Expediente"; case .about: return "Archivo"; default: return rawValue }
    }
}

struct ArchiveBottomNavigation: View {
    let selection: ArchiveSection
    let select: (ArchiveSection) -> Void
    @ScaledMetric(relativeTo: .caption) private var itemWidth: CGFloat = 88
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: 0) {
                    ForEach(ArchiveSection.allCases) { item in
                        Button { select(item) } label: {
                            VStack(spacing: 6) {
                                Capsule().fill(selection == item ? ArchiveTheme.accent : .clear).frame(width: 24, height: 2)
                                Group {
                                    if item == .crimes { KnifeMark().stroke(lineWidth: 1.6) }
                                    else { Image(systemName: item.symbol).resizable().scaledToFit() }
                                }.frame(width: 22, height: 24)
                                Text(item.navigationLabel).font(ArchiveTheme.text(11)).lineLimit(2).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                            }.foregroundStyle(selection == item ? ArchiveTheme.accent : ArchiveTheme.muted)
                                .frame(width: max(88, itemWidth), alignment: .top).frame(minHeight: 68).contentShape(Rectangle())
                        }.buttonStyle(.plain).id(item.id)
                            .accessibilityLabel(item.rawValue).accessibilityValue(selection == item ? "Seleccionado" : "")
                            .accessibilityAddTraits(selection == item ? .isSelected : [])
                            .accessibilityIdentifier("section-" + item.id)
                    }
                }.padding(.horizontal, 8).padding(.bottom, 3)
            }.scrollIndicators(.hidden)
                .frame(maxWidth: .infinity).clipped()
                .accessibilityIdentifier("bottomNavigationScroll")
                .overlay(alignment: .trailing) {
                    LinearGradient(colors: [.clear, ArchiveTheme.canvas.opacity(0.9)], startPoint: .leading, endPoint: .trailing).frame(width: 12).allowsHitTesting(false).accessibilityHidden(true)
                }
                .onAppear { proxy.scrollTo(selection.id, anchor: .center) }
                .onChange(of: selection) { _, value in
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.22)) { proxy.scrollTo(value.id, anchor: .center) }
                }
        }.frame(height: max(76, itemWidth * 0.9))
            .background(ArchiveTheme.canvas.ignoresSafeArea(edges: .bottom))
            .overlay(alignment: .top) { Rectangle().fill(ArchiveTheme.muted.opacity(0.18)).frame(height: 0.5).accessibilityHidden(true) }
    }
}

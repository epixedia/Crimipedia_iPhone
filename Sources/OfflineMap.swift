import SwiftUI
import UIKit
import QuartzCore

struct OfflineMap: UIViewRepresentable {
    let points: [ArchiveLocation]
    let route: [ArchiveLocation]
    let identity: String
    var selectedID: String? = nil
    var zoomStep = 0
    var resetStep = 0
    var animate = false
    var onVisibleChange: (([String]) -> Void)? = nil
    var onSelect: ([ArchiveLocation]) -> Void
    func makeUIView(context: Context) -> OfflineMapCanvas { OfflineMapCanvas(frame: .zero) }
    func updateUIView(_ uiView: OfflineMapCanvas, context: Context) {
        uiView.onSelect = onSelect; uiView.onVisibleChange = onVisibleChange
        uiView.configure(points: points, route: route, identity: identity, selectedID: selectedID, zoomStep: zoomStep, resetStep: resetStep, animate: animate)
    }
}
final class OfflineMapCanvas: UIView {
    var onSelect: (([ArchiveLocation]) -> Void)?
    var onVisibleChange: (([String]) -> Void)?
    private var points: [ArchiveLocation] = []
    private var route: [ArchiveLocation] = []
    private var identity = ""
    private var selectedID: String?
    private var zoomStep = 0
    private var resetStep = 0
    private var lastVisible: Set<String>?
    private var zoom = 5.0
    private var mapCenter = CGPoint(x: 0.48, y: 0.39)
    private var pendingFit = true
    private var clusters: [(CGPoint, [ArchiveLocation])] = []
    private var link: CADisplayLink?
    private var animate = false
    private var start = CACurrentMediaTime()
    private static let land: [[[[Double]]]] = {
        guard let data = try? Data(contentsOf: OfflineAssets.url("land.json")), let value = try? JSONDecoder().decode([[[[Double]]]].self, from: data) else { return [] }; return value
    }()
    override init(frame: CGRect) {
        super.init(frame: frame); isOpaque = true; backgroundColor = UIColor(ArchiveTheme.canvas); clipsToBounds = true
        addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(pan(_:))))
        addGestureRecognizer(UIPinchGestureRecognizer(target: self, action: #selector(pinch(_:))))
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tap(_:))))
        isAccessibilityElement = true; accessibilityLabel = "Mapa local. Arrastra para desplazarte y pellizca para ampliar."
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func configure(points: [ArchiveLocation], route: [ArchiveLocation], identity: String, selectedID: String?, zoomStep: Int, resetStep: Int, animate: Bool) {
        let changedPoints = self.points.map(\.id) != points.map(\.id)
        self.points = points; self.route = route
        if self.identity != identity { self.identity = identity; pendingFit = true }
        if self.resetStep != resetStep { self.resetStep = resetStep; pendingFit = true }
        if self.zoomStep != zoomStep { zoom = max(2, min(18, zoom + Double(zoomStep-self.zoomStep))); self.zoomStep = zoomStep; reportVisible() }
        if self.selectedID != selectedID {
            self.selectedID = selectedID
            if let point = points.first(where: { $0.id == selectedID }) { mapCenter = Self.world(lat: point.lat, lon: point.lon); zoom = point.quality == "Municipio" || point.quality == "Localidad o zona" ? 12 : 15 }
        }
        self.animate = animate; updateAnimation(); setNeedsLayout(); setNeedsDisplay()
        if changedPoints && !pendingFit && bounds.width > 40 { reportVisible() }
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        if pendingFit && bounds.width > 40 && bounds.height > 40 {
            pendingFit = false; fit()
            if let point = points.first(where: { $0.id == selectedID }) { mapCenter = Self.world(lat: point.lat, lon: point.lon); zoom = ["Municipio", "Localidad o zona"].contains(point.quality) ? 12 : 15 }
            reportVisible()
        }
    }
    override func didMoveToWindow() { super.didMoveToWindow(); updateAnimation() }
    private func updateAnimation() {
        let enabled = animate && route.count > 1 && window != nil && !UIAccessibility.isReduceMotionEnabled
        if enabled && link == nil { start = CACurrentMediaTime(); let display = CADisplayLink(target: self, selector: #selector(tick)); display.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 24); display.add(to: .main, forMode: .common); link = display }
        if !enabled { link?.invalidate(); link = nil }
    }
    @objc private func tick() { setNeedsDisplay() }
    deinit { link?.invalidate() }
    static func world(lat: Double, lon: Double) -> CGPoint {
        let s = sin(max(-85.0511, min(85.0511, lat)) * .pi / 180)
        return CGPoint(x: (lon+180)/360, y: 0.5-log((1+s)/(1-s))/(4 * .pi))
    }
    private var worldSize: CGFloat { CGFloat(256 * pow(2, zoom)) }
    private func screen(_ point: ArchiveLocation) -> CGPoint { screen(Self.world(lat: point.lat, lon: point.lon)) }
    private func screen(_ point: CGPoint) -> CGPoint {
        var dx = point.x-mapCenter.x; if dx > 0.5 { dx -= 1 }; if dx < -0.5 { dx += 1 }
        return CGPoint(x: bounds.midX+dx*worldSize, y: bounds.midY+(point.y-mapCenter.y)*worldSize)
    }
    private func fit() {
        if identity.hasPrefix("main-map") { mapCenter = Self.world(lat: 36.5, lon: -7.5); zoom = 4.45; return }
        guard !points.isEmpty else { return }
        if points.count == 1 { mapCenter = Self.world(lat: points[0].lat, lon: points[0].lon); zoom = ["Municipio","Localidad o zona"].contains(points[0].quality) ? 12 : 15; return }
        let positions = points.map { Self.world(lat: $0.lat, lon: $0.lon) }
        let minX = positions.map(\.x).min()!, maxX = positions.map(\.x).max()!, minY = positions.map(\.y).min()!, maxY = positions.map(\.y).max()!
        mapCenter = CGPoint(x: (minX+maxX)/2, y: (minY+maxY)/2)
        let zx = log2(Double(max(40,bounds.width-70)/max(0.00001,maxX-minX))/256)
        let zy = log2(Double(max(40,bounds.height-70)/max(0.00001,maxY-minY))/256)
        zoom = max(2,min(15,floor(min(zx,zy))))
    }
    @objc private func pan(_ gesture: UIPanGestureRecognizer) {
        let delta = gesture.translation(in: self); mapCenter.x -= delta.x/worldSize; mapCenter.y = max(0,min(1,mapCenter.y-delta.y/worldSize)); mapCenter.x = (mapCenter.x+1).truncatingRemainder(dividingBy: 1); gesture.setTranslation(.zero, in: self); setNeedsDisplay()
        if gesture.state == .ended || gesture.state == .cancelled { reportVisible() }
    }
    @objc private func pinch(_ gesture: UIPinchGestureRecognizer) { zoom = max(2,min(18,zoom+log2(Double(gesture.scale)))); gesture.scale = 1; setNeedsDisplay(); if gesture.state == .ended { reportVisible() } }
    @objc private func tap(_ gesture: UITapGestureRecognizer) {
        let p = gesture.location(in: self)
        let hit = clusters.min { hypot($0.0.x-p.x,$0.0.y-p.y) < hypot($1.0.x-p.x,$1.0.y-p.y) }
        if let hit, hypot(hit.0.x-p.x,hit.0.y-p.y) < 28 { onSelect?(hit.1) }
    }
    private func reportVisible() {
        let ids = points.filter { bounds.insetBy(dx: -8,dy: -8).contains(screen($0)) }.map(\.recordId)
        let current = Set(ids)
        guard current != lastVisible else { return }; lastVisible = current
        DispatchQueue.main.async { [weak self] in self?.onVisibleChange?(Array(current)) }
    }
    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext(), bounds.width > 0 else { return }
        context.setFillColor(UIColor(red: 0.045,green: 0.055,blue: 0.065,alpha: 1).cgColor); context.fill(bounds)
        drawLand(context)
        drawRoute(context)
        var bins: [String: (CGPoint,[ArchiveLocation])] = [:]
        for point in points {
            let p = screen(point); guard bounds.insetBy(dx: -12,dy: -12).contains(p) else { continue }
            let key = "\(Int(p.x/34)):\(Int(p.y/34))"
            if bins[key] != nil { bins[key]!.1.append(point) } else { bins[key] = (p,[point]) }
        }
        clusters = Array(bins.values)
        for (p,group) in clusters {
            let routeNumber = group.count == 1 ? route.firstIndex(where: { $0.id == group[0].id }).map { $0 + 1 } : nil
            let radius: CGFloat = group.count > 1 ? 14 : routeNumber == nil ? 5 : 12
            let color = UIColor(ArchiveTheme.color(group[0].section))
            context.setFillColor(UIColor.black.withAlphaComponent(0.85).cgColor); context.fillEllipse(in: CGRect(x: p.x-radius-2,y: p.y-radius-2,width: (radius+2)*2,height: (radius+2)*2))
            context.setFillColor(group.count > 1 ? color.withAlphaComponent(0.22).cgColor : color.cgColor); context.setStrokeColor(color.cgColor); context.setLineWidth(1.3)
            context.addEllipse(in: CGRect(x: p.x-radius,y: p.y-radius,width: radius*2,height: radius*2)); context.drawPath(using: .fillStroke)
            if group.contains(where: { $0.id == selectedID }) { context.setStrokeColor(UIColor.white.cgColor); context.setLineWidth(2); context.strokeEllipse(in: CGRect(x: p.x-radius-4,y: p.y-radius-4,width: (radius+4)*2,height: (radius+4)*2)) }
            if group.count > 1 { label(String(Set(group.map(\.caseId)).count),at: CGPoint(x:p.x-16,y:p.y-9),width:32,centered:true) }
            else if let routeNumber { label(String(routeNumber),at: CGPoint(x:p.x-16,y:p.y-9),width:32,centered:true) }
            if group.count == 1 { label(group[0].place,at: CGPoint(x: max(4,min(bounds.width-155,p.x+12)),y: max(20,min(bounds.height-45,p.y+10))),width:150) }
        }
        label("Mapa local · sin detalle de calles",at:CGPoint(x:8,y:7),width:bounds.width-16)
    }
    private func drawLand(_ context: CGContext) {
        context.setFillColor(UIColor(red:0.12,green:0.13,blue:0.14,alpha:1).cgColor); context.setStrokeColor(UIColor(white:0.22,alpha:1).cgColor); context.setLineWidth(0.6)
        for polygon in Self.land {
            let path = CGMutablePath()
            for ring in polygon {
                for (i,p) in ring.enumerated() where p.count == 2 { let normalized = Self.world(lat:p[1],lon:p[0]); let xy = CGPoint(x:bounds.midX+(normalized.x-mapCenter.x)*worldSize,y:bounds.midY+(normalized.y-mapCenter.y)*worldSize); if i == 0 { path.move(to:xy) } else { path.addLine(to:xy) } }; path.closeSubpath()
            }
            context.addPath(path); context.drawPath(using:.eoFillStroke)
        }
    }
    private func drawRoute(_ context: CGContext) {
        guard route.count > 1 else { return }
        let p = route.map(screen); context.setStrokeColor(UIColor(ArchiveTheme.color(points.first?.section ?? "Crímenes")).withAlphaComponent(0.65).cgColor); context.setLineWidth(2); context.setLineDash(phase:0,lengths:[5,5]); context.addLines(between:p); context.strokePath(); context.setLineDash(phase:0,lengths:[])
        if animate && !UIAccessibility.isReduceMotionEnabled {
            let phase = (CACurrentMediaTime()-start).truncatingRemainder(dividingBy:Double(route.count-1)*3)/3
            let index = min(p.count-2,Int(phase)), t = CGFloat(phase-Double(index)); let x = p[index].x+(p[index+1].x-p[index].x)*t, y = p[index].y+(p[index+1].y-p[index].y)*t
            context.setFillColor(UIColor.white.cgColor); context.fillEllipse(in:CGRect(x:x-4,y:y-4,width:8,height:8))
        }
    }
    private func label(_ text:String,at point:CGPoint,width:CGFloat,centered:Bool=false) {
        let style = NSMutableParagraphStyle(); style.alignment = centered ? .center : .left
        (text as NSString).draw(in:CGRect(x:point.x,y:point.y,width:width,height:38),withAttributes:[.font:UIFont(name:"Roboto-Regular",size:12) ?? UIFont.systemFont(ofSize:12),.foregroundColor:UIColor(white:0.88,alpha:1),.paragraphStyle:style])
    }
}

struct MainMapScreen: View {
    @EnvironmentObject private var store: ArchiveStore
    @EnvironmentObject private var memory: ArchiveNavigationMemory
    let open: (String) -> Void
    @State private var visibleIDs: Set<String> = []
    @State private var choices: [ArchiveLocation] = []
    @State private var showChoices = false
    @State private var zoom = 0
    @State private var reset = 0
    private var context: ArchiveCategoryContext { memory.context(for: .map) }
    private var query: ArchiveSearch.Query { ArchiveSearch.Query(context.query) }
    private var sections: Set<String> { Set(context.mapSections) }
    var points: [ArchiveLocation] {
        return store.mainLocations.filter { point in sections.contains(point.section) && store.byID[point.recordId].map { store.prepared.rank($0, query: query) != nil } == true }
    }
    var records: [ArchiveRecord] {
        let allowed = Set(points.map(\.recordId))
        return store.prepared.ordered(visibleIDs.intersection(allowed).compactMap { store.byID[$0] }, query: query)
    }
    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:16) {
                ViewThatFits(in: .horizontal) {
                    mapFilters
                    ScrollView(.horizontal) { mapFilters }.scrollIndicators(.hidden)
                }
                HybridMap(points:points,route:[],identity:"main-map",zoomStep:zoom,resetStep:reset,onVisibleChange:{ visibleIDs = Set($0) }) { tapped in
                    let unique = Dictionary(grouping:tapped,by:\.caseId).compactMap { $0.value.first }.sorted { $0.name < $1.name }
                    if unique.count == 1, let point = unique.first { open(point.recordId) } else { choices = unique; showChoices = true }
                }.frame(height:470).accessibilityLabel("Mapa principal. Una ubicación principal por expediente.").id("mainMapOverview")
                HStack { Button { zoom -= 1 } label: { Image(systemName:"minus.magnifyingglass") }; Button { zoom += 1 } label: { Image(systemName:"plus.magnifyingglass") }; Spacer();Button("España") { reset += 1 } }
                Text("Casos en esta zona").font(ArchiveTheme.bold(22));Text("\(records.count) expedientes visibles").font(ArchiveTheme.text(14)).foregroundStyle(ArchiveTheme.muted).accessibilityIdentifier("mapVisibleCount")
                LazyVStack(spacing:9) { ForEach(records) { record in Button { open(record.id) } label: { RecordCard(record:record, query: query) }.buttonStyle(.plain).id(record.id) } }.scrollTargetLayout()
            }.padding(16).scrollTargetLayout()
        }.accessibilityIdentifier("mainMapContent").scrollPosition(id: memory.binding(for: .map, \.scrollID), anchor: .top)
            .scrollDismissesKeyboard(.interactively)
            .background(ArchiveTheme.canvas)
            .searchable(text: memory.binding(for: .map, \.query), placement: .navigationBarDrawer(displayMode: .always), prompt: "Nombre o localidad")
            .confirmationDialog("Expedientes en este punto",isPresented:$showChoices,titleVisibility:.visible) { ForEach(choices) { point in Button(store.byID[point.recordId]?.displayTitle ?? point.name) { open(point.recordId) } };Button("Cancelar",role:.cancel) {} }
    }
    private var mapFilters: some View {
        HStack { ForEach(["Crímenes","Terrorismo","Violaciones"],id:\.self) { name in
            Button { memory.update(.map) { state in if state.mapSections.contains(name) { state.mapSections.removeAll { $0 == name } } else { state.mapSections.append(name) } } } label: {
                HStack(spacing:5) { Circle().fill(ArchiveTheme.color(name)).frame(width:7,height:7);Text(name).font(ArchiveTheme.text(12)).fixedSize() }.foregroundStyle(sections.contains(name) ? .white : ArchiveTheme.muted).padding(.vertical,9).padding(.horizontal,7).background(ArchiveTheme.surface.opacity(sections.contains(name) ? 1 : 0.4), in: RoundedRectangle(cornerRadius: 8))
            }.accessibilityAddTraits(sections.contains(name) ? .isSelected : [])
        } }
    }
}

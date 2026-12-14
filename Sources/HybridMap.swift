import SwiftUI
import MapKit
import Network

enum ArchiveMapMode: String, CaseIterable { case automatic = "Automático", local = "Mapa local" }
enum ArchiveConnection: Equatable { case unknown, online, offline }
struct ArchiveMapPolicy {
    static func usesOnline(visible: Bool, mode: ArchiveMapMode, connection: ArchiveConnection, failed: Bool) -> Bool {
        visible && mode == .automatic && connection == .online && !failed
    }
}
final class MapConnection: ObservableObject {
    @Published private(set) var status: ArchiveConnection = .unknown
    private var monitor: NWPathMonitor?
    private var generation = UUID()
    func start() {
        guard monitor == nil else { return }
        let token = UUID(); generation = token
        let next = NWPathMonitor(); monitor = next
        next.pathUpdateHandler = { [weak self] path in
            let available = path.status == .satisfied
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == token else { return }
                self.status = available ? .online : .offline
            }
        }
        next.start(queue: DispatchQueue(label: "org.crimipedia.map.connection"))
    }
    func stop() { generation = UUID(); monitor?.cancel(); monitor = nil; status = .unknown }
    deinit { monitor?.cancel() }
}
private struct MapVisibility: PreferenceKey {
    static var defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}
// This wrapper is the only place that creates MKMapView. Offscreen case maps
// remain placeholders; neither connectivity monitoring nor MapKit starts there.
struct HybridMap: View {
    let points: [ArchiveLocation]
    let route: [ArchiveLocation]
    let identity: String
    var selectedID: String? = nil
    var zoomStep = 0
    var resetStep = 0
    var animate = false
    var onVisibleChange: (([String]) -> Void)? = nil
    var onActivityChange: ((Bool) -> Void)? = nil
    var onSelect: ([ArchiveLocation]) -> Void
    @StateObject private var connection = MapConnection()
    @State private var visible = false
    @State private var mode: ArchiveMapMode = ProcessInfo.processInfo.arguments.contains("--local-maps") ? .local : .automatic
    @State private var failed = false
    @State private var attempt = UUID()
    @Environment(\.scenePhase) private var scenePhase
    private var active: Bool { visible && scenePhase == .active }
    private var online: Bool { ArchiveMapPolicy.usesOnline(visible: active, mode: mode, connection: connection.status, failed: failed) }
    var body: some View {
        VStack(spacing: 7) {
            Picker("Cartografía", selection: $mode) { ForEach(ArchiveMapMode.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented).accessibilityIdentifier("mapMode")
            ZStack {
                if online {
                    AppleArchiveMap(points: points, route: route, identity: identity, selectedID: selectedID, zoomStep: zoomStep, resetStep: resetStep, animate: animate, onVisibleChange: onVisibleChange, onFailure: { failed = true }, onSelect: onSelect).id(attempt).accessibilityIdentifier("appleMap")
                } else if active {
                    OfflineMap(points: points, route: route, identity: identity, selectedID: selectedID, zoomStep: zoomStep, resetStep: resetStep, animate: animate, onVisibleChange: onVisibleChange, onSelect: onSelect).accessibilityIdentifier("localMap")
                } else {
                    Rectangle().fill(ArchiveTheme.surface).overlay(Text("Mapa del expediente").font(ArchiveTheme.text(13)).foregroundStyle(ArchiveTheme.muted))
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity).clipped()
            HStack(alignment: .top) {
                Text(online ? "Apple Maps · callejero online" : "Natural Earth · mapa local sin detalle de calles").font(ArchiveTheme.text(10)).foregroundStyle(ArchiveTheme.muted)
                Spacer()
                if failed && mode == .automatic { Button("Reintentar") { attempt = UUID(); failed = false }.font(ArchiveTheme.text(12)) }
            }
        }
        .background(GeometryReader { proxy in Color.clear.preference(key: MapVisibility.self, value: proxy.frame(in: .global).intersects(UIScreen.main.bounds)) })
        .onPreferenceChange(MapVisibility.self) { visible = $0; updateMonitoring(); onActivityChange?(active) }
        .onChange(of: mode) { _, _ in updateMonitoring() }
        .onChange(of: scenePhase) { _, _ in updateMonitoring(); onActivityChange?(active) }
        .onChange(of: connection.status) { _, status in if status == .online { failed = false; attempt = UUID() } }
        .onDisappear { visible = false; connection.stop(); onActivityChange?(false) }
    }
    private func updateMonitoring() {
        if active && mode == .automatic { connection.start() } else { connection.stop() }
    }
}

private final class CrimeAnnotation: NSObject, MKAnnotation {
    let point: ArchiveLocation
    var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: point.lat, longitude: point.lon) }
    var title: String? { point.name }
    init(_ point: ArchiveLocation) { self.point = point }
}
struct AppleArchiveMap: UIViewRepresentable {
    let points: [ArchiveLocation]
    let route: [ArchiveLocation]
    let identity: String
    let selectedID: String?
    let zoomStep: Int
    let resetStep: Int
    let animate: Bool
    let onVisibleChange: (([String]) -> Void)?
    let onFailure: () -> Void
    let onSelect: ([ArchiveLocation]) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView(frame: .zero)
        map.overrideUserInterfaceStyle = .dark
        let configuration = MKStandardMapConfiguration(emphasisStyle: .muted)
        configuration.pointOfInterestFilter = .excludingAll
        map.preferredConfiguration = configuration
        map.showsUserLocation = false; map.showsCompass = true; map.isPitchEnabled = false
        map.delegate = context.coordinator
        context.coordinator.map = map
        return map
    }
    func updateUIView(_ map: MKMapView, context: Context) { context.coordinator.update(self, map: map) }
    static func dismantleUIView(_ map: MKMapView, coordinator: Coordinator) { coordinator.stop(); map.delegate = nil; map.removeOverlays(map.overlays); map.removeAnnotations(map.annotations) }
    final class Coordinator: NSObject, MKMapViewDelegate {
        var owner: AppleArchiveMap
        weak var map: MKMapView?
        private var identity = ""
        private var pointSignature = ""
        private var routeSignature = ""
        private var selectedID: String?
        private var zoomStep = 0
        private var resetStep = 0
        private var animation: Timer?
        private var animationStart = Date()
        private var cursor: MKPointAnnotation?
        private var failureWork: DispatchWorkItem?
        private var lastVisible: Set<String>?
        private var stopped = false
        init(_ owner: AppleArchiveMap) { self.owner = owner }
        func update(_ next: AppleArchiveMap, map: MKMapView) {
            owner = next
            let changedIdentity = identity != next.identity
            let signature = next.points.map { "\($0.id):\($0.lat):\($0.lon)" }.joined(separator: "|")
            let changedPoints = signature != pointSignature
            if changedPoints { pointSignature = signature; map.removeAnnotations(map.annotations.filter { $0 is CrimeAnnotation || $0 is MKClusterAnnotation }); map.addAnnotations(next.points.map(CrimeAnnotation.init)) }
            let pathSignature = next.route.map(\.id).joined(separator: "|")
            if pathSignature != routeSignature {
                routeSignature = pathSignature; map.removeOverlays(map.overlays)
                if next.route.count > 1 { let coords = next.route.map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon) }; map.addOverlay(MKPolyline(coordinates: coords, count: coords.count)) }
            }
            if changedIdentity || resetStep != next.resetStep { identity = next.identity; resetStep = next.resetStep; fit(map) }
            if zoomStep != next.zoomStep {
                let factor = pow(0.5, Double(next.zoomStep - zoomStep)); zoomStep = next.zoomStep
                var region = map.region; region.span.latitudeDelta = max(0.001, min(160, region.span.latitudeDelta * factor)); region.span.longitudeDelta = max(0.001, min(350, region.span.longitudeDelta * factor)); map.setRegion(region, animated: !UIAccessibility.isReduceMotionEnabled)
            }
            if selectedID != next.selectedID || changedIdentity {
                selectedID = next.selectedID
                if let point = next.points.first(where: { $0.id == next.selectedID }) { focus(point, map: map) }
            }
            updateAnimation()
            if changedPoints { DispatchQueue.main.async { [weak self, weak map] in if let map { self?.report(map) } } }
        }
        private func fit(_ map: MKMapView) {
            if owner.identity.hasPrefix("main-map") { map.setRegion(MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: 36.5, longitude: -7.5), span: MKCoordinateSpan(latitudeDelta: 17, longitudeDelta: 20)), animated: false); return }
            if owner.points.count == 1, let point = owner.points.first { focus(point, map: map); return }
            var rect = MKMapRect.null
            for point in owner.points { let p = MKMapPoint(CLLocationCoordinate2D(latitude: point.lat, longitude: point.lon)); rect = rect.union(MKMapRect(x: p.x, y: p.y, width: 1, height: 1)) }
            if max(rect.width, rect.height) < 100, let point = owner.points.first { focus(point, map: map); return }
            if !rect.isNull { map.setVisibleMapRect(rect, edgePadding: UIEdgeInsets(top: 55, left: 40, bottom: 45, right: 40), animated: false) }
        }
        private func focus(_ point: ArchiveLocation, map: MKMapView) {
            let span = ["Municipio", "Localidad o zona"].contains(point.quality) ? 0.06 : 0.012
            map.setRegion(MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: point.lat, longitude: point.lon), span: MKCoordinateSpan(latitudeDelta: span, longitudeDelta: span)), animated: !UIAccessibility.isReduceMotionEnabled)
        }
        private func report(_ map: MKMapView) {
            guard !stopped else { return }
            let ids = owner.points.filter { map.visibleMapRect.contains(MKMapPoint(CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon))) }.map(\.recordId)
            let visible = Set(ids)
            guard visible != lastVisible else { return }; lastVisible = visible
            DispatchQueue.main.async { [weak self] in guard let self, !self.stopped else { return }; self.owner.onVisibleChange?(Array(visible)) }
        }
        func mapView(_ mapView: MKMapView, regionDidChangeAnimated animated: Bool) { report(mapView) }
        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            if annotation === cursor {
                let view = MKAnnotationView(annotation: annotation, reuseIdentifier: nil)
                view.image = UIImage(systemName: "circle.fill")?.withTintColor(.white, renderingMode: .alwaysOriginal); view.isEnabled = false; return view
            }
            let members: [ArchiveLocation]
            if let point = annotation as? CrimeAnnotation { members = [point.point] }
            else if let cluster = annotation as? MKClusterAnnotation { members = cluster.memberAnnotations.compactMap { ($0 as? CrimeAnnotation)?.point } }
            else { return nil }
            let view = (mapView.dequeueReusableAnnotationView(withIdentifier: "crime") as? MKMarkerAnnotationView) ?? MKMarkerAnnotationView(annotation: annotation, reuseIdentifier: "crime")
            view.annotation = annotation; view.canShowCallout = false
            view.clusteringIdentifier = annotation is CrimeAnnotation ? "crimes" : nil
            view.markerTintColor = UIColor(ArchiveTheme.color(members.first?.section ?? "Crímenes"))
            view.glyphText = members.count > 1 ? String(Set(members.map(\.caseId)).count) : nil
            if members.count == 1, let point = members.first, let step = owner.route.firstIndex(where: { $0.id == point.id }) {
                view.glyphText = String(step + 1); view.glyphImage = nil
            } else { view.glyphImage = members.count == 1 ? UIImage(systemName: "circle.fill") : nil }
            view.displayPriority = .defaultHigh
            view.accessibilityLabel = members.count > 1 ? "\(members.count) expedientes" : members.first?.name
            return view
        }
        func mapView(_ mapView: MKMapView, didSelect view: MKAnnotationView) {
            let points: [ArchiveLocation]
            if let point = view.annotation as? CrimeAnnotation { points = [point.point] }
            else if let cluster = view.annotation as? MKClusterAnnotation { points = cluster.memberAnnotations.compactMap { ($0 as? CrimeAnnotation)?.point } }
            else { return }
            mapView.deselectAnnotation(view.annotation, animated: false)
            DispatchQueue.main.async { [weak self] in guard let self, !self.stopped else { return }; self.owner.onSelect(points) }
        }
        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            guard let line = overlay as? MKPolyline else { return MKOverlayRenderer(overlay: overlay) }
            let renderer = MKPolylineRenderer(polyline: line); renderer.strokeColor = UIColor(ArchiveTheme.color(owner.points.first?.section ?? "Crímenes")); renderer.lineWidth = 2; renderer.lineDashPattern = [5, 5]; return renderer
        }
        func mapViewDidFailLoadingMap(_ mapView: MKMapView, withError error: Error) {
            // Apple can report transient overlap errors while panning. Wait for
            // rendering to recover; do not loop through automatic retries.
            failureWork?.cancel()
            let task = DispatchWorkItem { [weak self] in guard let self, !self.stopped else { return }; self.owner.onFailure() }
            failureWork = task; DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: task)
        }
        func mapViewDidFinishLoadingMap(_ mapView: MKMapView) { failureWork?.cancel(); failureWork = nil }
        func mapViewDidFinishRenderingMap(_ mapView: MKMapView, fullyRendered: Bool) { if fullyRendered { failureWork?.cancel(); failureWork = nil } }
        private func updateAnimation() {
            guard owner.animate, owner.route.count > 1, !UIAccessibility.isReduceMotionEnabled, !stopped else { animation?.invalidate(); animation = nil; if let cursor { map?.removeAnnotation(cursor) }; cursor = nil; return }
            guard animation == nil else { return }
            animationStart = Date()
            animation = Timer.scheduledTimer(withTimeInterval: 1.0 / 24, repeats: true) { [weak self] _ in self?.tick() }
            if let animation { RunLoop.main.add(animation, forMode: .common) }
        }
        private func tick() {
            guard let map, map.window != nil, owner.route.count > 1 else { return }
            if UIAccessibility.isReduceMotionEnabled { updateAnimation(); return }
            let phase = Date().timeIntervalSince(animationStart).truncatingRemainder(dividingBy: Double(owner.route.count - 1) * 3) / 3
            let index = min(owner.route.count - 2, Int(phase)), t = phase - Double(index)
            let a = owner.route[index], b = owner.route[index + 1]
            let coordinate = CLLocationCoordinate2D(latitude: a.lat + (b.lat - a.lat) * t, longitude: a.lon + (b.lon - a.lon) * t)
            if cursor == nil { let next = MKPointAnnotation(); next.coordinate = coordinate; cursor = next; map.addAnnotation(next) } else { cursor?.coordinate = coordinate }
        }
        func stop() { stopped = true; animation?.invalidate(); animation = nil; failureWork?.cancel(); failureWork = nil }
        deinit { animation?.invalidate(); failureWork?.cancel() }
    }
}

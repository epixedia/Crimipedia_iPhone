import Foundation
import SwiftUI
import UIKit
import ImageIO

enum ArchiveTheme {
    static let canvas = Color(red: 0.045, green: 0.055, blue: 0.067)
    static let surface = Color(red: 0.075, green: 0.085, blue: 0.10)
    static let accent = Color(red: 1, green: 0.34, blue: 0.34)
    static let muted = Color(red: 0.66, green: 0.70, blue: 0.75)
    static let teal = Color(red: 0.47, green: 0.84, blue: 0.78)
    static let yellow = Color(red: 0.93, green: 0.77, blue: 0.34)
    static func text(_ size: CGFloat = 17) -> Font { .custom("Roboto-Regular", size: size, relativeTo: .body) }
    static func bold(_ size: CGFloat = 17) -> Font { .custom("Roboto-Bold", size: size, relativeTo: .headline) }
    static func color(_ section: String) -> Color { section == "Terrorismo" ? accent : section == "Violaciones" ? yellow : teal }
}
enum OfflineAssets {
    static let root: URL = {
        guard let url = Bundle.main.url(forResource: "Archive", withExtension: nil) else { preconditionFailure("No está integrado el archivo de Crimipedia") }
        return url
    }()
    static func url(_ name: String) -> URL { root.appendingPathComponent(name) }
    private static let cache: NSCache<NSString, UIImage> = {
        let value = NSCache<NSString, UIImage>(); value.totalCostLimit = 48 * 1024 * 1024; value.countLimit = 180; return value
    }()
    static func image(_ name: String, maxPixel: Int = 960) -> UIImage? {
        let key = "\(name)|\(maxPixel)" as NSString
        if let value = cache.object(forKey: key) { return value }
        guard let source = CGImageSourceCreateWithURL(url(name) as CFURL, nil),
              let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: maxPixel, kCGImageSourceShouldCacheImmediately: true] as CFDictionary) else { return nil }
        let image = UIImage(cgImage: thumbnail); cache.setObject(image, forKey: key, cost: thumbnail.bytesPerRow * thumbnail.height); return image
    }
}
struct LocalPicture: View {
    let path: String
    var maxPixel = 960
    var fit = true
    var fallback: String? = nil
    @State private var image: UIImage?
    @State private var unavailable = false
    var body: some View {
        Group {
            if let image { Image(uiImage: image).resizable().aspectRatio(contentMode: fit ? .fit : .fill) }
            else if unavailable { Rectangle().fill(ArchiveTheme.surface).overlay { Image(systemName: "photo").foregroundStyle(ArchiveTheme.muted).accessibilityLabel("Imagen no disponible") } }
            else { Rectangle().fill(ArchiveTheme.surface).overlay { ProgressView().tint(ArchiveTheme.muted) } }
        }
        .task(id: path + String(maxPixel) + (fallback ?? "")) {
            let name = path; let size = maxPixel; let backup = fallback
            image = nil; unavailable = false
            let loaded = await Task.detached(priority: .userInitiated) {
                OfflineAssets.image(name, maxPixel: size) ?? backup.flatMap { OfflineAssets.image($0, maxPixel: size) }
            }.value
            guard !Task.isCancelled else { return }
            image = loaded; unavailable = loaded == nil
        }
    }
}
struct KnifeMark: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + x * rect.width, y: rect.minY + y * rect.height) }
        path.move(to: p(0.40, 0.57)); path.addLine(to: p(0.92, 0.05)); path.addQuadCurve(to: p(0.57, 0.72), control: p(1, 0.49)); path.closeSubpath()
        path.move(to: p(0.40, 0.57)); path.addLine(to: p(0.57, 0.72)); path.addLine(to: p(0.18, 0.98)); path.addLine(to: p(0.05, 0.86)); path.closeSubpath(); return path
    }
}

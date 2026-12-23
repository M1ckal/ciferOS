// Draws the app's icon: CIFER's ring, lit, inside a block of smoked glass.   swift tools/icon.swift assets/ciferOS.icns
import AppKit
import SwiftUI

/// The three parts of the ring, in degrees, clockwise from the right. Measured on CIFER's own logo.
let parts: [(Double, Double)] = [(180, 272), (-60, 32), (60, 152)]

struct Part: Shape {
    let from: Double, to: Double
    func path(in r: CGRect) -> Path {
        var p = Path(); let c = CGPoint(x: r.midX, y: r.midY), o = r.width / 2
        p.addArc(center: c, radius: o, startAngle: .degrees(from), endAngle: .degrees(to), clockwise: false)
        p.addArc(center: c, radius: o * 0.571, startAngle: .degrees(to), endAngle: .degrees(from), clockwise: true)
        p.closeSubpath(); return p
    }
}
struct Ring: View { var body: some View { ZStack { ForEach(0..<3, id: \.self) { Part(from: parts[$0].0, to: parts[$0].1) } } } }

struct Icon: View {
    let small: Bool
    var body: some View {
        let tile = RoundedRectangle(cornerRadius: 186, style: .continuous), hot = Color(red: 1, green: 0.29, blue: 0.11), size: CGFloat = small ? 610 : 500
        ZStack {
            tile.fill(.black.opacity(0.55)).frame(width: 824, height: 824).blur(radius: 26).offset(y: 16)
            ZStack {
                LinearGradient(colors: [Color(white: 0.135), Color(red: 0.035, green: 0.03, blue: 0.035)], startPoint: .top, endPoint: .bottom)
                RadialGradient(colors: [hot.opacity(0.62), hot.opacity(0.16), .clear], center: UnitPoint(x: 0.5, y: 1.04), startRadius: 0, endRadius: 520)
                RadialGradient(colors: [hot.opacity(0.42), .clear], center: .center, startRadius: 120, endRadius: 420)
                if !small {
                    RoundedRectangle(cornerRadius: 132, style: .continuous).strokeBorder(LinearGradient(colors: [.white.opacity(0.17), .white.opacity(0.02), hot.opacity(0.42)], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 3).padding(62)
                    LinearGradient(stops: [.init(color: .white.opacity(0.13), location: 0), .init(color: .white.opacity(0.02), location: 0.42), .init(color: .clear, location: 0.421)], startPoint: UnitPoint(x: 0.1, y: 0), endPoint: UnitPoint(x: 0.62, y: 0.9))
                }
                Ring().foregroundStyle(hot).frame(width: size, height: size).blur(radius: 46).opacity(0.75)
                Ring().foregroundStyle(LinearGradient(colors: [Color(red: 1, green: 0.52, blue: 0.32), hot, Color(red: 0.86, green: 0.19, blue: 0.03)], startPoint: .top, endPoint: .bottom)).frame(width: size, height: size)
            }
            .frame(width: 824, height: 824).clipShape(tile)
            tile.strokeBorder(LinearGradient(colors: [.white.opacity(0.34), .white.opacity(0.05), hot.opacity(0.35)], startPoint: .top, endPoint: .bottom), lineWidth: small ? 10 : 4).frame(width: 824, height: 824)
        }
        .frame(width: 1024, height: 1024)
    }
}

MainActor.assumeIsolated {
    let out = URL(fileURLWithPath: CommandLine.arguments[1]), set = FileManager.default.temporaryDirectory.appendingPathComponent("ciferOS-\(getpid()).iconset")
    try! FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
    for points in [16, 32, 128, 256, 512] {
        for scale in [1, 2] {
            let px = points * scale, r = ImageRenderer(content: Icon(small: px <= 64)); r.scale = 2
            let big = r.cgImage!, c = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            c.interpolationQuality = .high; c.draw(big, in: CGRect(x: 0, y: 0, width: px, height: px))
            let png = NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!
            try! png.write(to: set.appendingPathComponent("icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"))
            if px == 1024, CommandLine.arguments.count > 2 { try! png.write(to: URL(fileURLWithPath: CommandLine.arguments[2])) }
        }
    }
    let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil"); p.arguments = ["-c", "icns", "-o", out.path, set.path]
    try! p.run(); p.waitUntilExit(); try? FileManager.default.removeItem(at: set)
    print(p.terminationStatus == 0 ? "\(out.path)" : "iconutil failed")
}

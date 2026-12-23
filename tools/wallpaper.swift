// Lays a brand render on a night background that fades to black on every side.
//   swift tools/wallpaper.swift assets/renders/vault-prism-1536.webp image/desktop/root/usr/share/cifer/wallpaper.jpg 2880x1800 0.80
import AppKit
import ImageIO
import UniformTypeIdentifiers

let a = CommandLine.arguments
let size = a[3].split(separator: "x").map { Int($0)! }, (w, h) = (size[0], size[1])
let share = CGFloat(Double(a[4])!)
let src = CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithURL(URL(fileURLWithPath: a[1]) as CFURL, nil)!, 0, nil)!
let space = CGColorSpace(name: CGColorSpace.sRGB)!
func canvas() -> CGContext {
    CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
}
func gray(_ v: CGFloat, _ al: CGFloat = 1) -> CGColor { CGColor(colorSpace: space, components: [v, v, v, al])! }
let night = CGColor(colorSpace: space, components: [5 / 255, 5 / 255, 6 / 255, 1])!

// The picture, large, slightly below the middle so the bar and the dock keep quiet ground.
let pic = canvas()
pic.interpolationQuality = .high
let pw = CGFloat(w) * share, ph = pw * CGFloat(src.height) / CGFloat(src.width)
let box = CGRect(x: (CGFloat(w) - pw) / 2 - pw * 0.012, y: (CGFloat(h) - ph) / 2 - CGFloat(h) * 0.005, width: pw, height: ph)
pic.draw(src, in: box)
// Its edges dissolve.
pic.setBlendMode(.destinationIn)
for (from, to) in [(CGPoint(x: box.minX, y: 0), CGPoint(x: box.minX + pw * 0.22, y: 0)), (CGPoint(x: box.maxX, y: 0), CGPoint(x: box.maxX - pw * 0.20, y: 0)),
                   (CGPoint(x: 0, y: box.minY), CGPoint(x: 0, y: box.minY + ph * 0.24)), (CGPoint(x: 0, y: box.maxY), CGPoint(x: 0, y: box.maxY - ph * 0.10))] {
    let g = CGGradient(colorsSpace: space, colors: [gray(0, 0), gray(0, 0.55), gray(0, 1)] as CFArray, locations: [0, 0.5, 1])!
    pic.drawLinearGradient(g, start: from, end: to, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
}

let out = canvas()
out.setFillColor(night); out.fill(CGRect(x: 0, y: 0, width: w, height: h))
let glow = CGGradient(colorsSpace: space, colors: [CGColor(colorSpace: space, components: [1, 0.35, 0.145, 0.11])!, CGColor(colorSpace: space, components: [1, 0.35, 0.145, 0])!] as CFArray, locations: [0, 1])!
out.drawRadialGradient(glow, startCenter: CGPoint(x: w / 2, y: Int(Double(h) * 0.16)), startRadius: 0, endCenter: CGPoint(x: w / 2, y: Int(Double(h) * 0.16)), endRadius: CGFloat(w) * 0.42, options: [])
out.setBlendMode(.screen)
out.draw(pic.makeImage()!, in: CGRect(x: 0, y: 0, width: w, height: h))
// One level of noise hides the steps a dark gradient would show.
let px = out.data!.bindMemory(to: UInt8.self, capacity: w * h * 4)
var seed: UInt64 = 0x9E3779B97F4A7C15
for i in 0..<(w * h) {
    seed ^= seed << 13; seed ^= seed >> 7; seed ^= seed << 17
    let n = Int(seed & 3) - 1
    for c in 0..<3 { px[i * 4 + c] = UInt8(clamping: Int(px[i * 4 + c]) + (n == 2 ? 0 : n)) }
}
let type: UTType = a[2].hasSuffix("png") ? .png : .jpeg
let d = CGImageDestinationCreateWithURL(URL(fileURLWithPath: a[2]) as CFURL, type.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(d, out.makeImage()!, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
guard CGImageDestinationFinalize(d) else { exit(1) }

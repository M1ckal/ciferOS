// Converts a render to a JPEG the app can load.
//   swift tools/picture.swift assets/renders/vault-mechanism-1300.webp assets/pictures/mechanism.jpg 0.90
import AppKit
import ImageIO
import UniformTypeIdentifiers
let a = CommandLine.arguments
let s = CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithURL(URL(fileURLWithPath: a[1]) as CFURL, nil)!, 0, nil)!
let d = CGImageDestinationCreateWithURL(URL(fileURLWithPath: a[2]) as CFURL, UTType.jpeg.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(d, s, [kCGImageDestinationLossyCompressionQuality: Double(a[3])!] as CFDictionary)
exit(CGImageDestinationFinalize(d) ? 0 : 1)

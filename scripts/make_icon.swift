// SunoForge — génération de AppIcon.icns (exécuté par scripts/make_icns.sh).
// Dessin offscreen via CoreGraphics+CoreText (NSImage.lockFocus échoue sans WindowServer).

import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

let S = 1024
guard let ctx = CGContext(data: nil, width: S, height: S, bitsPerComponent: 8, bytesPerRow: 0,
                          space: CGColorSpace(name: CGColorSpace.sRGB)!,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { exit(1) }
let full = CGRect(x: 0, y: 0, width: S, height: S)
// fond arrondi dégradé
let radius: CGFloat = 220
let bg = CGPath(roundedRect: full, cornerWidth: radius, cornerHeight: radius, transform: nil)
ctx.addPath(bg); ctx.clip()
let grad = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
    colors: [CGColor(red: 0.11, green: 0.09, blue: 0.10, alpha: 1),
             CGColor(red: 0.24, green: 0.13, blue: 0.10, alpha: 1)] as CFArray, locations: [0.0, 1.0])!
ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: S), end: CGPoint(x: 0, y: 0), options: [])
let cx = CGFloat(S)/2, cy = CGFloat(S)/2 + 40
// vinyle
ctx.setFillColor(CGColor(red: 0.02, green: 0.02, blue: 0.02, alpha: 1))
ctx.fillEllipse(in: CGRect(x: cx-330, y: cy-330, width: 660, height: 660))
ctx.setStrokeColor(CGColor(gray: 0.22, alpha: 1)); ctx.setLineWidth(2)
var r: CGFloat = 315
while r > 150 { ctx.strokeEllipse(in: CGRect(x: cx-r, y: cy-r, width: 2*r, height: 2*r)); r -= 14 }
// étiquette
let lg = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
    colors: [CGColor(red: 1.0, green: 0.45, blue: 0.15, alpha: 1),
             CGColor(red: 0.95, green: 0.22, blue: 0.10, alpha: 1)] as CFArray, locations: [0.0, 1.0])!
ctx.saveGState()
ctx.addEllipse(in: CGRect(x: cx-130, y: cy-130, width: 260, height: 260)); ctx.clip()
ctx.drawLinearGradient(lg, start: CGPoint(x: cx, y: cy+130), end: CGPoint(x: cx, y: cy-130), options: [])
ctx.restoreGState()
ctx.setFillColor(CGColor(red: 0.02, green: 0.02, blue: 0.02, alpha: 1))
ctx.fillEllipse(in: CGRect(x: cx-18, y: cy-18, width: 36, height: 36))
// texte MP3
let font = CTFontCreateWithName("Helvetica-Bold" as CFString, 170, nil)
let attrs: [CFString: Any] = [kCTFontAttributeName: font, kCTForegroundColorAttributeName: CGColor(gray: 0.96, alpha: 1)]
let line = CTLineCreateWithAttributedString(NSAttributedString(string: "MP3", attributes: attrs as [NSAttributedString.Key: Any]))
let bounds = CTLineGetBoundsWithOptions(line, .useOpticalBounds)
ctx.textPosition = CGPoint(x: cx - bounds.width/2, y: 95)
CTLineDraw(line, ctx)
guard let img = ctx.makeImage() else { exit(1) }
let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: "icon_1024.png") as CFURL,
                                           UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(dest, img, nil)
print(CGImageDestinationFinalize(dest) ? "icon png written" : "FAILED")


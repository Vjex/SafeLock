import AppKit
import ImageIO
import UniformTypeIdentifiers

let canvasSize = NSSize(width: 440, height: 170)
let pixelScale: CGFloat = 2
let framesPerSecond = 12.0
let loopDuration = 7.6
let floorHeight: CGFloat = 34
let laptopCenterX: CGFloat = 120
let seatX: CGFloat = 190
let offstageX: CGFloat = 500

struct Actor {
    let emoji: String
    let centerX: CGFloat
    let size: CGFloat
}

struct Bubble {
    let text: String
    let anchorX: CGFloat
    let anchorY: CGFloat
    let isAlert: Bool
}

func progress(_ time: Double, from start: Double, to end: Double) -> CGFloat {
    CGFloat(min(1, max(0, (time - start) / (end - start))))
}

func interpolate(_ start: CGFloat, _ end: CGFloat, _ fraction: CGFloat) -> CGFloat {
    start + (end - start) * fraction
}

func walkBounce(_ time: Double) -> CGFloat {
    CGFloat(abs(sin(time * 14))) * 5
}

func drawEmoji(_ emoji: String, centerX: CGFloat, baseY: CGFloat, size: CGFloat) {
    let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: size)]
    let text = emoji as NSString
    let textSize = text.size(withAttributes: attributes)
    text.draw(at: NSPoint(x: centerX - textSize.width / 2, y: baseY), withAttributes: attributes)
}

func drawBubble(_ bubble: Bubble) {
    let attributes: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 14, weight: .bold),
        .foregroundColor: bubble.isAlert ? NSColor.white : NSColor(calibratedWhite: 0.1, alpha: 1),
    ]
    let text = bubble.text as NSString
    let textSize = text.size(withAttributes: attributes)
    let bubbleWidth = textSize.width + 20
    let bubbleHeight = textSize.height + 10
    let originX = min(max(8, bubble.anchorX - bubbleWidth / 2), canvasSize.width - bubbleWidth - 8)
    let bubbleRect = NSRect(x: originX, y: bubble.anchorY, width: bubbleWidth, height: bubbleHeight)
    let fillColor = bubble.isAlert ? NSColor.systemRed : NSColor.white
    let tail = NSBezierPath()
    tail.move(to: NSPoint(x: bubble.anchorX - 6, y: bubble.anchorY + 1))
    tail.line(to: NSPoint(x: bubble.anchorX + 6, y: bubble.anchorY + 1))
    tail.line(to: NSPoint(x: bubble.anchorX, y: bubble.anchorY - 8))
    tail.close()
    fillColor.setFill()
    tail.fill()
    let bubblePath = NSBezierPath(roundedRect: bubbleRect, xRadius: 10, yRadius: 10)
    bubblePath.fill()
    NSColor(calibratedWhite: 0, alpha: 0.15).setStroke()
    bubblePath.lineWidth = 1
    bubblePath.stroke()
    text.draw(at: NSPoint(x: bubbleRect.minX + 10, y: bubbleRect.minY + 5), withAttributes: attributes)
}

func scene(at time: Double) -> (actors: [Actor], bubbles: [Bubble], laptopBadge: String?) {
    var actors: [Actor] = []
    var bubbles: [Bubble] = []
    let bubbleY: CGFloat = 112
    let intruderX = seatX + 10

    switch time {
    case ..<1.2:
        actors.append(Actor(emoji: "🧑‍💻", centerX: seatX, size: 58))
        if time > 0.3 {
            bubbles.append(Bubble(text: "Coffee break! ☕", anchorX: seatX, anchorY: bubbleY, isAlert: false))
        }
    case ..<2.2:
        let walkX = interpolate(seatX, offstageX, progress(time, from: 1.2, to: 2.2))
        actors.append(Actor(emoji: "🚶‍➡️", centerX: walkX, size: 58))
    case ..<3.0:
        let sneakX = interpolate(offstageX, intruderX, progress(time, from: 2.2, to: 3.0))
        actors.append(Actor(emoji: "🥷", centerX: sneakX, size: 56))
    case ..<3.9:
        actors.append(Actor(emoji: "🥷", centerX: intruderX, size: 56))
        bubbles.append(Bubble(text: "Let me open Slack… 😈", anchorX: intruderX, anchorY: bubbleY, isAlert: false))
    case ..<4.7:
        actors.append(Actor(emoji: "🥷", centerX: intruderX, size: 56))
        bubbles.append(Bubble(text: "👀 You're not the boss!", anchorX: laptopCenterX, anchorY: bubbleY, isAlert: false))
    case ..<5.4:
        actors.append(Actor(emoji: "😱", centerX: intruderX, size: 52))
        bubbles.append(Bubble(text: "Instant lock! Nice try ❌", anchorX: laptopCenterX, anchorY: bubbleY, isAlert: true))
    case ..<5.9:
        let runX = interpolate(intruderX, offstageX, progress(time, from: 5.4, to: 5.9))
        actors.append(Actor(emoji: "🏃‍➡️", centerX: runX, size: 56))
    case ..<6.6:
        let returnX = interpolate(offstageX, seatX, progress(time, from: 5.9, to: 6.6))
        actors.append(Actor(emoji: "🚶", centerX: returnX, size: 58))
        actors.append(Actor(emoji: "☕", centerX: returnX - 30, size: 22))
    default:
        actors.append(Actor(emoji: "😎", centerX: seatX, size: 56))
        bubbles.append(Bubble(text: "Welcome back, boss! 🔓", anchorX: seatX, anchorY: bubbleY, isAlert: false))
    }

    let laptopBadge: String?
    switch time {
    case 3.4..<4.7: laptopBadge = "💬"
    case 4.7..<6.6: laptopBadge = "🔒"
    default: laptopBadge = nil
    }
    return (actors, bubbles, laptopBadge)
}

func renderFrame(at time: Double) -> CGImage {
    let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: Int(canvasSize.width * pixelScale), pixelsHigh: Int(canvasSize.height * pixelScale),
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    bitmap.size = canvasSize
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)

    NSColor(calibratedRed: 0.90, green: 0.94, blue: 1.0, alpha: 1).setFill()
    NSRect(origin: .zero, size: canvasSize).fill()
    NSColor(calibratedRed: 0.80, green: 0.86, blue: 0.95, alpha: 1).setFill()
    NSRect(x: 0, y: 0, width: canvasSize.width, height: floorHeight).fill()
    NSColor(calibratedRed: 0.55, green: 0.38, blue: 0.24, alpha: 1).setFill()
    NSBezierPath(roundedRect: NSRect(x: 50, y: floorHeight + 4, width: 150, height: 8), xRadius: 3, yRadius: 3).fill()
    NSRect(x: 62, y: floorHeight - 6, width: 6, height: 12).fill()
    NSRect(x: 182, y: floorHeight - 6, width: 6, height: 12).fill()

    let frameScene = scene(at: time)
    drawEmoji("💻", centerX: laptopCenterX, baseY: floorHeight + 6, size: 54)
    if let laptopBadge = frameScene.laptopBadge {
        drawEmoji(laptopBadge, centerX: laptopCenterX + 2, baseY: floorHeight + 34, size: 24)
    }
    for actor in frameScene.actors {
        let isWalking = actor.emoji.contains("🚶") || actor.emoji.contains("🏃") || (actor.emoji == "🥷" && time < 3.0)
        let bounce = isWalking ? walkBounce(time) : 0
        drawEmoji(actor.emoji, centerX: actor.centerX, baseY: floorHeight - 4 + bounce, size: actor.size)
    }
    for bubble in frameScene.bubbles {
        drawBubble(bubble)
    }

    NSGraphicsContext.restoreGraphicsState()
    return bitmap.cgImage!
}

let outputURL = URL(fileURLWithPath: CommandLine.arguments[1])
let frameCount = Int(loopDuration * framesPerSecond)
let destination = CGImageDestinationCreateWithURL(outputURL as CFURL, UTType.gif.identifier as CFString, frameCount, nil)!
CGImageDestinationSetProperties(destination, [
    kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0],
] as CFDictionary)
let frameProperties = [
    kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 1 / framesPerSecond],
] as CFDictionary
for frameIndex in 0..<frameCount {
    CGImageDestinationAddImage(destination, renderFrame(at: Double(frameIndex) / framesPerSecond), frameProperties)
}
guard CGImageDestinationFinalize(destination) else {
    fatalError("could not write \(outputURL.path)")
}
print("wrote \(outputURL.path) (\(frameCount) frames)")

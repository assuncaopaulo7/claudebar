import AppKit
import SwiftUI

/// Pixel-art mascot (a little orange critter with slit eyes, side arms and four legs).
enum Mascot {
    static let orange = NSColor(red: 0.851, green: 0.467, blue: 0.341, alpha: 1) // #D97757
    static let eye = NSColor(red: 0.12, green: 0.10, blue: 0.09, alpha: 1)

    // X = body, E = eye, . = empty
    static let open: [String] = [
        ".XXXXXXXX.",
        ".XEXXXXEX.",
        ".XEXXXXEX.",
        "XXXXXXXXXX",
        "XXXXXXXXXX",
        ".XXXXXXXX.",
        ".X.X..X.X.",
        ".X.X..X.X.",
    ]
    static let blink: [String] = [
        ".XXXXXXXX.",
        ".XXXXXXXX.",
        ".XEXXXXEX.",
        "XXXXXXXXXX",
        "XXXXXXXXXX",
        ".XXXXXXXX.",
        ".X.X..X.X.",
        ".X.X..X.X.",
    ]
    // Arms raised: used when Claude is waiting for a permission answer
    static let alert: [String] = [
        "X.XXXXXX.X",
        "XXEXXXXEXX",
        ".XEXXXXEX.",
        ".XXXXXXXX.",
        ".XXXXXXXX.",
        ".XXXXXXXX.",
        ".X.X..X.X.",
        ".X.X..X.X.",
    ]

    /// Menu-bar sized image (pixel = 2pt → 20×16pt).
    static func image(_ grid: [String], pixel: CGFloat = 2, body: NSColor = orange) -> NSImage {
        let w = CGFloat(grid[0].count) * pixel, h = CGFloat(grid.count) * pixel
        let img = NSImage(size: NSSize(width: w, height: h), flipped: true) { _ in
            for (y, row) in grid.enumerated() {
                for (x, ch) in row.enumerated() {
                    let color: NSColor
                    switch ch {
                    case "X": color = body
                    case "E": color = eye
                    default: continue
                    }
                    color.setFill()
                    NSRect(x: CGFloat(x) * pixel, y: CGFloat(y) * pixel, width: pixel, height: pixel).fill()
                }
            }
            return true
        }
        img.isTemplate = false
        return img
    }
}

enum MascotMood { case idle, ask, done }

extension Mascot {
    // Waving one arm, then the other: Claude is asking for something.
    static let waveL: [String] = [
        "X.XXXXXX..",
        "XXEXXXXEX.",
        ".XEXXXXEXX",
        ".XXXXXXXXX",
        "XXXXXXXXX.",
        ".XXXXXXXX.",
        ".X.X..X.X.",
        ".X.X..X.X.",
    ]
    static let waveR: [String] = [
        "..XXXXXX.X",
        ".XEXXXXEXX",
        "XXEXXXXEX.",
        "XXXXXXXXX.",
        ".XXXXXXXXX",
        ".XXXXXXXX.",
        ".X.X..X.X.",
        ".X.X..X.X.",
    ]
    // Happy squint: Claude finished.
    static let happy: [String] = [
        "X.XXXXXX.X",
        "XXXXXXXXXX",
        ".XEEXXEEX.",
        ".XXXXXXXX.",
        ".XXXXXXXX.",
        ".XXXXXXXX.",
        ".X.X..X.X.",
        ".X.X..X.X.",
    ]
}

/// SwiftUI mascot. Idle: blinks now and then. Asking: waves one arm, then the other.
/// Done: two happy hops with arms up, then stays cheerful.
struct MascotView: View {
    var pixel: CGFloat = 4
    var alert: Bool = false
    var mood: MascotMood? = nil
    var tint: Color = Color(nsColor: Mascot.orange)
    @State private var blinking = false
    @State private var hop = false
    @State private var waveFrame = false

    var body: some View {
        let m = mood ?? (alert ? .ask : .idle)
        let grid: [String] = {
            switch m {
            case .idle: return blinking ? Mascot.blink : Mascot.open
            case .ask: return mood == nil ? Mascot.alert : (waveFrame ? Mascot.waveR : Mascot.waveL)
            case .done: return Mascot.happy
            }
        }()
        Canvas { ctx, _ in
            // one path per color, so neighbouring pixels don't show anti-aliased seams
            var body = Path(), eyes = Path()
            for (y, row) in grid.enumerated() {
                for (x, ch) in row.enumerated() where ch != "." {
                    let r = CGRect(x: CGFloat(x) * pixel, y: CGFloat(y) * pixel, width: pixel, height: pixel)
                    if ch == "E" { eyes.addRect(r) } else { body.addRect(r) }
                }
            }
            ctx.fill(body, with: .color(tint))
            ctx.fill(eyes, with: .color(Color(nsColor: Mascot.eye)))
        }
        .frame(width: CGFloat(grid[0].count) * pixel, height: CGFloat(grid.count) * pixel)
        .offset(y: hop ? -pixel : 0)
        .task(id: "\(alert)-\(String(describing: mood))") {
            let m = mood ?? (alert ? .ask : .idle)
            if m == .done {
                for _ in 0..<2 {
                    withAnimation(.easeOut(duration: 0.16)) { hop = true }
                    try? await Task.sleep(nanoseconds: 160_000_000)
                    withAnimation(.easeIn(duration: 0.16)) { hop = false }
                    try? await Task.sleep(nanoseconds: 200_000_000)
                }
                return
            }
            if m == .ask && mood != nil {
                hop = false
                while !Task.isCancelled {
                    waveFrame.toggle()
                    try? await Task.sleep(nanoseconds: 380_000_000)
                }
                return
            }
            while !Task.isCancelled {
                if m == .ask {
                    withAnimation(.easeOut(duration: 0.18)) { hop = true }
                    try? await Task.sleep(nanoseconds: 180_000_000)
                    withAnimation(.easeIn(duration: 0.18)) { hop = false }
                    try? await Task.sleep(nanoseconds: 420_000_000)
                } else {
                    hop = false
                    try? await Task.sleep(nanoseconds: UInt64.random(in: 2_500_000_000...5_000_000_000))
                    blinking = true
                    try? await Task.sleep(nanoseconds: 140_000_000)
                    blinking = false
                }
            }
        }
    }
}

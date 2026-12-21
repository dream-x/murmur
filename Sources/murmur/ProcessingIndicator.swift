import AppKit

/// Equal-sized template frames keep adjacent status items still and follow the menu bar tint.
@MainActor
final class ProcessingIndicator {
    private static let frames = (0..<16).map { frame(phase: Double($0) / 16) }
    private var ticker: Timer?
    private var index = 0

    static func percent(_ fraction: Double) -> String? {
        guard fraction.isFinite, fraction >= 0.01, fraction <= 1 else { return nil }
        return "\(Int(fraction * 100))%"
    }

    private static func frame(phase: Double) -> NSImage {
        let image = NSImage(size: NSSize(width: 42, height: 18), flipped: false) { _ in
            let bubble = NSImage(systemSymbolName: "text.bubble", accessibilityDescription: nil)
            bubble?.draw(in: NSRect(x: 0, y: 1, width: 18, height: 16))
            NSColor.black.setFill()
            for bar in 0..<5 {
                let angle = (phase - Double(bar) / 6) * 2 * Double.pi
                let height = (8 + 5 * cos(angle)).rounded()
                let rect = NSRect(x: 22 + 4 * CGFloat(bar), y: 9 - height / 2, width: 2, height: height)
                NSBezierPath(roundedRect: rect, xRadius: 1, yRadius: 1).fill()
            }
            return true
        }
        image.isTemplate = true
        return image
    }

    func display(on button: NSStatusBarButton, reducedMotion: Bool) {
        if reducedMotion { stop() }
        button.image = Self.frames[index]
        guard !reducedMotion, ticker == nil else { return }
        let timer = Timer(timeInterval: 0.08, repeats: true) { [weak self, weak button] timer in
            MainActor.assumeIsolated {
                guard let self, let button, self.ticker === timer else { timer.invalidate(); return }
                self.index = (self.index + 1) % Self.frames.count
                button.image = Self.frames[self.index]
            }
        }
        ticker = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func stop() {
        ticker?.invalidate()
        ticker = nil
        index = 0
    }
}

import AppKit
import MetalKit

enum Key {
    case escape, space, reseed, screenshot, hud, debug, modeToggle, focus
}

@MainActor
protocol InputHandler: AnyObject {
    func keyPressed(_ key: Key)
    func dragged(deltaX: Float, deltaY: Float)
    func scrolled(delta: Float, cursor: CGPoint?)
}

/// The Metal view plus the keyboard and mouse mapping from the readme.
/// The spec gives S and D two jobs each: fly (W A S D) and screenshot or
/// debug. A hold flies; a tap shorter than the hold threshold fires the
/// action. The renderer polls `axis(now:)` every frame, which is also where
/// the threshold is applied, so S and D start flying a fraction of a second
/// after the other keys do.
final class StarfieldView: MTKView {
    weak var input: InputHandler?

    /// Seconds a dual use key must be held before it counts as flight.
    static let holdThreshold = 0.25

    private struct Held {
        var since: TimeInterval
        var dualUse: Bool
    }

    private var held: [Character: Held] = [:]
    private(set) var boost = false
    private(set) var cursor: CGPoint?

    override var acceptsFirstResponder: Bool { true }

    /// The translation axis right now: x right, y up, z forward.
    func axis(now: TimeInterval) -> SIMD3<Double> {
        var axis = SIMD3<Double>(0, 0, 0)
        for (character, entry) in held {
            if entry.dualUse && now - entry.since < StarfieldView.holdThreshold { continue }
            switch character {
            case "w": axis.z += 1
            case "s": axis.z -= 1
            case "a": axis.x -= 1
            case "d": axis.x += 1
            case "q": axis.y -= 1
            case "e": axis.y += 1
            default: break
            }
        }
        return axis
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { input?.keyPressed(.escape); return }
        guard !event.isARepeat else { return }
        guard let character = event.charactersIgnoringModifiers?.lowercased().first else {
            super.keyDown(with: event)
            return
        }
        switch character {
        case "w", "a", "q", "e":
            held[character] = Held(since: event.timestamp, dualUse: false)
        case "s", "d":
            held[character] = Held(since: event.timestamp, dualUse: true)
        case " ": input?.keyPressed(.space)
        case "r": input?.keyPressed(.reseed)
        case "h": input?.keyPressed(.hud)
        case "m": input?.keyPressed(.modeToggle)
        case "f": input?.keyPressed(.focus)
        default: super.keyDown(with: event)
        }
    }

    override func keyUp(with event: NSEvent) {
        guard let character = event.charactersIgnoringModifiers?.lowercased().first else {
            super.keyUp(with: event)
            return
        }
        guard let entry = held.removeValue(forKey: character) else {
            super.keyUp(with: event)
            return
        }
        if entry.dualUse && event.timestamp - entry.since < StarfieldView.holdThreshold {
            input?.keyPressed(character == "s" ? .screenshot : .debug)
        }
    }

    override func flagsChanged(with event: NSEvent) {
        boost = event.modifierFlags.contains(.shift)
    }

    override func mouseDragged(with event: NSEvent) {
        input?.dragged(deltaX: Float(event.deltaX), deltaY: Float(event.deltaY))
    }

    override func mouseMoved(with event: NSEvent) {
        cursor = convert(event.locationInWindow, from: nil)
    }

    override func scrollWheel(with event: NSEvent) {
        let location = convert(event.locationInWindow, from: nil)
        cursor = location
        input?.scrolled(delta: Float(event.scrollingDeltaY), cursor: location)
    }
}

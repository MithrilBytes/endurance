import EnduranceKit
import Foundation
import Oracle

/// How the soak harness ends the run, so each quit path can be exercised.
enum QuitPath: String, Sendable {
    case direct
    case escape = "esc"
    case menu = "cmd-q"
}

enum Command: Equatable, Sendable {
    case interactive
    case still(path: String)
    case cubemap(directory: String)
    case bench
    case validate
    case version
    case constants
    case calibrate
    case freeze
}

struct UsageError: Error {
    let sentence: String
}

/// Parsed command line. Parsing is pure so it can be exercised without a GPU.
struct Options: Sendable {
    var command: Command = .interactive
    var preset: Preset = .standard
    var seedString = "andromeda"
    var mode: FieldMode = .web
    var cameraMode: CameraMode = .flight
    var fpsCap = 120
    var width = 3840
    var height = 2160
    var faceSize = 1024
    var at = SIMD3<Double>(0, 0, 0)
    /// Still framing: yaw and pitch in radians.
    var look: (yaw: Double, pitch: Double)?
    /// Still view scale in parsecs; past the cutoff the still is far field.
    var scale = 40.0
    /// Development harness: run the window for this many seconds, print a
    /// frame time summary and a screenshot path, then quit.
    var soakSeconds: Double?
    /// Development harness: three scripted zoom round trips between the
    /// clamps, judged against the zoom_soak golden.
    var zoomSoak = false
    var quitPath: QuitPath = .direct

    static let usage = """
    usage: endurance [--seed S] [--mode web|spiral|uniform] [--preset small|default|max] \
    [--camera flight|map] [--fps-cap 30|60|120] \
    [--still out.png --width W --height H [--at x,y,z] [--look yaw,pitch] [--scale S]] \
    [--cubemap out/ --face N --at x,y,z] [--soak seconds [--quit direct|esc|cmd-q]] [--zoom-soak] \
    | bench | validate | version | constants
    """

    static func parse(_ arguments: [String]) -> Result<Options, UsageError> {
        var options = Options()
        var index = 0

        func value(for flag: String) throws -> String {
            index += 1
            guard index < arguments.count else { throw UsageError(sentence: "\(flag) needs a value. \(usage)") }
            return arguments[index]
        }

        func integer(for flag: String) throws -> Int {
            let text = try value(for: flag)
            guard let number = Int(text), number > 0 else {
                throw UsageError(sentence: "\(flag) needs a positive integer, not \(text).")
            }
            return number
        }

        do {
            while index < arguments.count {
                let argument = arguments[index]
                switch argument {
                case "bench": options.command = .bench
                case "validate": options.command = .validate
                case "version": options.command = .version
                case "constants": options.command = .constants
                case "calibrate": options.command = .calibrate
                case "freeze": options.command = .freeze
                case "--seed": options.seedString = try value(for: argument)
                case "--mode":
                    let name = try value(for: argument)
                    guard let mode = FieldMode(rawValue: name) else {
                        throw UsageError(sentence: "unknown mode \(name); choose web, spiral or uniform.")
                    }
                    options.mode = mode
                case "--preset":
                    let name = try value(for: argument)
                    guard let preset = Preset(rawValue: name) else {
                        throw UsageError(sentence: "unknown preset \(name); choose small, default or max.")
                    }
                    options.preset = preset
                case "--camera":
                    let name = try value(for: argument)
                    guard let camera = CameraMode(rawValue: name) else {
                        throw UsageError(sentence: "unknown camera \(name); choose flight or map.")
                    }
                    options.cameraMode = camera
                case "--fps-cap":
                    let cap = try integer(for: argument)
                    guard [30, 60, 120].contains(cap) else {
                        throw UsageError(sentence: "fps cap must be 30, 60 or 120.")
                    }
                    options.fpsCap = cap
                case "--still": options.command = .still(path: try value(for: argument))
                case "--width": options.width = try integer(for: argument)
                case "--height": options.height = try integer(for: argument)
                case "--cubemap": options.command = .cubemap(directory: try value(for: argument))
                case "--face": options.faceSize = try integer(for: argument)
                case "--at":
                    let text = try value(for: argument)
                    let parts = text.split(separator: ",").compactMap { Double($0) }
                    guard parts.count == 3 else {
                        throw UsageError(sentence: "--at needs x,y,z in parsecs, not \(text).")
                    }
                    options.at = SIMD3(parts[0], parts[1], parts[2])
                case "--scale":
                    let text = try value(for: argument)
                    guard let scale = Double(text), scale > 0 else {
                        throw UsageError(sentence: "--scale needs a positive number of parsecs.")
                    }
                    options.scale = scale
                case "--look":
                    let text = try value(for: argument)
                    let parts = text.split(separator: ",").compactMap { Double($0) }
                    guard parts.count == 2 else {
                        throw UsageError(sentence: "--look needs yaw,pitch in radians, not \(text).")
                    }
                    options.look = (parts[0], parts[1])
                case "--soak":
                    let text = try value(for: argument)
                    guard let seconds = Double(text), seconds > 0 else {
                        throw UsageError(sentence: "soak needs a positive number of seconds.")
                    }
                    options.soakSeconds = seconds
                case "--zoom-soak": options.zoomSoak = true
                case "--quit":
                    let name = try value(for: argument)
                    guard let path = QuitPath(rawValue: name) else {
                        throw UsageError(sentence: "unknown quit path \(name); choose direct, esc or cmd-q.")
                    }
                    options.quitPath = path
                default:
                    throw UsageError(sentence: "unknown argument \(argument). \(usage)")
                }
                index += 1
            }
        } catch let error as UsageError {
            return .failure(error)
        } catch {
            return .failure(UsageError(sentence: usage))
        }
        return .success(options)
    }

    var configuration: Configuration {
        Configuration(preset: preset, seedString: seedString, mode: mode,
                      cameraMode: cameraMode, fpsCap: fpsCap)
    }
}

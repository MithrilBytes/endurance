import Metal
import Oracle

/// Owns the device, the queue and the compiled shader libraries. Shaders are
/// compiled from source by the runtime Metal compiler once per process and
/// kept in memory; nothing is written to disk.
@MainActor
public final class GpuContext {
    public let device: MTLDevice
    public let queue: MTLCommandQueue
    public let budget: MemoryBudget
    private var libraries: [String: MTLLibrary] = [:]

    public init() {
        guard let device = MTLCreateSystemDefaultDevice() else {
            Exit.operational("No Metal device is available on this machine.")
        }
        guard let queue = device.makeCommandQueue() else {
            Exit.operational("Metal could not create a command queue.")
        }
        self.device = device
        self.queue = queue
        self.budget = MemoryBudget(device: device)
        queue.label = "endurance"
    }

    /// Compile a translation unit. The star pass uses precise math so the
    /// radiometry the flux golden bars is not reassociated away.
    public func library(_ unit: String, preciseMath: Bool) -> MTLLibrary {
        if let cached = libraries[unit] { return cached }
        let options = MTLCompileOptions()
        options.languageVersion = .version3_1
        if #available(macOS 15.0, *) {
            options.mathMode = preciseMath ? .safe : .fast
        } else {
            options.setValue(!preciseMath, forKey: "fastMathEnabled")
        }
        let source = ShaderSource.assemble(unit)
        do {
            let library = try device.makeLibrary(source: source, options: options)
            library.label = unit
            libraries[unit] = library
            return library
        } catch {
            Exit.operational("Shader \(unit) failed to compile: \(error.localizedDescription)")
        }
    }

    public func function(_ unit: String, _ name: String, preciseMath: Bool) -> MTLFunction {
        guard let function = library(unit, preciseMath: preciseMath).makeFunction(name: name) else {
            Exit.operational("Shader \(unit) has no function named \(name).")
        }
        return function
    }

    public func renderPipeline(_ descriptor: MTLRenderPipelineDescriptor) -> MTLRenderPipelineState {
        do {
            return try device.makeRenderPipelineState(descriptor: descriptor)
        } catch {
            Exit.operational("Render pipeline \(descriptor.label ?? "unnamed") failed to build: \(error.localizedDescription)")
        }
    }

    /// A command buffer whose completion status is always checked. A failed
    /// buffer ends the program with one sentence; nothing is resubmitted.
    public func makeCommandBuffer(label: String) -> MTLCommandBuffer {
        guard let buffer = queue.makeCommandBuffer() else {
            Exit.operational("Metal could not create a command buffer.")
        }
        buffer.label = label
        buffer.addCompletedHandler { completed in
            if completed.status == .error {
                let reason = completed.error?.localizedDescription ?? "unknown error"
                Exit.operational("GPU command buffer \(label) failed: \(reason)")
            }
        }
        return buffer
    }

    public func makeBuffer(bytes: Int, label: String, shared: Bool = false) -> MTLBuffer {
        guard let buffer = device.makeBuffer(length: max(bytes, 16), options: shared ? .storageModeShared : .storageModePrivate) else {
            Exit.operational("Metal could not allocate \(formatBytes(UInt64(bytes))) for \(label).")
        }
        buffer.label = label
        return buffer
    }

    public func makeTexture(_ descriptor: MTLTextureDescriptor, label: String) -> MTLTexture {
        guard let texture = device.makeTexture(descriptor: descriptor) else {
            Exit.operational("Metal could not allocate the \(label) texture.")
        }
        texture.label = label
        return texture
    }
}

/// Memory is budgeted before it is allocated. The limit is the smaller of a
/// fraction of the device's recommended working set and an absolute cap;
/// configurations over budget are refused with exit code 2.
public struct MemoryBudget: Sendable {
    public let recommended: UInt64
    public let limit: UInt64

    public init(device: MTLDevice) {
        recommended = device.recommendedMaxWorkingSetSize
        let fraction = UInt64(Double(recommended) * StarConstants.memoryBudgetFraction.value)
        limit = min(fraction, UInt64(StarConstants.memoryBudgetCapBytes.value))
    }

    /// One sentence explaining the refusal, or nil when the request fits.
    public func refusal(bytes: UInt64, describing what: String) -> String? {
        guard bytes > limit else { return nil }
        let percent = Int(StarConstants.memoryBudgetFraction.value * 100)
        return "\(what) needs \(formatBytes(bytes)) but this machine's budget is \(formatBytes(limit)), \(percent) percent of its \(formatBytes(recommended)) working set capped at \(formatBytes(UInt64(StarConstants.memoryBudgetCapBytes.value)))."
    }
}

import Foundation
import Metal

public enum ShaderLibraryError: Error, LocalizedError {
    case missingResource(String)
    case compilationFailed(String, Error)
    case missingFunction(String)

    public var errorDescription: String? {
        switch self {
        case .missingResource(let name):
            return "Не найден ресурс шейдера Metal: \(name)"
        case .compilationFailed(let name, let error):
            return "Ошибка компиляции шейдера \(name): \(error.localizedDescription)"
        case .missingFunction(let name):
            return "Не найдена функция Metal: \(name)"
        }
    }
}

/// Runtime Metal shader compiler reading `.metal` sources from SwiftPM resources (`Bundle.module`).
/// Works identically with `swift run` (without Xcode.app) and inside Xcode iOS/iPadOS/macOS builds.
public final class ShaderLibrary: Sendable {
    public let paperLibrary: MTLLibrary
    public let dynamicsLibrary: MTLLibrary
    public let rendererLibrary: MTLLibrary

    public init(device: MTLDevice) throws {
        let headerSource = try Self.loadSource(named: "Types.metal", extension: "h")

        let paperSource = try Self.loadSource(named: "PaperGenerator", extension: "metal")
        self.paperLibrary = try Self.compile(
            device: device,
            name: "PaperGenerator.metal",
            source: headerSource + "\n" + paperSource
        )

        let dynamicsSource = try Self.loadSource(named: "FluidDynamics", extension: "metal")
        self.dynamicsLibrary = try Self.compile(
            device: device,
            name: "FluidDynamics.metal",
            source: headerSource + "\n" + dynamicsSource
        )

        let rendererSource = try Self.loadSource(named: "StudioRenderer", extension: "metal")
        self.rendererLibrary = try Self.compile(
            device: device,
            name: "StudioRenderer.metal",
            source: headerSource + "\n" + rendererSource
        )
    }

    public func makeComputePipeline(device: MTLDevice, library: MTLLibrary, functionName: String) throws -> MTLComputePipelineState {
        guard let fn = library.makeFunction(name: functionName) else {
            throw ShaderLibraryError.missingFunction(functionName)
        }
        return try device.makeComputePipelineState(function: fn)
    }

    private static func loadSource(named name: String, extension ext: String) throws -> String {
        guard let url = Bundle.module.url(forResource: name, withExtension: ext, subdirectory: "Shaders") else {
            throw ShaderLibraryError.missingResource("Shaders/\(name).\(ext)")
        }
        return try String(contentsOf: url, encoding: .utf8)
    }

    private static func compile(device: MTLDevice, name: String, source: String) throws -> MTLLibrary {
        let options = MTLCompileOptions()
        options.mathMode = .fast
        do {
            return try device.makeLibrary(source: source, options: options)
        } catch {
            throw ShaderLibraryError.compilationFailed(name, error)
        }
    }
}

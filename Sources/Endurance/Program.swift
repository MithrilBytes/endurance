import EnduranceKit
import Foundation
import Oracle

enum Program {
    static let version = "0.2.0"

    @MainActor
    static func run(_ options: Options) {
        switch options.command {
        case .version:
            Console.line("endurance \(version)")
        case .constants:
            FileHandle.standardOutput.write(Data(MetalHeader.render().utf8))
        case .calibrate:
            Dev.calibrate(options)
        case .freeze:
            Dev.freeze(options)
        case .interactive:
            Application.run(options)
        case .still(let path):
            Still.render(options, path: path)
        case .cubemap(let directory):
            CubemapCli.render(options, directory: directory)
        case .bench:
            Bench.run(options)
        case .validate:
            Validate.run(options)
        }
    }
}

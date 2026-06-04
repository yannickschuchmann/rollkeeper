import Foundation

/// Locates the bundled exiftool and invokes it via `/usr/bin/perl`, one invocation per batch.
public final class ExifToolRunner {

    public struct Result: Sendable {
        public let exitCode: Int32
        public let stdout: String
        public let stderr: String
        public var ok: Bool { exitCode == 0 }
    }

    public enum RunnerError: Error, LocalizedError {
        case exiftoolNotFound
        case launchFailed(String)

        public var errorDescription: String? {
            switch self {
            case .exiftoolNotFound:
                return "Bundled exiftool was not found in the app resources."
            case .launchFailed(let msg):
                return "Failed to launch exiftool: \(msg)"
            }
        }
    }

    public let perlPath: String
    public let exiftoolScriptPath: String

    /// - Parameters:
    ///   - perlPath: system perl (default `/usr/bin/perl`).
    ///   - exiftoolScriptPath: absolute path to the bundled `exiftool` Perl script.
    public init(perlPath: String = "/usr/bin/perl", exiftoolScriptPath: String) {
        self.perlPath = perlPath
        self.exiftoolScriptPath = exiftoolScriptPath
    }

    /// Convenience: resolve the bundled exiftool from a Bundle (Resources/exiftool/exiftool).
    public static func bundled(in bundle: Bundle, perlPath: String = "/usr/bin/perl") -> ExifToolRunner? {
        guard let url = bundle.url(forResource: "exiftool", withExtension: nil, subdirectory: "exiftool") else {
            return nil
        }
        return ExifToolRunner(perlPath: perlPath, exiftoolScriptPath: url.path)
    }

    /// Run exiftool synchronously with the given args. Blocks the calling thread —
    /// callers must invoke off the main thread.
    public func run(_ args: [String]) throws -> Result {
        guard FileManager.default.fileExists(atPath: exiftoolScriptPath) else {
            throw RunnerError.exiftoolNotFound
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: perlPath)
        process.arguments = [exiftoolScriptPath] + args

        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe

        do {
            try process.run()
        } catch {
            throw RunnerError.launchFailed(error.localizedDescription)
        }

        let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        return Result(
            exitCode: process.terminationStatus,
            stdout: String(data: outData, encoding: .utf8) ?? "",
            stderr: String(data: errData, encoding: .utf8) ?? ""
        )
    }
}

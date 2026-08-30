import Foundation

/// Every failure leaves through here: one plain sentence on stderr and a
/// nonzero exit code. 2 is an operational error, 64 is a usage error.
public enum Exit {
    public static func fail(_ sentence: String, code: Int32) -> Never {
        FileHandle.standardError.write(Data((sentence + "\n").utf8))
        exit(code)
    }

    public static func operational(_ sentence: String) -> Never {
        fail(sentence, code: 2)
    }

    public static func usage(_ sentence: String) -> Never {
        fail(sentence, code: 64)
    }
}

/// Stdout that flushes immediately, so progress lines show up in a pipe.
public enum Console {
    public static func line(_ text: String) {
        FileHandle.standardOutput.write(Data((text + "\n").utf8))
    }
}

public func formatBytes(_ bytes: UInt64) -> String {
    let value = Double(bytes)
    if value >= 1e9 { return String(format: "%.1f GB", value / 1e9) }
    if value >= 1e6 { return String(format: "%.0f MB", value / 1e6) }
    if value >= 1e3 { return String(format: "%.0f kB", value / 1e3) }
    return "\(bytes) bytes"
}

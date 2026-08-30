/// Renders the Metal header that mirrors `StarConstants`. The checked in
/// copy at Sources/EnduranceKit/Shaders/StarConstants.h must equal this
/// output; a style test enforces it and `make constants` regenerates it.
public enum MetalHeader {
    public static let path = "Sources/EnduranceKit/Shaders/StarConstants.h"

    public static func render(_ entries: [any ConstantEntry] = StarConstants.all) -> String {
        var out = """
        // Generated from Sources/Oracle/StarConstants.swift. Do not edit by hand.
        // Regenerate with: make constants
        #ifndef ENDURANCE_STAR_CONSTANTS_H
        #define ENDURANCE_STAR_CONSTANTS_H


        """
        for entry in entries {
            if !entry.note.isEmpty {
                out += "// \(entry.note)\n"
            }
            out += "// Status: \(entry.status.rawValue). Source: \(entry.source)\n"
            out += "#define \(entry.symbol) (\(entry.metalLiteral))\n\n"
        }
        out += "#endif\n"
        return out
    }
}

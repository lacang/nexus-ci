import Foundation

/// Preserve explicit recognition segment boundaries and render Chinese
/// naturally. Only insert a separating space between adjacent ASCII words.
struct NexusDictationToken:Equatable {let text:String;let start:TimeInterval;let duration:TimeInterval}
enum NexusDictationTranscript {
    static func join(_ parts:[String])->String {
        var result=""
        for raw in parts {
            let part=raw.trimmingCharacters(in:.whitespacesAndNewlines)
            guard !part.isEmpty else{continue}
            if let a=result.last,let b=part.first,
               a.isASCII && b.isASCII && (a.isLetter || a.isNumber) && (b.isLetter || b.isNumber) {result += " "}
            result += part
        }
        return result
    }
}

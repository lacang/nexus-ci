import Foundation

/// A visible draft is not an execution receipt. The server may replace or correct it at done.
enum NexusFinalReplyText {
    static func resolve(structured:String?,plain:String?,streamed:String)->String {
        for candidate in [structured,plain,Optional(streamed)] {
            if let value=candidate,!value.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty {return value}
        }
        return ""
    }
}

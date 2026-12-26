import Foundation

/// Compares observed numeric release identities. Unknown build is never
/// treated as latest when the marketing version is the same.
public enum NexusReleaseComparison: Equatable {
    case newer, same, older, unknown

    private static func components(_ value: String?) -> [String]? {
        guard let value, !value.isEmpty, value.count <= 64 else { return nil }
        let pieces = value.components(separatedBy: ".")
        guard !pieces.isEmpty, pieces.count <= 4 else { return nil }
        var result: [String] = []
        for piece in pieces {
            guard !piece.isEmpty, piece.unicodeScalars.allSatisfy({ (48...57).contains(Int($0.value)) }) else { return nil }
            let trimmed = String(piece.drop(while: { $0 == "0" }))
            result.append(trimmed.isEmpty ? "0" : trimmed)
        }
        return result
    }

    private static func numericOrder(_ a: [String], _ b: [String]) -> ComparisonResult {
        let count = max(a.count, b.count)
        for i in 0..<count {
            let left = i < a.count ? a[i] : "0"
            let right = i < b.count ? b[i] : "0"
            if left == right { continue }
            if left.count != right.count { return left.count < right.count ? .orderedAscending : .orderedDescending }
            return left < right ? .orderedAscending : .orderedDescending
        }
        return .orderedSame
    }

    public static func compare(installedVersion: String?, installedBuild: String?, offeredVersion: String?, offeredBuild: String?) -> Self {
        guard let local = components(installedVersion), let remote = components(offeredVersion) else { return .unknown }
        switch numericOrder(remote, local) {
        case .orderedDescending: return .newer
        case .orderedAscending: return .older
        case .orderedSame:
            guard let localBuild = components(installedBuild), let remoteBuild = components(offeredBuild) else { return .unknown }
            switch numericOrder(remoteBuild, localBuild) {
            case .orderedDescending: return .newer
            case .orderedAscending: return .older
            case .orderedSame: return .same
            @unknown default: return .unknown
            }
        @unknown default: return .unknown
        }
    }
}

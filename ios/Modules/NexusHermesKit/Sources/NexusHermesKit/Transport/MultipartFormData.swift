import Foundation

/// `multipart/form-data` 构造器（Foundation-only，无第三方依赖）。
public struct MultipartFormData: Sendable {
    public let boundary: String
    private var body = Data()

    public init(boundary: String = "NexusHermesKit-\(UUID().uuidString)") {
        self.boundary = boundary
    }

    public mutating func addField(name: String, value: String) {
        append("--\(boundary)\r\n")
        append("Content-Disposition: form-data; name=\"\(Self.sanitizeHeaderValue(name))\"\r\n\r\n")
        append(value)
        append("\r\n")
    }

    public mutating func addFile(name: String, fileName: String, mimeType: String, data: Data) {
        append("--\(boundary)\r\n")
        append("Content-Disposition: form-data; name=\"\(Self.sanitizeHeaderValue(name))\"; filename=\"\(Self.sanitizeFileName(fileName))\"\r\n")
        append("Content-Type: \(Self.sanitizeHeaderValue(mimeType))\r\n\r\n")
        body.append(data)
        append("\r\n")
    }

    /// 返回 (Content-Type, body)。
    public func finalized() -> (contentType: String, body: Data) {
        var output = body
        output.append(Data("--\(boundary)--\r\n".utf8))
        return ("multipart/form-data; boundary=\(boundary)", output)
    }

    private mutating func append(_ string: String) {
        body.append(Data(string.utf8))
    }

    public static func sanitizeFileName(_ name: String) -> String {
        let stripped = name
            .replacingOccurrences(of: "\"", with: "'")
            .replacingOccurrences(of: "\r", with: "")
            .replacingOccurrences(of: "\n", with: "")
        return stripped.isEmpty ? "file" : stripped
    }

    private static func sanitizeHeaderValue(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\r", with: "")
            .replacingOccurrences(of: "\n", with: "")
            .replacingOccurrences(of: "\"", with: "'")
    }
}

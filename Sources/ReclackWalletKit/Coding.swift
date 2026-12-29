import Foundation

extension JSONDecoder {
    /// Reclack speaks snake_case and RFC 3339, sometimes with fractional
    /// seconds and sometimes without, so both are accepted rather than one
    /// being declared correct.
    static let reclack: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        decoder.dateDecodingStrategy = .custom { decoder in
            let text = try decoder.singleValueContainer().decode(String.self)
            if let date = try? Date(text, strategy: Date.ISO8601FormatStyle.withFraction) { return date }
            if let date = try? Date(text, strategy: Date.ISO8601FormatStyle.plain) { return date }
            throw DecodingError.dataCorrupted(
                .init(codingPath: decoder.codingPath, debugDescription: "not a timestamp: \(text)")
            )
        }
        return decoder
    }()
}

extension JSONEncoder {
    static let reclack: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(date.formatted(Date.ISO8601FormatStyle.withFraction))
        }
        return encoder
    }()
}

/// Format styles rather than ISO8601DateFormatter: a formatter is a class and
/// not Sendable, so one held in a static would not compile under Swift 6.
extension Date.ISO8601FormatStyle {
    static let withFraction = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
    static let plain = Date.ISO8601FormatStyle()
}

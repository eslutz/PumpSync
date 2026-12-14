import Foundation

/// Fresh codecs keep configuration local to one operation. Native value-format
/// styles can be shared safely; no mutable date formatter crosses an executor.
enum JSONCodec {
  static var encoder: JSONEncoder {
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    return encoder
  }

  static var decoder: JSONDecoder {
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .custom { decoder in
      let container = try decoder.singleValueContainer()
      let value = try container.decode(String.self)
      guard let date = parseDate(value) else {
        throw DecodingError.dataCorruptedError(in: container, debugDescription: "Invalid ISO-8601 date.")
      }
      return date
    }
    return decoder
  }

  private static let wholeDate = Date.ISO8601FormatStyle()

  /// ISO8601FormatStyle accepts some impossible times by rolling them into
  /// another day. Round-trip the wall clock before applying a numeric offset.
  static func wholeSeconds(_ base: String, offset: Substring) -> Date? {
    let utc = base + "Z"
    guard let wall = try? wholeDate.parse(utc), wholeDate.format(wall) == utc else { return nil }
    if offset.isEmpty || offset == "Z" { return wall }
    guard offset.wholeMatch(of: /[+-](?:[01][0-9]|2[0-3]):?[0-5][0-9]/) != nil else { return nil }
    return try? wholeDate.parse(base + offset)
  }

  static func parseDate(_ value: String) -> Date? {
    // Require a complete timestamp. A valid prefix does not make arbitrary
    // trailing text safe to retain in diagnostics.
    guard let parts = value.wholeMatch(of: /([0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2})(?:\.([0-9]+))?(Z|[+-][0-9]{2}:?[0-9]{2})/),
          let date = wholeSeconds(String(parts.1), offset: parts.3) else { return nil }
    // Preserve the wire decoder's millisecond truncation, including before 1970.
    guard let fraction = parts.2 else { return date }
    let milliseconds = Int((fraction.prefix(3) + "00").prefix(3)) ?? 0
    return Date(timeIntervalSince1970: date.timeIntervalSince1970 + Double(milliseconds) / 1_000)
  }
}

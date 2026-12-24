import Foundation

// All offsets in a cursor refer to the original file, including nested chunks.
struct MediaCursor {
  let bytes: Data
  var position: Int
  let end: Int
  var remaining: Int { end - position }

  init(_ data: Data) {
    bytes = data
    position = data.startIndex
    end = data.endIndex
  }

  mutating func take(_ size: Int) throws -> Data {
    try requireMedia(size >= 0 && size <= remaining)
    defer { position += size }
    return bytes[position..<(position + size)]
  }

  mutating func number(_ width: Int, little: Bool = false) throws -> Int {
    let field = try take(width)
    var n = 0
    for i in 0..<width {
      try requireMedia(n <= Int.max >> 8)
      n = n << 8 | Int(field[field.startIndex + (little ? width - i - 1 : i)])
    }
    return n
  }

  mutating func code(_ size: Int = 4) throws -> String {
    guard let s = String(data: try take(size), encoding: .isoLatin1) else { throw mediaFailure }
    return s
  }

  mutating func rest() throws -> Data { try take(remaining) }
}

var mediaFailure: JuroError {
  .writeFailed(
    "Juro couldn’t safely interpret this file’s metadata. The original was left untouched.")
}

func requireMedia(_ valid: Bool) throws {
  if !valid { throw mediaFailure }
}

func integerBytes(_ n: Int, _ width: Int, little: Bool = false) -> Data {
  Data((0..<width).map { UInt8(truncatingIfNeeded: n >> (8 * (little ? $0 : width - 1 - $0))) })
}

func textBytes(_ value: String) -> Data { Data(value.utf8) }
func pictureType(_ name: String) -> Int {
  switch name {
  case "Front Cover": 3
  case "Back Cover": 4
  case "Artist": 8
  case "Booklet": 5
  case "Media": 6
  case "Band Logo": 19
  case "Illustration": 18
  case "File Icon": 1
  default: 0
  }
}
func pictureName(_ n: Int) -> String {
  [
    3: "Front Cover", 4: "Back Cover", 5: "Booklet", 6: "Media", 19: "Band Logo",
    18: "Illustration", 1: "File Icon", 8: "Artist",
  ][n] ?? "Other"
}

public struct MediaMetadata: Sendable {
  public internal(set) var fields: [TagField: String] = [:]
  public internal(set) var custom: [String: String] = [:]
  public internal(set) var pictures: [Data] = []
  public internal(set) var types: [String] = []
  public internal(set) var duration: Double = 0
  public internal(set) var details: [String: String] = [:]

  mutating func read(_ key: String, _ value: String) throws {
    let name = key.lowercased()
    let aliases: [String: TagField] = [
      "tracknumber": .track, "discnumber": .disc,
      "totaltracks": .trackTotal, "totaldiscs": .discTotal, "album artist": .albumArtist,
    ]
    if let f = aliases[name]
      ?? TagField.allCases.first(where: {
        [$0.tagKey, $0.rawValue].contains { $0.lowercased() == name }
      })
    {
      try requireMedia(fields[f] == nil)
      set(f, value)
    } else {
      try requireMedia(custom[key] == nil)
      custom[key] = value
    }
  }

  mutating func set(_ field: TagField, _ value: String) {
    if field == .track || field == .disc, let slash = value.firstIndex(of: "/") {
      fields[field] = String(value[..<slash])
      fields[field == .track ? .trackTotal : .discTotal] = String(
        value[value.index(after: slash)...])
    } else {
      fields[field] = value
    }
  }

  mutating func image(_ data: Data, _ type: Int) {
    pictures.append(Data(data))
    types.append(pictureName(type))
  }

  mutating func audio(_ codec: String, _ rate: Int, _ channels: Int, _ samples: Int) {
    details["Codec"] = codec
    details["Channels"] = String(channels)
    if rate > 0 {
      duration = Double(samples) / Double(rate)
      details["Sample Rate"] = "\(Double(rate) / 1000) kHz"
    }
  }
}

extension TagEdit {
  func artKind(_ i: Int) -> Int {
    artworkTypes.indices.contains(i) ? pictureType(artworkTypes[i]) : (i == 0 ? 3 : 0)
  }

  func entries() -> [(String, String)] {
    TagField.allCases.compactMap { field in tags[field].map { (field.tagKey, $0) } }
      + customTags.sorted { $0.key < $1.key }.map { ($0.key, $0.value) }
  }
}

// Keep large audio/video ranges as slices. Only tag blocks are reserialized.
struct JuroMedia {
  var tags = MediaMetadata()
  var output: [Data] = []
  let request: TagEdit?

  init(_ bytes: Data, ext: String, writing: TagEdit? = nil) throws {
    request = writing
    tags.details["Format"] = ext.uppercased()
    if let writing {
      try requireMedia(
        writing.entries().allSatisfy {
          (!$0.0.isEmpty || $0.1.isEmpty) && !$0.0.contains("\0") && !$0.1.contains("\0")
        })
      try requireMedia(writing.artworks.allSatisfy { !$0.isEmpty && $0.count <= 64 << 20 })
    }
    switch ext {
    case "m4a", "m4b", "mp4": try movie(bytes)
    case "mp3", "aac": try elementary(bytes, aac: ext == "aac")
    case "wav", "aif", "aiff": try chunks(bytes, wave: ext == "wav")
    case "flac": try flac(bytes)
    case "ogg", "oga": try ogg(bytes)
    case "ape": try ape(bytes)
    default: throw mediaFailure
    }
  }
}

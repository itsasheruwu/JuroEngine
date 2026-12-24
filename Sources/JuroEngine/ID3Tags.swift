import Foundation

// Keep ID3v2.2 files in their original dialect, including unrecognized frames.
private let legacyFrames = [
  "TT2": "TIT2", "TP1": "TPE1", "TP2": "TPE2", "TAL": "TALB", "TYE": "TDRC",
  "TCO": "TCON", "TRK": "TRCK", "TPA": "TPOS", "TCM": "TCOM", "TPB": "TPUB",
  "TT1": "TIT1", "TCR": "TCOP", "TBP": "TBPM", "COM": "COMM", "ULT": "USLT",
  "TOA": "TOPE", "TXT": "TEXT", "TOL": "TOLY", "TOT": "TOAL", "TP3": "TPE3",
  "TP4": "TPE4", "TEN": "TENC", "TSS": "TSSE", "TRC": "TSRC", "TKE": "TKEY",
  "TLA": "TLAN", "TT3": "TIT3", "TST": "TSOT", "TSA": "TSOA", "TSP": "TSOP",
  "TSC": "TSOC", "TS2": "TSO2", "TCP": "TCMP", "TXX": "TXXX", "PIC": "APIC",
]

private let frames: [String: TagField] = [
  "TIT2": .title, "TPE1": .artist, "TPE2": .albumArtist, "TALB": .album, "TDRC": .year,
  "TCON": .genre,
  "TRCK": .track, "TPOS": .disc, "TCOM": .composer, "TPUB": .publisher, "TIT1": .grouping,
  "TCOP": .copyright, "TBPM": .bpm, "COMM": .comments, "USLT": .lyrics, "TOPE": .originalArtist,
  "TEXT": .lyricist, "TOLY": .originalLyricist, "TOAL": .originalAlbum, "TPE3": .conductor,
  "TPE4": .remixer, "TENC": .encodedBy, "TSSE": .encoder, "TSRC": .isrc, "TKEY": .initialKey,
  "TLAN": .language, "TIT3": .subtitle, "TSOT": .sortTitle, "TSOA": .sortAlbum, "TSOP": .sortArtist,
  "TSOC": .sortComposer, "TSO2": .sortAlbumArtist, "TCMP": .compilation, "TMOO": .mood,
]
private let infoFields: [String: TagField] = [
  "INAM": .title, "IART": .artist, "IPRD": .album,
  "ICMT": .comments, "ICRD": .year, "IGNR": .genre, "ICOP": .copyright, "ISFT": .encoder,
  "ITRK": .track,
]
private let aiffFields: [String: TagField] = [
  "NAME": .title, "AUTH": .artist, "(c) ": .copyright, "ANNO": .comments,
]

private func syncSize(_ n: Int) throws -> Data {
  try requireMedia(n < 1 << 28)
  return Data([21, 14, 7, 0].map { UInt8(n >> $0 & 127) })
}

extension MediaCursor {
  fileprivate mutating func syncNumber() throws -> Int {
    let b = try take(4)
    try requireMedia(b.allSatisfy { $0 < 128 })
    return b.reduce(0) { ($0 << 7) | Int($1) }
  }

  fileprivate mutating func string(_ encoding: Int, terminated: Bool = false) throws -> String {
    let start = position
    let width = (encoding == 1 || encoding == 2) ? 2 : 1
    if terminated {
      while try number(width) != 0 {}
    } else {
      position = end
    }
    let data = bytes[start..<(position - (terminated ? width : 0))]
    let encodings: [String.Encoding] = [.isoLatin1, .utf16, .utf16BigEndian, .utf8]
    guard encodings.indices.contains(encoding),
      let value = String(data: data, encoding: encodings[encoding])
    else { throw mediaFailure }
    return value.trimmingCharacters(in: CharacterSet(charactersIn: "\0"))
  }
}

extension JuroMedia {
  mutating func elementary(_ bytes: Data, aac: Bool) throws {
    var cursor = MediaCursor(bytes)
    let tag = try id3(&cursor)
    var end = cursor.end
    if !aac, cursor.remaining >= 128, bytes.suffix(128).prefix(3) == textBytes("TAG") {
      end -= 128
      var legacy = MediaCursor(bytes.suffix(125))
      for (field, n) in [
        (TagField.title, 30), (.artist, 30), (.album, 30), (.year, 4), (.comments, 30),
      ] {
        let part = try legacy.take(n).prefix { $0 != 0 }
        if tags.fields[field] == nil {
          tags.fields[field] = String(data: part, encoding: .isoLatin1)?.trimmingCharacters(
            in: .whitespaces)
        }
      }
    }
    let payload = bytes[cursor.position..<end]
    try requireMedia(payload.count > 4 && payload.first == 255)
    let b = payload[payload.startIndex + 1]
    try requireMedia(aac ? (b & 0xf6 == 0xf0) : (b & 0xe0 == 0xe0 && b & 6 != 0))
    if request != nil { output = [tag, payload] }
  }

  private mutating func id3(_ cursor: inout MediaCursor) throws -> Data {
    var version = 4
    var preserved = Data()
    if cursor.bytes[cursor.position...].starts(with: textBytes("ID3")) {
      _ = try cursor.take(3)
      version = try cursor.number(1)
      _ = try cursor.take(1)
      let flags = try cursor.number(1)
      try requireMedia((2...4).contains(version) && flags == 0)
      let size = try cursor.syncNumber()
      var c = MediaCursor(try cursor.take(size))
      while c.remaining > 0 {
        let start = c.position
        if c.bytes[start] == 0 {
          try requireMedia(c.bytes[start...].allSatisfy { $0 == 0 })
          break
        }
        let code = try c.code(version == 2 ? 3 : 4)
        let name = version == 2 ? legacyFrames[code] ?? code : code
        let length = try version == 4 ? c.syncNumber() : c.number(version == 2 ? 3 : 4)
        let frameFlags = try version == 2 ? 0 : c.number(2)
        var body = MediaCursor(try c.take(length))
        let field = name == "TYER" ? .year : frames[name]
        guard field != nil || name == "TXXX" || name == "APIC" else {
          preserved.append(c.bytes[start..<c.position])
          continue
        }
        try requireMedia(frameFlags == 0)
        let encoding = try body.number(1)
        if name == "APIC" {
          if version == 2 { _ = try body.take(3) } else { _ = try body.string(0, terminated: true) }
          let kind = try body.number(1)
          _ = try body.string(encoding, terminated: true)
          tags.image(try body.rest(), kind)
        } else if name == "TXXX" {
          let key = try body.string(encoding, terminated: true)
          try tags.read(key, try body.string(encoding))
        } else if let field {
          if name == "COMM" || name == "USLT" {
            _ = try body.take(3)
            let label = try body.string(encoding, terminated: true)
            if !label.isEmpty || tags.fields[field] != nil {
              preserved.append(c.bytes[start..<c.position])
              continue
            }
          }
          tags.set(field, try body.string(encoding))
        }
      }
    }
    guard let r = request else { return Data() }
    var encoded = Data()
    let marker = Data([version == 4 ? 3 : 1])
    let zero = Data(repeating: 0, count: version == 4 ? 1 : 2)
    func string(_ s: String) -> Data {
      version == 4
        ? textBytes(s) : Data([255, 254]) + (s.data(using: .utf16LittleEndian) ?? Data())
    }
    func frame(_ name: String, _ data: Data) throws {
      if version == 2 {
        guard let id = legacyFrames.first(where: { $0.value == name })?.key, data.count < 1 << 24
        else {
          throw mediaFailure
        }
        encoded.append(textBytes(id))
        encoded.append(integerBytes(data.count, 3))
        encoded.append(data)
        return
      }
      encoded.append(textBytes(name))
      encoded.append(try version == 4 ? syncSize(data.count) : integerBytes(data.count, 4))
      encoded.append(Data([0, 0]))
      encoded.append(data)
    }
    func custom(_ key: String, _ value: String) throws {
      try frame("TXXX", marker + string(key) + zero + string(value))
    }
    for field in TagField.allCases {
      guard var value = r.tags[field], !value.isEmpty else { continue }
      if field == .trackTotal && !(r.tags[.track] ?? "").isEmpty { continue }
      if field == .discTotal && !(r.tags[.disc] ?? "").isEmpty { continue }
      if field == .disc || field == .track,
        let total = r.tags[field == .track ? .trackTotal : .discTotal], !total.isEmpty
      {
        value += "/" + total
      }
      if var name = frames.first(where: { $0.value == field })?.key,
        version != 2 || legacyFrames.values.contains(name)
      {
        if version == 3 && name == "TDRC" { name = "TYER" }
        let prefix = (name == "COMM" || name == "USLT") ? textBytes("eng") + zero : Data()
        try frame(name, marker + prefix + string(value))
      } else {
        try custom(field.tagKey, value)
      }
    }
    for (key, value) in r.customTags where !value.isEmpty { try custom(key, value) }
    for (i, image) in r.artworks.enumerated() {
      var body = Data([0])
      if version == 2 {
        body.append(textBytes(image.first == 137 ? "PNG" : "JPG"))
      } else {
        body.append(textBytes(image.first == 137 ? "image/png\0" : "image/jpeg\0"))
      }
      body.append(UInt8(r.artKind(i)))
      body.append(0)
      body.append(image)
      try frame("APIC", body)
    }
    encoded.append(preserved)
    return try textBytes("ID3") + Data([UInt8(version), 0, 0]) + syncSize(encoded.count) + encoded
  }

  mutating func chunks(_ bytes: Data, wave: Bool) throws {
    var c = MediaCursor(bytes)
    let signature = try c.code()
    let size = try c.number(4, little: wave)
    let format = try c.code()
    try requireMedia(
      size == bytes.count - 8
        && (wave
          ? signature == "RIFF" && format == "WAVE"
          : signature == "FORM" && ["AIFF", "AIFC"].contains(format))
    )
    let map = wave ? infoFields : aiffFields
    var audio = false
    var other = Data()
    var tag: Data?
    func chunk(_ key: String, _ data: Data) -> Data {
      textBytes(key) + integerBytes(data.count, 4, little: wave) + data
        + Data(repeating: 0, count: data.count % 2)
    }
    while c.remaining > 0 {
      let start = c.position
      let key = try c.code()
      let length = try c.number(4, little: wave)
      var body = MediaCursor(try c.take(length))
      _ = try c.take(length % 2)
      if key.uppercased() == "ID3 " {
        try requireMedia(tag == nil)
        tag = try id3(&body)
        try requireMedia(body.remaining == 0)
      } else if wave && key == "LIST" && body.bytes.starts(with: textBytes("INFO")) {
        _ = try body.take(4)
        while body.remaining > 0 {
          let i = body.position
          let k = try body.code()
          let n = try body.number(4, little: true)
          let value = try body.take(n)
          _ = try body.take(n % 2)
          if let f = map[k] { readChunk(f, value) } else { other.append(bytes[i..<body.position]) }
        }
      } else if !wave, let f = map[key] {
        readChunk(f, body.bytes)
      } else {
        if key == (wave ? "data" : "SSND") && length > 0 { audio = true }
        output.append(bytes[start..<c.position])
      }
    }
    try requireMedia(audio)
    guard let request else { return }
    for (key, field) in map {
      if let s = request.tags[field], !s.isEmpty {
        other.append(chunk(key, textBytes(s) + (wave ? Data([0]) : Data())))
      }
    }
    if !other.isEmpty { output.append(wave ? chunk("LIST", textBytes("INFO") + other) : other) }
    var empty = MediaCursor(Data())
    let data = try tag ?? id3(&empty)
    output.append(chunk(wave ? "id3 " : "ID3 ", data))
    let total = output.reduce(4) { $0 + $1.count }
    try requireMedia(total <= Int(UInt32.max))
    output.insert(
      textBytes(signature) + integerBytes(total, 4, little: wave) + textBytes(format), at: 0)
  }

  private mutating func readChunk(_ field: TagField, _ bytes: Data) {
    let raw = bytes.prefix { $0 != 0 }
    if tags.fields[field] == nil {
      tags.fields[field] =
        String(data: raw, encoding: .utf8) ?? String(data: raw, encoding: .isoLatin1)
    }
  }
}

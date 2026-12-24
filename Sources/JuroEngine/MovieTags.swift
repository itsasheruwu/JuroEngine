import Foundation

private struct Box {
  let name: String
  let raw: Data
  let body: Data
}

private func boxes(_ data: Data) throws -> [Box] {
  var c = MediaCursor(data)
  var result: [Box] = []
  while c.remaining > 0 {
    let start = c.position
    var size = try c.number(4)
    let type = try c.code()
    if size == 1 { size = try c.number(8) }
    // An open-ended atom cannot safely be followed by an appended moov.
    try requireMedia(size >= c.position - start && result.count < 100_000)
    let body = try c.take(size - (c.position - start))
    result.append(Box(name: type, raw: data[start..<c.position], body: body))
  }
  return result
}

private func box(_ name: String, _ payload: Data) throws -> Data {
  guard let code = name.data(using: .isoLatin1), code.count == 4,
    payload.count < Int(UInt32.max) - 8
  else { throw mediaFailure }
  return integerBytes(payload.count + 8, 4) + code + payload
}

private let movieFields: [String: TagField] = [
  "©nam": .title, "©ART": .artist, "aART": .albumArtist, "©alb": .album, "©day": .year,
  "©gen": .genre, "©wrt": .composer, "©grp": .grouping, "cprt": .copyright, "©cmt": .comments,
  "©lyr": .lyrics, "©too": .encoder, "desc": .description, "tvsh": .tvShow, "tven": .tvEpisodeID,
  "tvnn": .tvNetwork, "sonm": .sortTitle, "soal": .sortAlbum, "soaa": .sortAlbumArtist,
  "soar": .sortArtist, "soco": .sortComposer, "tmpo": .bpm, "rtng": .rating, "cpil": .compilation,
  "pcst": .podcast,
  "tvsn": .tvSeason, "tves": .tvEpisode,
]
private let widths = [
  "tmpo": 2, "rtng": 1, "stik": 1, "pcst": 1, "pgap": 1, "cpil": 1, "cnID": 4,
  "atID": 4, "plID": 8, "geID": 4, "sfID": 4, "tvsn": 4, "tves": 4,
]
private let appleStrings = ["purd", "apID", "xid "]

extension JuroMedia {
  mutating func movie(_ bytes: Data) throws {
    let top = try boxes(bytes)
    guard let moov = top.first(where: { $0.name == "moov" }),
      top.filter({ $0.name == "moov" }).count == 1,
      top.contains(where: { $0.name == "mdat" && !$0.body.isEmpty }),
      !top.contains(where: { $0.name == "pssh" })
    else { throw mediaFailure }
    let children = try boxes(moov.body)
    try requireMedia(children.contains { $0.name == "trak" })
    let fragmented =
      children.contains { $0.name == "mvex" }
      || top.contains { ["moof", "mfra", "sidx"].contains($0.name) }
    if fragmented {
      try requireMedia(!children.contains { $0.name == "pssh" })
    }
    var movie = Data()
    var user = Data()
    var list = Data()
    var found = false
    for child in children {
      if fragmented && child.name == "free" { continue }
      guard child.name == "udta" else {
        movie.append(child.raw)
        continue
      }
      for part in try boxes(child.body) {
        guard part.name == "meta" else {
          user.append(part.raw)
          continue
        }
        try requireMedia(!found && part.body.count >= 4)
        found = true
        let parts = try boxes(part.body.dropFirst(4))
        let keys = try metadataKeys(parts)
        for item in parts where item.name == "ilst" {
          for atom in try boxes(item.body) {
            if try !readItem(atom, keys: keys) {
              // Indexed mdta keys would change meaning under an iTunes handler.
              try requireMedia(keys.isEmpty)
              list.append(atom.raw)
            }
          }
        }
        if request != nil {
          try requireMedia(parts.allSatisfy { ["hdlr", "ilst", "keys", "free"].contains($0.name) })
        }
      }
    }
    guard let request else { return }
    list.append(try movieItems(request))
    let header = try box("hdlr", integerBytes(0, 8) + textBytes("mdirappl") + integerBytes(0, 9))
    user.append(try box("meta", integerBytes(0, 4) + header + box("ilst", list)))
    movie.append(try box("udta", user))
    let replacement = try box("moov", movie)
    if fragmented {
      // Fragment indexes may contain absolute offsets. Reuse existing padding
      // only. Never relocate the initialization segment or any media fragment.
      let spare = moov.raw.count - replacement.count
      guard spare == 0 || spare >= 8 else {
        throw JuroError.writeFailed(
          "This fragmented file has too little space for the new tags. The original was left untouched."
        )
      }
      if spare > 0 { movie.append(try box("free", Data(repeating: 0, count: spare - 8))) }
      let fixed = try box("moov", movie)
      try requireMedia(fixed.count == moov.raw.count)
      output = top.map { $0.name == "moov" ? fixed : $0.raw }
      return
    }
    // Moving a front-loaded moov to EOF avoids changing any media offset.
    // Retire the old atom as zero-filled padding, never leave old tags inside it.
    for item in top {
      if item.name != "moov" {
        output.append(item.raw)
      } else if item.raw.endIndex != bytes.endIndex {
        output.append(try box("free", Data(repeating: 0, count: item.raw.count - 8)))
      }
    }
    output.append(replacement)
  }

  private func metadataKeys(_ parts: [Box]) throws -> [String] {
    guard let table = parts.first(where: { $0.name == "keys" }) else { return [] }
    var c = MediaCursor(table.body)
    _ = try c.take(4)
    let count = try c.number(4)
    var names: [String] = []
    for _ in 0..<count {
      let size = try c.number(4)
      guard try c.code() == "mdta", let key = String(data: try c.take(size - 8), encoding: .utf8)
      else { throw mediaFailure }
      names.append(key)
    }
    return names
  }

  private mutating func readItem(_ atom: Box, keys: [String]) throws -> Bool {
    let name = atom.name
    // A numeric mdta index and native atoms (e.g. rtng) can coexist.
    let indexed = !keys.isEmpty && atom.raw[atom.raw.startIndex + 4] == 0
    if !indexed && movieFields[name] == nil && widths[name] == nil
      && !appleStrings.contains(name) && !["trkn", "disk", "covr", "----"].contains(name)
    {
      return false
    }
    let parts = try boxes(atom.body)
    let values = parts.filter { $0.name == "data" }
    guard !values.isEmpty else { return false }
    try requireMedia(name == "covr" || values.count == 1)
    for part in values {
      var c = MediaCursor(part.body)
      let kind = try c.number(4)
      _ = try c.take(4)
      if indexed {
        var index = MediaCursor(atom.raw.dropFirst(4))
        let n = try index.number(4)
        guard keys.indices.contains(n - 1), let value = String(data: try c.rest(), encoding: .utf8)
        else { throw mediaFailure }
        let key = keys[n - 1]
        if key == "rtng" {
          tags.fields[.rating] = value
        } else if key == "cpil" {
          tags.fields[.compilation] = value
        } else if key == "pcst" {
          tags.fields[.podcast] = value
        } else if !["major_brand", "minor_version", "compatible_brands"].contains(key) {
          try tags.read(key, value)
        }
      } else if name == "covr" {
        tags.image(try c.rest(), tags.pictures.isEmpty ? 3 : 0)
      } else if name == "trkn" || name == "disk" {
        _ = try c.take(2)
        let n = try c.number(2)
        let total = try c.number(2)
        if n > 0 { tags.fields[name == "trkn" ? .track : .disc] = String(n) }
        if total > 0 { tags.fields[name == "trkn" ? .trackTotal : .discTotal] = String(total) }
      } else if widths[name] != nil {
        try requireMedia((1...8).contains(c.remaining))
        let value = String(try c.number(c.remaining))
        if let field = movieFields[name] {
          tags.fields[field] = value
        } else {
          tags.custom[name == "xid " ? "xid" : name] = value
        }
      } else {
        guard kind == 1, let value = String(data: try c.rest(), encoding: .utf8) else {
          return false
        }
        if name == "----" {
          guard let domain = parts.first(where: { $0.name == "mean" }),
            domain.body.dropFirst(4) == textBytes("com.apple.iTunes"),
            let key = parts.first(where: { $0.name == "name" }),
            let label = String(data: key.body.dropFirst(4), encoding: .utf8)
          else { return false }
          try tags.read(label, value)
        } else if let field = movieFields[name] {
          tags.fields[field] = value
        } else {
          tags.custom[name == "xid " ? "xid" : name] = value
        }
      }
    }
    return true
  }

  private func movieItems(_ r: TagEdit) throws -> Data {
    var list = Data()
    func payload(_ type: Int, _ data: Data) throws -> Data {
      try box("data", integerBytes(type, 4) + integerBytes(0, 4) + data)
    }
    func put(_ name: String, _ value: String) throws {
      if let width = widths[name] {
        guard let n = Int(value), n >= 0, width == 8 || n < (1 << (8 * width)) else {
          throw JuroError.writeFailed("Invalid numeric Apple tag \(name).")
        }
        list.append(try box(name, payload(21, integerBytes(n, width))))
      } else {
        list.append(try box(name, payload(1, textBytes(value))))
      }
    }
    func freeform(_ key: String, _ value: String) throws {
      var field = try box("mean", integerBytes(0, 4) + textBytes("com.apple.iTunes"))
      field.append(try box("name", integerBytes(0, 4) + textBytes(key)))
      field.append(try payload(1, textBytes(value)))
      list.append(try box("----", field))
    }
    for (name, field, total) in [
      ("trkn", TagField.track, TagField.trackTotal), ("disk", .disc, .discTotal),
    ] {
      let a = r.tags[field] ?? ""
      let b = r.tags[total] ?? ""
      if a.isEmpty && b.isEmpty { continue }
      guard let n = UInt16(a.isEmpty ? "0" : a), let t = UInt16(b.isEmpty ? "0" : b) else {
        throw mediaFailure
      }
      var pair = integerBytes(Int(n), 4) + integerBytes(Int(t), 2)
      if name == "trkn" { pair.append(integerBytes(0, 2)) }
      list.append(try box(name, payload(0, pair)))
    }
    for field in TagField.allCases where ![.track, .trackTotal, .disc, .discTotal].contains(field) {
      guard let value = r.tags[field], !value.isEmpty else { continue }
      if let key = movieFields.first(where: { $0.value == field })?.key {
        try put(key, value)
      } else {
        try freeform(field.tagKey, value)
      }
    }
    for (key, value) in r.customTags.sorted(by: { $0.key < $1.key }) where !value.isEmpty {
      if key == "xid" {
        try put("xid ", value)
      } else if widths[key] != nil || appleStrings.contains(key) {
        try put(key, value)
      } else {
        try freeform(key, value)
      }
    }
    var covers = Data()
    for art in r.artworks {
      covers.append(try payload(art.starts(with: [137, 80, 78, 71]) ? 14 : 13, art))
    }
    if !covers.isEmpty { list.append(try box("covr", covers)) }
    return list
  }
}

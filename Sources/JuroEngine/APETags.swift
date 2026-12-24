import Foundation

extension JuroMedia {
  mutating func ape(_ bytes: Data) throws {
    let marker = textBytes("APETAGEX")
    var end = bytes.endIndex
    if bytes.suffix(128).prefix(3) == textBytes("TAG") && bytes.count >= 128 { end -= 128 }
    if bytes.starts(with: textBytes("MAC ")) {
      var header = MediaCursor(bytes)
      _ = try header.take(4)
      if try header.number(2, little: true) >= 3980 {
        _ = try header.take(2)
        let offset = try header.number(4, little: true)
        try requireMedia(offset >= 52)
        _ = try header.take(offset - 12 + 4)
        let blocks = try header.number(4, little: true)
        let last = try header.number(4, little: true)
        let frames = try header.number(4, little: true)
        _ = try header.take(2)
        let channels = try header.number(2, little: true)
        let rate = try header.number(4, little: true)
        try requireMedia(frames > 0 && blocks < 1 << 25)
        tags.audio("Monkey’s Audio", rate, channels, (frames - 1) * blocks + last)
      }
    }
    var items = Data()
    var count = 0
    if end >= 32 && bytes[(end - 32)..<end].starts(with: marker) {
      var footer = MediaCursor(bytes[(end - 24)..<end])
      let version = try footer.number(4, little: true)
      let size = try footer.number(4, little: true)
      let n = try footer.number(4, little: true)
      try requireMedia(version == 2000 && size >= 32 && size < end && n <= 100_000)
      var c = MediaCursor(bytes[(end - size)..<(end - 32)])
      end -= size
      if end >= 32 && bytes[(end - 32)..<end].starts(with: marker) { end -= 32 }
      for _ in 0..<n {
        let start = c.position
        let len = try c.number(4, little: true)
        let flags = try c.number(4, little: true)
        guard let zero = bytes[c.position..<c.end].prefix(256).firstIndex(of: 0) else {
          throw mediaFailure
        }
        let key = try c.code(zero - c.position)
        _ = try c.take(1)
        let value = try c.take(len)
        if flags == 0, let s = String(data: value, encoding: .utf8) {
          try tags.read(key, s)
        } else if flags == 2, key.hasPrefix("Cover Art ("), let split = value.firstIndex(of: 0) {
          tags.image(
            value[(split + 1)...], key.contains("Front") ? 3 : key.contains("Back") ? 4 : 0)
        } else {
          items.append(bytes[start..<c.position])
          count += 1
        }
      }
      try requireMedia(c.remaining == 0)
    }
    guard let r = request else { return }
    func add(_ key: String, _ value: Data, _ binary: Bool) throws {
      try requireMedia(
        (2...255).contains(key.utf8.count)
          && key.utf8.allSatisfy { (32...126).contains($0) && $0 != 61 })
      items.append(integerBytes(value.count, 4, little: true))
      items.append(integerBytes(binary ? 2 : 0, 4, little: true))
      items.append(textBytes(key + "\0"))
      items.append(value)
      count += 1
    }
    for (key, value) in r.entries() where !value.isEmpty {
      try add(r.customTags[key] == nil ? key.uppercased() : key, textBytes(value), false)
    }
    for (i, art) in r.artworks.enumerated() {
      let kind = pictureName(r.artKind(i)).replacingOccurrences(of: " Cover", with: "")
      let filename = art.first == 137 ? "cover.png" : "cover.jpg"
      try add("Cover Art (\(kind))", textBytes(filename + "\0") + art, true)
    }
    try requireMedia(end > 0 && items.count < Int(UInt32.max) - 32)
    var footer = marker + integerBytes(2000, 4, little: true)
    footer.append(integerBytes(items.count + 32, 4, little: true))
    footer.append(integerBytes(count, 4, little: true))
    footer.append(integerBytes(0, 12))
    output = [bytes[..<end], items, footer]
  }
}

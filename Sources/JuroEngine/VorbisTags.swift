import Foundation
import ImageIO

extension JuroMedia {
  mutating func flac(_ bytes: Data) throws {
    var c = MediaCursor(bytes)
    guard try c.code() == "fLaC" else { throw mediaFailure }
    var blocks: [(Int, Data)] = []
    var vendor = textBytes("Juro Engine")
    var last = false
    while !last {
      let flags = try c.number(1)
      last = flags & 128 != 0
      let type = flags & 127
      let size = try c.number(3)
      var body = MediaCursor(try c.take(size))
      try requireMedia(!blocks.isEmpty || type == 0)
      switch type {
      case 0:
        try requireMedia(blocks.isEmpty && size == 34)
        _ = try body.take(10)
        let head = try body.number(4)
        let low = try body.number(4)
        tags.audio("FLAC", head >> 12, ((head >> 9) & 7) + 1, ((head & 15) << 32) | low)
        blocks.append((0, body.bytes))
      case 4:
        vendor = try comments(&body)
      case 6:
        try picture(body.bytes)
      case 1: break
      default: blocks.append((type, body.bytes))
      }
    }
    try requireMedia(
      c.remaining > 1 && bytes[c.position] == 255 && bytes[c.position + 1] & 252 == 248)
    guard let r = request else { return }
    blocks.append((4, try r.commentData(vendor, withPictures: false)))
    for i in r.artworks.indices { blocks.append((6, try r.pictureBlock(i))) }
    output.append(textBytes("fLaC"))
    for (i, block) in blocks.enumerated() {
      try requireMedia(block.1.count < 1 << 24)
      var header = Data([UInt8(block.0 | (i == blocks.count - 1 ? 128 : 0))])
      header.append(integerBytes(block.1.count, 3))
      output.append(header)
      output.append(block.1)
    }
    output.append(try c.rest())
  }

  mutating func comments(_ c: inout MediaCursor) throws -> Data {
    let length = try c.number(4, little: true)
    let vendor = try c.take(length)
    let count = try c.number(4, little: true)
    try requireMedia(count <= 100_000)
    for _ in 0..<count {
      let size = try c.number(4, little: true)
      let data = try c.take(size)
      guard let split = data.firstIndex(of: 61),
        let key = String(data: data[..<split], encoding: .utf8),
        let value = String(data: data[(split + 1)...], encoding: .utf8)
      else { throw mediaFailure }
      if key.uppercased() == "METADATA_BLOCK_PICTURE" {
        guard let image = Data(base64Encoded: value) else { throw mediaFailure }
        try picture(image)
      } else {
        try tags.read(key, value)
      }
    }
    return vendor
  }

  private mutating func picture(_ data: Data) throws {
    var c = MediaCursor(data)
    let kind = try c.number(4)
    for _ in 0..<2 {
      let len = try c.number(4)
      _ = try c.take(len)
    }
    _ = try c.take(16)
    let len = try c.number(4)
    try requireMedia(len == c.remaining)
    tags.image(try c.rest(), kind)
  }
}

extension TagEdit {
  func commentData(_ vendor: Data, withPictures: Bool) throws -> Data {
    let aliases = ["track": "TRACKNUMBER", "disc": "DISCNUMBER", "album_artist": "ALBUMARTIST"]
    var pairs = entries().filter { !$0.1.isEmpty }
    if withPictures {
      for i in artworks.indices {
        pairs.append(("METADATA_BLOCK_PICTURE", try pictureBlock(i).base64EncodedString()))
      }
    }
    var data = integerBytes(vendor.count, 4, little: true) + vendor
    data.append(integerBytes(pairs.count, 4, little: true))
    for (key, value) in pairs {
      try requireMedia(key.utf8.allSatisfy { (32...125).contains($0) && $0 != 61 })
      let field = customTags[key] == nil ? aliases[key] ?? key.uppercased() : key
      let entry = textBytes(field + "=" + value)
      data.append(integerBytes(entry.count, 4, little: true))
      data.append(entry)
    }
    return data
  }

  func pictureBlock(_ i: Int) throws -> Data {
    let art = artworks[i]
    guard let image = CGImageSourceCreateWithData(art as CFData, nil),
      let info = CGImageSourceCopyPropertiesAtIndex(image, 0, nil) as? [CFString: Any],
      let width = info[kCGImagePropertyPixelWidth] as? Int,
      let height = info[kCGImagePropertyPixelHeight] as? Int
    else { throw mediaFailure }
    let mime = textBytes(art.first == 137 ? "image/png" : "image/jpeg")
    var data = integerBytes(artKind(i), 4) + integerBytes(mime.count, 4) + mime
    for n in [0, width, height, 0, 0, art.count] { data.append(integerBytes(n, 4)) }
    data.append(art)
    return data
  }
}

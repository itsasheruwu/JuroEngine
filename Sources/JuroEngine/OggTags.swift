import Foundation

private let crcTable: [UInt32] = (0..<256).map { index in
  var value = UInt32(index) << 24
  for _ in 0..<8 { value = (value << 1) ^ (value & 0x8000_0000 == 0 ? 0 : 0x04c1_1db7) }
  return value
}

private func checksum(_ data: Data) -> UInt32 {
  var crc: UInt32 = 0
  for byte in data { crc = (crc << 8) ^ crcTable[Int(crc >> 24) ^ Int(byte)] }
  return crc
}

private struct OggPage {
  let flags: Int
  let granule: Data
  let serial: Data
  let sequence: Int
  let sizes: Data
  let payload: Data

  init(_ c: inout MediaCursor) throws {
    let start = c.position
    guard try c.code(5) == "OggS\0" else { throw mediaFailure }
    flags = try c.number(1)
    granule = try c.take(8)
    serial = try c.take(4)
    sequence = try c.number(4, little: true)
    let sum = try c.number(4, little: true)
    let count = try c.number(1)
    sizes = try c.take(count)
    payload = try c.take(sizes.reduce(0) { $0 + Int($1) })
    var original = Data(c.bytes[start..<c.position])
    original.replaceSubrange(22..<26, with: integerBytes(0, 4))
    try requireMedia(Int(checksum(original)) == sum)
  }
}

extension JuroMedia {
  mutating func ogg(_ bytes: Data) throws {
    var c = MediaCursor(bytes)
    let first = try OggPage(&c)
    try requireMedia(
      first.flags == 2 && first.sizes.last != 255 && first.sizes.dropLast().allSatisfy { $0 == 255 }
    )
    let opus = first.payload.starts(with: textBytes("OpusHead"))
    let prefix = textBytes(opus ? "OpusTags" : "\u{3}vorbis")
    var identification = MediaCursor(first.payload)
    let channels: Int
    let rate: Int
    let skip: Int
    if opus {
      _ = try identification.take(9)
      channels = try identification.number(1)
      skip = try identification.number(2, little: true)
      rate = 48000
    } else {
      guard try identification.code(7) == "\u{1}vorbis" else { throw mediaFailure }
      _ = try identification.take(4)
      channels = try identification.number(1)
      rate = try identification.number(4, little: true)
      skip = 0
    }

    var sequence = first.sequence + 1
    var expected = sequence
    var packet = Data()
    var complete = false
    var ended = false
    var samples = 0
    if request != nil { output.append(bytes[..<c.position]) }
    func page(_ flags: Int, _ time: Data, _ sizes: Data, _ payload: Data) -> Data {
      var data = textBytes("OggS\0") + Data([UInt8(flags)]) + time + first.serial
      data.append(integerBytes(sequence, 4, little: true))
      sequence += 1
      data.append(integerBytes(0, 4))
      data.append(UInt8(sizes.count))
      data.append(sizes)
      data.append(payload)
      data.replaceSubrange(22..<26, with: integerBytes(Int(checksum(data)), 4, little: true))
      return data
    }
    while c.remaining > 0 {
      let part = try OggPage(&c)
      try requireMedia(
        !ended && part.serial == first.serial && part.sequence == expected && part.flags & 2 == 0)
      expected += 1
      ended = part.flags & 4 != 0
      if ended {
        var g = MediaCursor(part.granule)
        samples = try g.number(8, little: true)
      }
      if complete {
        if request != nil {
          output.append(page(part.flags, part.granule, part.sizes, part.payload))
        }
        continue
      }
      try requireMedia((part.flags & 1 != 0) == !packet.isEmpty && packet.count < 128 << 20)
      let lacing = part.sizes.prefix { $0 == 255 }.count
      if lacing == part.sizes.count {
        packet.append(part.payload)
        continue
      }
      let length = lacing * 255 + Int(part.sizes[part.sizes.startIndex + lacing])
      packet.append(part.payload.prefix(length))
      try requireMedia(packet.starts(with: prefix))
      var body = MediaCursor(packet.dropFirst(prefix.count))
      let vendor = try comments(&body)
      if !opus { try requireMedia(body.remaining == 1 && body.bytes.last == 1) }
      complete = true
      guard let request else { continue }
      var replacement = prefix + (try request.commentData(vendor, withPictures: true))
      if !opus { replacement.append(1) }
      // Split only the comment packet. Leave setup and audio packets on
      // their original page with its original granule position.
      var segments = Data(repeating: 255, count: replacement.count / 255)
      segments.append(UInt8(replacement.count % 255))
      var offset = 0
      while !segments.isEmpty {
        let sizes = segments.prefix(255)
        let n = sizes.reduce(0) { $0 + Int($1) }
        let time = Data(repeating: sizes.last == 255 ? 255 : 0, count: 8)
        output.append(page(offset == 0 ? 0 : 1, time, sizes, replacement[offset..<(offset + n)]))
        offset += n
        segments = segments.dropFirst(sizes.count)
      }
      let tail = part.sizes.dropFirst(lacing + 1)
      if !tail.isEmpty {
        output.append(page(part.flags & 4, part.granule, tail, part.payload.dropFirst(length)))
      }
    }
    try requireMedia(complete && ended && samples >= skip)
    tags.audio(opus ? "Opus" : "Vorbis", rate, channels, samples - skip)
  }
}

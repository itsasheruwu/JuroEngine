import Foundation
import XCTest

@testable import JuroEngine

final class OggTests: XCTestCase {
  // Independently compute page CRC one bit at a time.
  private func page(_ i: Int, _ flags: UInt8, _ body: Data, _ samples: Int = 0) -> Data {
    var encoded = textBytes("OggS\0") + Data([flags])
    encoded.append(integerBytes(samples, 8, little: true))
    encoded.append(integerBytes(17, 4, little: true))
    encoded.append(integerBytes(i, 4, little: true))
    encoded.append(Data([0, 0, 0, 0, 1, UInt8(body.count)]))
    encoded.append(body)
    var crc: UInt32 = 0
    for byte in encoded {
      crc ^= UInt32(byte) << 24
      for _ in 0..<8 {
        crc = crc & 0x8000_0000 == 0 ? crc << 1 : (crc << 1) ^ 0x04c1_1db7
      }
    }
    encoded.replaceSubrange(22..<26, with: integerBytes(Int(crc), 4, little: true))
    return encoded
  }

  func testOpusAndVorbisAcrossPageBoundary() throws {
    for opus in [true, false] {
      let head =
        opus
        ? textBytes("OpusHead") + Data([1, 2, 0, 0])
        : textBytes("\u{1}vorbis") + Data([0, 0, 0, 0, 2])
      let prefix = textBytes(opus ? "OpusTags" : "\u{3}vorbis")
      let info = head + integerBytes(48000, 4, little: true) + Data(repeating: 0, count: 14)
      let tags = prefix + integerBytes(0, 8) + (opus ? Data() : Data([1]))
      var original = page(0, 2, info) + page(1, 0, tags)
      if !opus { original.append(page(2, 0, textBytes("\u{5}vorbis"))) }
      let sentinel = Data([19, 43, 89, 97, 37])
      original.append(page(opus ? 2 : 3, 4, sentinel, 96000))
      let ext = opus ? "oga" : "ogg"
      let change = TagEdit(tags: [.comments: String(repeating: "a", count: 70000)])
      let plan = try JuroMedia(original, ext: ext, writing: change)
      let result = plan.output.reduce(into: Data()) { $0.append($1) }
      XCTAssertTrue(result.suffix(sentinel.count) == sentinel)
      let read = try JuroMedia(result, ext: ext).tags
      XCTAssertEqual(read.fields, change.tags)
      XCTAssertEqual(read.duration, 2)
      var damaged = original
      damaged[damaged.count - 1] ^= 1
      XCTAssertThrowsError(try JuroMedia(damaged, ext: ext, writing: change))
    }
  }
}

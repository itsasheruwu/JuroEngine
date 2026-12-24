import Foundation
import XCTest

@testable import JuroEngine

final class CompatibilityTests: XCTestCase {
  private func box(_ type: String, _ payload: Data) -> Data {
    integerBytes(payload.count + 8, 4) + textBytes(type) + payload
  }

  private func rewrite(_ input: Data, _ ext: String, _ edit: TagEdit) throws -> Data {
    let plan = try JuroMedia(input, ext: ext, writing: edit)
    return plan.output.reduce(into: Data()) { $0.append($1) }
  }

  func testLegacyMP3RetainsUnknownFramesAndPicture() throws {
    func frame(_ name: String, _ data: Data) -> Data {
      textBytes(name) + integerBytes(data.count, 3) + data
    }
    let opaque = frame("UFI", textBytes("owner\0abc"))
    let image = Data([255, 216, 255, 217])
    let body =
      frame("TT2", textBytes("\0First")) + opaque + frame("PIC", textBytes("\0JPG\u{3}\0") + image)
    let audio = Data([255, 251, 144, 4, 5, 6])
    let source = textBytes("ID3") + Data([2, 0, 0, 0, 0, 0, UInt8(body.count)]) + body + audio
    var edit = TagEdit(try JuroMedia(source, ext: "mp3").tags)
    XCTAssertEqual(edit.tags[.title], "First")
    XCTAssertEqual(edit.artworks, [image])
    edit.tags[.title] = "New 🌙"
    edit.tags[.lyrics] = "one\ntwo"
    edit.customTags["Session"] = "B"
    let out = try rewrite(source, "mp3", edit)
    let result = try JuroMedia(out, ext: "mp3").tags
    XCTAssertEqual(result.fields, edit.tags)
    XCTAssertEqual(result.pictures, [image])
    XCTAssertEqual(result.custom, edit.customTags)
    XCTAssertNotNil(out.range(of: opaque))
    XCTAssertEqual(out.suffix(audio.count), audio)
  }

  func testMixedIndexedKeysAndRating() throws {
    let keys = box("keys", integerBytes(1, 8) + box("mdta", textBytes("title")))
    let title = box(
      "\0\0\0\u{1}", box("data", integerBytes(1, 4) + integerBytes(0, 4) + textBytes("Test")))
    let rating = box("rtng", box("data", integerBytes(21, 4) + integerBytes(4, 5)))
    let metadata = box("meta", integerBytes(0, 4) + keys + box("ilst", title + rating))
    let movie = box("moov", box("trak", Data()) + box("udta", metadata))
    let input = movie + box("mdat", Data([1, 2]))
    var edit = TagEdit(try JuroMedia(input, ext: "m4a").tags)
    XCTAssertEqual(edit.tags[.rating], "4")
    XCTAssertEqual(edit.tags[.title], "Test")
    edit.tags[.title] = "Test 2"
    let output = try rewrite(input, "m4a", edit)
    XCTAssertEqual(try JuroMedia(output, ext: "m4a").tags.fields, edit.tags)
  }

  func testFragmentOffsetsStayFixedAcrossTwoWrites() throws {
    let body =
      box("trak", Data()) + box("mvex", Data()) + box("free", Data(repeating: 0, count: 512))
    let fragments = box("sidx", Data([7])) + box("moof", Data([1])) + box("mdat", Data([2, 3]))
    let input = box("moov", body) + fragments
    let output = try rewrite(input, "m4a", TagEdit(tags: [.title: "Test"]))
    let again = try rewrite(output, "m4a", TagEdit(tags: [.title: "Test 2"]))
    XCTAssertEqual(input.count, again.count)
    XCTAssertEqual(again.suffix(fragments.count), fragments)
    XCTAssertEqual(try JuroMedia(again, ext: "m4a").tags.fields[.title], "Test 2")
    XCTAssertThrowsError(
      try rewrite(input, "m4a", TagEdit(tags: [.lyrics: String(repeating: "x", count: 1024)])))
  }
}

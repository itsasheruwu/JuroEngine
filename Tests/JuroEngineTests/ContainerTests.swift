import Foundation
import XCTest

@testable import JuroEngine

// Minimal container structures with opaque payload sentinels. No codecs or subprocesses.
final class ContainerTests: XCTestCase {
  let payload = Data([0xff, 0xfb, 0x90, 0x04]) + Data(repeating: 0x56, count: 413)
  let art = Data(
    base64Encoded:
      "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="
  )!
  let edit = TagEdit(
    tags: [.title: "Été 🎛", .artist: "Λ", .track: "2", .trackTotal: "15", .lyrics: "one\ntwo"],
    customTags: ["Session": "B"])
  func files(_ ext: String, _ data: Data, _ body: (URL, URL) throws -> Void) throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let input = dir.appendingPathComponent("input." + ext)
    try data.write(to: input)
    try body(input, dir.appendingPathComponent("output." + ext))
    XCTAssertEqual(try Data(contentsOf: input), data)
  }
  func roundTrip(_ ext: String, _ data: Data, _ sentinel: Data) throws {
    try files(ext, data) { input, output in
      var wanted = edit
      wanted.artworks = [art]
      try JuroEngine.write(wanted, from: input, to: output)
      let next = try JuroEngine.read(output)
      XCTAssertEqual(next.fields, wanted.tags)
      XCTAssertEqual(next.custom, wanted.customTags)
      XCTAssertEqual(next.pictures, wanted.artworks)
      let raw = try Data(contentsOf: output)
      XCTAssertNotNil(raw.range(of: sentinel))
      let clean = output.deletingLastPathComponent().appendingPathComponent("clean." + ext)
      try JuroEngine.write(TagEdit(), from: output, to: clean)
      let last = try JuroEngine.read(clean)
      XCTAssertTrue(last.fields.isEmpty && last.custom.isEmpty && last.pictures.isEmpty)
      XCTAssertNotNil(try Data(contentsOf: clean).range(of: sentinel))
    }
  }
  func testID3AndAPE() throws {
    try roundTrip("mp3", payload, payload)
    let adts = Data([255, 241, 80, 128, 1, 31, 252, 0])
    try roundTrip("aac", adts, adts)
    try roundTrip("ape", textBytes("MAC ") + Data([0, 0]) + payload, payload)
  }
  func testID3v23OpaqueFrame() throws {
    let unknown = textBytes("PRIV") + integerBytes(5, 4) + Data([0, 0, 97, 0, 1, 2, 3])
    let header = textBytes("ID3") + Data([3, 0, 0, 0, 0, 0, UInt8(unknown.count)])
    try roundTrip("mp3", header + unknown + payload, unknown)
  }
  func testRIFFAndAIFF() throws {
    for ext in ["wav", "aif", "aiff"] {
      let wave = ext == "wav"
      let body =
        textBytes(wave ? "WAVEdata" : "AIFFSSND") + integerBytes(payload.count, 4, little: wave)
        + payload + Data([0])
      try roundTrip(
        ext, textBytes(wave ? "RIFF" : "FORM") + integerBytes(body.count, 4, little: wave) + body,
        payload)
    }
  }
  func testFLAC() throws {
    let opaque = Data([255, 248]) + payload
    let header = textBytes("fLaC") + Data([128, 0, 0, 34]) + Data(repeating: 0, count: 34)
    try roundTrip("flac", header + opaque, opaque)
  }
  func box(_ name: String, _ data: Data) -> Data {
    integerBytes(data.count + 8, 4) + textBytes(name) + data
  }
  func testFrontMovieKeepsChunkOffsetsAndChapterBytes() throws {
    let chapter = box("chpl", Data([0, 1, 2, 3]))
    let front = box("moov", box("trak", Data()) + box("udta", chapter))
    let data = front + box("mdat", payload)
    for ext in ["mp4", "m4a", "m4b"] {
      try roundTrip(ext, data, chapter)
      try files(ext, data) { input, output in
        var change = edit
        change.tags[.bpm] = "104"
        change.tags[.rating] = "4"
        change.customTags["stik"] = "1"
        try JuroEngine.write(change, from: input, to: output)
        let result = try Data(contentsOf: output)
        XCTAssertEqual(result.range(of: payload), data.range(of: payload))
        XCTAssertNotNil(result.range(of: textBytes("tmpo")))
        XCTAssertNotNil(result.range(of: textBytes("rtng")))
      }
    }
  }
  func testNoOverwrite() throws {
    try files("mp3", payload) { input, output in
      try art.write(to: output)
      XCTAssertThrowsError(try JuroEngine.write(edit, from: input, to: output))
      XCTAssertThrowsError(try JuroEngine.write(edit, from: input, to: input))
      XCTAssertEqual(try Data(contentsOf: output), art)
    }
  }
  func testRejectMalformedContainers() throws {
    for ext in JuroEngine.extensions where ext != "ape" {
      try files(ext, Data([0, 0, 1, 255, 0])) { input, output in
        XCTAssertThrowsError(try JuroEngine.write(edit, from: input, to: output))
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
      }
    }
  }
  func testInvalidAppleIntegerLeavesNoOutput() throws {
    let source = box("mdat", payload) + box("moov", box("trak", Data()))
    try files("m4a", source) { input, output in
      XCTAssertThrowsError(
        try JuroEngine.write(TagEdit(tags: [.rating: "999"]), from: input, to: output))
      XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
    }
  }
}

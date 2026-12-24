import Foundation

public enum JuroError: LocalizedError {
  case writeFailed(String)
  public var errorDescription: String? {
    switch self {
    case .writeFailed(let reason): reason
    }
  }
}

/// A complete replacement for the editable tags. Start from the current file
/// to retain any existing fields, custom keys and pictures.
public struct TagEdit: Sendable {
  public var tags: [TagField: String]
  public var customTags: [String: String]
  public var artworks: [Data]
  public var artworkTypes: [String]

  public init(
    tags: [TagField: String] = [:], customTags: [String: String] = [:],
    artworks: [Data] = [], artworkTypes: [String] = []
  ) {
    self.tags = tags
    self.customTags = customTags
    self.artworks = artworks
    self.artworkTypes = artworkTypes
  }

  public init(_ metadata: MediaMetadata) {
    self.init(
      tags: metadata.fields, customTags: metadata.custom, artworks: metadata.pictures,
      artworkTypes: metadata.types)
  }
}

/// Synchronous, local-only metadata operations. Run large edits off the main thread.
public enum JuroEngine {
  public static let extensions: Set<String> = [
    "mp3", "aac", "wav", "aiff", "aif", "flac", "ogg", "oga", "ape", "mp4", "m4a", "m4b",
  ]

  public static func read(_ url: URL) throws -> MediaMetadata {
    try JuroMedia(mapped(url), ext: url.pathExtension.lowercased()).tags
  }

  private static func mapped(_ url: URL) throws -> Data {
    try requireMedia(url.isFileURL)
    try requireMedia(url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true)
    return try Data(contentsOf: url, options: .mappedIfSafe)
  }

  /// Writes exclusively to a new file. The caller owns backup and installation.
  public static func write(_ edit: TagEdit, from source: URL, to destination: URL) throws {
    let ext = source.pathExtension.lowercased()
    try requireMedia(destination.isFileURL && destination.pathExtension.lowercased() == ext)
    let plan = try JuroMedia(mapped(source), ext: ext, writing: edit)
    try requireMedia(!plan.output.isEmpty)
    try Data().write(to: destination, options: .withoutOverwriting)
    do {
      let file = try FileHandle(forWritingTo: destination)
      defer { try? file.close() }
      for part in plan.output { try file.write(contentsOf: part) }
      try file.synchronize()
      try file.close()
      let result = try mapped(destination)
      var check = MediaCursor(result)
      for part in plan.output {
        let written = try check.take(part.count)
        try requireMedia(written == part)
      }
      try requireMedia(check.remaining == 0)
      let parsed = try JuroMedia(result, ext: ext).tags
      try requireMedia(
        parsed.fields.filter { !$0.value.isEmpty } == edit.tags.filter { !$0.value.isEmpty }
          && parsed.custom.filter { !$0.value.isEmpty }
            == edit.customTags.filter { !$0.value.isEmpty }
          && parsed.pictures == edit.artworks)
    } catch {
      try? FileManager.default.removeItem(at: destination)
      throw error
    }
  }
}

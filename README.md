![Juro Engine — Edit the tags. Keep the audio intact.](Brand/wordmark.svg)

# Juro Engine

A Swift library for editing music metadata on macOS. Change a title, replace the artwork or fix track numbers while keeping the encoded audio intact. No external executables, network calls or third-party dependencies.

**Swift 6 · macOS 14+ · [MIT](LICENSE) · Early preview**

## Try it

Add the package in Xcode with `https://github.com/itsasheruwu/JuroEngine.git` or add this dependency to `Package.swift` and link the `JuroEngine` product.

```swift
.package(url: "https://github.com/itsasheruwu/JuroEngine.git", from: "0.1.1")
```

Start from the current metadata to keep fields you don't intend to change.

```swift
import Foundation
import JuroEngine

func retitle(_ source: URL, to destination: URL) throws {
    let original = try JuroEngine.read(source)
    var edit = TagEdit(original)
    edit.tags[.title] = "First Light"
    edit.tags[.track] = "1"
    edit.tags[.trackTotal] = "8"
    edit.customTags["Session"] = "Studio A"

    try JuroEngine.write(edit, from: source, to: destination)
    let result = try JuroEngine.read(destination)
    print(result.fields[.title] ?? "Untitled")
}
```

Choose a **new file with the same extension**. The library refuses to overwrite the input or an existing destination. It writes a separate file, checks the bytes against the planned output and reads the tags and pictures back. Your app decides when to install the copy or make a backup. Run these synchronous calls off the main thread.

## Container support

| Files | Metadata | Preservation strategy |
| --- | --- | --- |
| M4A, M4B, MP4 | iTunes atoms, freeform fields, cover images, tempo, rating | Keep media offsets stable and retain track and chapter boxes |
| MP3, ADTS AAC | ID3v2.2, v2.3 and v2.4, PIC/APIC, comments, lyrics | Replace the tag prefix and copy encoded frames |
| WAV, AIFF, AIF | RIFF INFO, AIFF text chunks and embedded ID3 | Retain audio and unrelated chunks |
| FLAC | Vorbis comments and picture blocks | Keep stream info, seek tables and encoded frames |
| OGG, OGA | Single-stream Vorbis and Opus comments | Rebuild comment pages, sequence numbers and checksums |
| APE | APEv2 text and cover items | Replace trailing tags while retaining the preceding bytes |

## Boundaries

- This is a metadata editor. It does not play, convert, decode or repair audio. Technical details and duration are available only for some formats.
- `TagEdit()` starts empty. Missing or empty editable fields are removed. Each key holds one string. Repeated values, complex ID3 flags and chained Ogg streams have limited or no support.
- Use JPEG or PNG for artwork. Container support for picture types varies. Some players ignore ID3 tags in raw AAC or WAV.
- In ordinary MP4 files, front-loaded metadata may move to the end, leaving padding. Fragmented files keep the original movie box size. Writes fail safely if the new metadata cannot fit within the available space. Large metadata edits and Ogg files can require substantial memory.
- Test on copies. The checks verify the planned bytes and tag round trip, not playback, every file variant or compatibility with every player.

## Development

Run `swift test` on a Mac with the Swift 6 toolchain. Tests use small, synthetic container structures and opaque byte sentinels. They cover metadata removal, malformed input, multiple containers, offset preservation, checksum errors and multi-page comments.

For a format bug, include the file type, steps and expected tags. Please keep personal media out of issues. A small synthetic fixture or byte layout is ideal.

## License

[MIT](LICENSE). You can use, modify and distribute the engine in personal and commercial projects. Keep the copyright and license notice with copies or substantial portions of the software.

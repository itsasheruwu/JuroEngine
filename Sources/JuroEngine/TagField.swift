/// Standard metadata shared by the container readers and writers.
public enum TagField: String, CaseIterable, Sendable {
  case title, artist, albumArtist, album, year, genre, track, trackTotal, publisher, disc, discTotal
  case composer, grouping, copyright, bpm, comments, releaseTime, ownership, lyrics
  case originalArtist, conductor, lyricist, originalLyricist, originalAlbum, remixer, encodedBy,
    encoder
  case musicianCredits, involvedPeople, mood, isrc, catalogNumber, initialKey, mediaKind,
    radioStation
  case compilation, rating, description, language, producedNotice, fileOwner
  case subtitle, arranger, engineer, producer, djMixer, director, codirector, performer
  case barcode, asin, country, purchaseDate, contentRating, contentID, playlistID, artistID, genreID
  case podcast, podcastCategory, podcastDescription, podcastID, podcastURL
  case tvShow, tvEpisodeID, tvSeason, tvEpisode, tvNetwork
  case sortTitle, sortAlbum, sortAlbumArtist, sortArtist, sortComposer
  case fileInfoURL, audioSourceURL, artistURL, radioStationURL, buyURL, legalURL
  var tagKey: String {
    switch self {
    case .albumArtist: "album_artist"
    case .year: "date"
    case .trackTotal: "tracktotal"
    case .discTotal: "disctotal"
    case .comments: "comment"
    case .originalArtist: "original_artist"
    case .originalLyricist: "original_lyricist"
    case .originalAlbum: "original_album"
    case .encodedBy: "encoded_by"
    case .catalogNumber: "catalog_number"
    case .initialKey: "initial_key"
    case .sortTitle: "sort_name"
    case .sortAlbum: "sort_album"
    case .sortAlbumArtist: "sort_album_artist"
    case .sortArtist: "sort_artist"
    case .sortComposer: "sort_composer"
    default: rawValue
    }
  }
}

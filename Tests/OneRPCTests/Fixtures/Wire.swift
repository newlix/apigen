import Foundation

struct Note {
  var id: String
  var body: String
  var pinned: Bool
  var tags: [String]
  var length: Int64
  var revision: Int64
  var limit: Int64?
  var edits: [Int64]
  var title: String?
  var locked: Bool?
  var flags: [Bool]
  var words: Int
  var views: Int?
  var marks: [Int]
  var due: Date?
}

struct Shelf {
  var name: String
  var notes: [Note]
  var top: Note?
  var weight: Double
  var rating: Double?
  var heights: [Double]
  var rows: [[Note]]
  var slots: [Note?]
  var labels: [String]?
  var opened: Date?
  var aliases: [String?]?
}

enum PutNote: SignedIn {
  struct Input {
    var note: Note
    var shelf: String
  }

  struct Output {
    var shelf: Shelf
  }
}

enum PutDraft: SignedOut {
  struct Input {
    var note: Note
    var weight: Double
  }

  struct Output {
    var shelf: Shelf
  }
}

enum ListShelves: Get {
  struct Output {
    var shelves: [Shelf]
    var urlPath: String
    var marker: Extra
    var lastMarker: Extra?
    var markers: [Extra]

    enum CodingKeys: String, CodingKey {
      case shelves
      case urlPath = "url_path"
      case marker
      case lastMarker = "last_marker"
      case markers
    }
  }
}

enum Ping: SignedOut {
  struct Input {}

  struct Output {}
}

/// Its function is named by a word Swift and Kotlin reserve; of its fields, Swift alone reserves the first's name,
/// Kotlin alone the second's, and both the third's.
enum Is: SignedOut {
  struct Input {
    var `default`: String
    var val: String
    var `class`: String
  }

  struct Output {}
}

enum DropNote: SignedIn {
  struct Input {
    var id: String
  }

  struct Output {}
}

enum WhoAmI: SignedIn {
  struct Input {}

  struct Output {
    var name: String
  }
}

struct ErrorBody: Error {
  var code: String
  var message: String
  var retryAfter: Double
}

struct Extra {}

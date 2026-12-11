import Foundation

// The module's own schema: its fields hold every shape generate takes (IntegrationTests checks that). The tests read
// this file as the generator's source, and the integration projects hold what generate writes from it.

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
  var subtitle: String??
}

struct PutNoteInput {
  var note: Note
  var shelf: String
}

struct PutNoteOutput {
  var shelf: Shelf
}

struct ListShelvesInput {}

struct ListShelvesOutput {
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

struct ErrorBody {
  var code: String
  var message: String
}

struct Extra {}

import Foundation

// The module's own wire types, the Swift of the Go module's Note, Shelf and the rest (apigen_test.go): every shape
// generate takes. The tests read this file as the generator's source, and encode its types to compare the JSON names
// Swift writes with the ones generated.

struct Note: Codable {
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

struct Shelf: Codable {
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

struct PutNoteInput: Codable {
  var note: Note
  var shelf: String
}

struct PutNoteOutput: Codable {
  var shelf: Shelf
}

struct ListShelvesInput: Codable {}

struct ListShelvesOutput: Codable {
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

struct ErrorBody: Codable {
  var code: String
  var message: String
}

struct Extra: Codable {}

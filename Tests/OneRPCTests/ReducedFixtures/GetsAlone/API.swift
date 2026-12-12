enum ListNotes: Get {
  struct Output {
    var notes: [String]
  }
}

struct ErrorBody: Error {
  var code: String
}

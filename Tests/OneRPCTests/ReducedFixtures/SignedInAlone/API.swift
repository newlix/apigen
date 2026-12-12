enum PutNote: SignedIn {
  struct Input {
    var note: String
  }

  struct Output {
    var notes: [String]
  }
}

struct ErrorBody: Error {
  var code: String
}

enum SignIn: SignedOut {
  struct Input {
    var name: String
  }

  struct Output {
    var token: String
  }
}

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

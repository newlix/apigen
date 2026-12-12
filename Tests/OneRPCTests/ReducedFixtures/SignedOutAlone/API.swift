enum SignIn: SignedOut {
  struct Input {
    var name: String
  }

  struct Output {
    var token: String
  }
}

struct ErrorBody: Error {
  var code: String
}

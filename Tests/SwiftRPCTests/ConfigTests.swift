import Testing

@testable import SwiftRPC

/// A Config whose every rule holds, for a test to break one rule of.
private func config() -> Config {
  Config(
    methods: [.post(name: "PutNote", input: "Note", output: "Note")], otherTypes: [],
    pathPrefix: "v1/", schemaFolder: "Schema/", swiftFile: "Sources/API/API.generated.swift",
    kotlin: Kotlin(file: "android/Api.generated.kt", package: "app.api"))
}

private let packageRule =
  "is not names joined by dots (app.api), each a letter then letters, digits and _, and no word Kotlin reserves"

/// The rules of a Config, asked of `checked` and `generated` with values alone: no file is read.
struct ConfigTests {
  @Test(arguments: ["app..api", ".app", "app."])
  func aPackageWithNoNameBeforeOrAfterADotIsRefused(package: String) {
    var config = config()
    config.kotlin?.package = package
    #expect(throws: Refusal("kotlin.package \(package) \(packageRule)")) {
      _ = try checked(config)
    }
  }

  @Test func aNameIsALetterThenLettersDigitsAndUnderscores() throws {
    var config = config()
    config.methods = [.post(name: "Put_Note2", input: "Note", output: "Note")]
    config.kotlin?.package = "app.my_api2"
    #expect(try checked(config).kotlin?.posts.map(\.name) == ["Put_Note2"])
    #expect(try checked(config).kotlin?.package == "app.my_api2")
  }

  @Test(arguments: ["1Put", "_Put"])
  func aMethodNameThatBeginsWithNoLetterIsRefused(name: String) {
    var config = config()
    config.methods = [.post(name: name, input: "Note", output: "Note")]
    #expect(
      throws: Refusal(
        "the method name \"\(name)\" is not a letter then letters, digits and _, as a path and a function name are"
      )
    ) {
      _ = try checked(config)
    }
  }

  @Test func aPathPrefixFolderMayHoldAHyphenAndADot() throws {
    var config = config()
    config.pathPrefix = "my-api/v1.2/"
    #expect(try checked(config).pathPrefix == "my-api/v1.2/")
  }

  @Test func aSwiftFileThatComesBackIntoTheSchemaFolderThroughDotDotIsRefused() {
    var config = config()
    config.swiftFile = "Sources/../Schema/API.generated.swift"
    #expect(
      throws: Refusal(
        "swiftFile Sources/../Schema/API.generated.swift is inside schemaFolder Schema/, where it would be read as schema; write it where the server and the apps compile it"
      )
    ) {
      _ = try checked(config)
    }
  }

  @Test func aSchemaFolderOutsideRootHoldsNoSwiftFileUnderRoot() throws {
    var config = config()
    config.schemaFolder = "../shared/Schema/"
    #expect(try checked(config).swiftFile == "Sources/API/API.generated.swift")
  }

  @Test func anAPIWithNoTypesHasItsKotlinFileToo() throws {
    var config = config()
    config.methods = []
    let written = try generated(try checked(config), sources: [:])
    #expect(
      written.keys.sorted() == ["Sources/API/API.generated.swift", "android/Api.generated.kt"])
  }

  /// A post's input and output reach the Kotlin writer as the Config names them.
  @Test func theKotlinTargetHoldsEachPostWithItsInputAndOutput() throws {
    var config = config()
    config.methods = [
      .post(name: "PutNote", input: "PutNoteInput", output: "PutNoteOutput"),
      .post(name: "Ping", input: "Extra", output: "Pong"),
    ]
    let posts = try #require(try checked(config).kotlin).posts
    #expect(posts.map(\.name) == ["PutNote", "Ping"])
    #expect(posts.map(\.input) == ["PutNoteInput", "Extra"])
    #expect(posts.map(\.output) == ["PutNoteOutput", "Pong"])
  }
}

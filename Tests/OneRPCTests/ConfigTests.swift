import Testing

@testable import OneRPC

private func config() -> Config {
  Config(
    methods: [.post(name: "PutNote", input: "Note", output: "Note", access: .signedIn)],
    otherTypes: [],
    pathPrefix: "v1/", schemaFolder: "Schema/", swiftFile: "Sources/API/API.generated.swift",
    kotlin: Kotlin(file: "android/Api.generated.kt", package: "app.api"), server: nil)
}

private let packageRule =
  "is not names joined by dots (app.api), each a letter then letters, digits and _, and no word Kotlin reserves"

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
    config.methods = [.post(name: "Put_Note2", input: "Note", output: "Note", access: .signedIn)]
    config.kotlin?.package = "app.my_api2"
    _ = try checked(config)
  }

  @Test(arguments: ["1Put", "_Put"])
  func aMethodNameThatBeginsWithNoLetterIsRefused(name: String) {
    var config = config()
    config.methods = [.post(name: name, input: "Note", output: "Note", access: .signedIn)]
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
    _ = try checked(config)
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

  @Test(arguments: [
    ("../shared/Schema/", "../shared/Schema/API.generated.swift"),
    ("../Schema/", "../Schema/Sub/API.generated.swift"),
    ("../", "Sources/API/API.generated.swift"),
    ("../../", "../API.generated.swift"),
    ("./", "API.generated.swift"),
  ])
  func aSwiftFileInsideASchemaFolderThatDotDotPlacesIsRefused(
    schemaFolder: String, swiftFile: String
  ) {
    var config = config()
    config.schemaFolder = schemaFolder
    config.swiftFile = swiftFile
    #expect(
      throws: Refusal(
        "swiftFile \(swiftFile) is inside schemaFolder \(schemaFolder), where it would be read as schema; write it where the server and the apps compile it"
      )
    ) {
      _ = try checked(config)
    }
  }

  @Test(arguments: [
    ("../shared/Schema/", "Sources/API/API.generated.swift"),
    ("../shared/Schema/", "shared/Schema/API.generated.swift"),
    ("Schema/", "../Schema/API.generated.swift"),
    ("../", "../../API.generated.swift"),
    ("./", "../API.generated.swift"),
  ])
  func aSwiftFileOutsideASchemaFolderThatDotDotPlacesIsTaken(
    schemaFolder: String, swiftFile: String
  )
    throws
  {
    var config = config()
    config.schemaFolder = schemaFolder
    config.swiftFile = swiftFile
    _ = try checked(config)
  }

  @Test func anAPIWithNoTypesHasItsKotlinFileToo() throws {
    var config = config()
    config.methods = []
    let written = try generated(try checked(config), sources: [:])
    #expect(
      written.keys.sorted() == ["Sources/API/API.generated.swift", "android/Api.generated.kt"])
  }

  @Test func theKotlinTargetHoldsEachPostWithItsInputAndOutput() throws {
    var config = config()
    config.methods = [
      .post(name: "PutNote", input: "PutNoteInput", output: "PutNoteOutput", access: .signedIn),
      .post(name: "Ping", input: "Extra", output: "Pong", access: .signedIn),
    ]
    let posts = try #require(try checked(config).kotlin).posts
    #expect(posts.map(\.name) == ["PutNote", "Ping"])
    #expect(posts.map(\.input) == ["PutNoteInput", "Extra"])
    #expect(posts.map(\.output) == ["PutNoteOutput", "Pong"])
  }

  @Test(arguments: [
    (
      Server(file: "", apiModule: "API"),
      "swift-onerpc: server.file is required"
    ),
    (
      Server(file: "Sources/Server/API.server.generated.swift", apiModule: ""),
      "swift-onerpc: server.apiModule is required"
    ),
    (
      Server(file: "Sources/Server/API.server.generated", apiModule: "API"),
      "swift-onerpc: server.file Sources/Server/API.server.generated does not end in .swift"
    ),
    (
      Server(file: "Sources/Server/API.server.generated.swift", apiModule: "Sources/API"),
      "swift-onerpc: server.apiModule Sources/API is not a module's name, a letter then letters, digits and _: the module that compiles swiftFile"
    ),
    (
      Server(file: "Schema/API.server.generated.swift", apiModule: "API"),
      "swift-onerpc: server.file Schema/API.server.generated.swift is inside schemaFolder Schema/, where it would be read as schema; write it where the server compiles it"
    ),
    (
      Server(file: "./Sources/Server/../API/API.generated.swift", apiModule: "API"),
      "swift-onerpc: server.file ./Sources/Server/../API/API.generated.swift is in swiftFile's folder, which the apps compile; write it in the folder of a server's module that imports API"
    ),
    (
      Server(file: "Sources/API/API.server.generated.swift", apiModule: "API"),
      "swift-onerpc: server.file Sources/API/API.server.generated.swift is in swiftFile's folder, which the apps compile; write it in the folder of a server's module that imports API"
    ),
  ])
  func aServerThatCannotBeWrittenIsRefused(server: Server, refusal: String) {
    var config = config()
    config.server = server
    #expect(throws: Refusal(String(refusal.dropFirst("swift-onerpc: ".count)))) {
      try checked(config)
    }
  }

  @Test func aServerOfAnAPIWithNoMethodIsRefused() {
    var config = config()
    config.server = Server(file: "Sources/Server/API.server.generated.swift", apiModule: "API")
    config.methods = []
    #expect(
      throws: Refusal(
        "server is set and methods is empty; the server's file holds a handler for each method, so set server to nil"
      )
    ) {
      try checked(config)
    }
  }
}

import Testing

@testable import SwiftRPC

struct WireTests {
  /// A struct of the API takes no name the generated files use for a type of their own.
  @Test func theNamesAStructCannotTakeAreTheGeneratedFilesOwn() {
    #expect(
      takenNames.sorted() == [
        "API", "APITransport", "ApiJson", "ApiTimeSerializer", "ApiTransport", "Bool", "Boolean",
        "Codable", "CodingKey",
        "CodingKeys", "Date", "Decoder", "Double", "Encoder", "Foundation", "Hashable", "Int",
        "Int64", "Json",
        "JsonDecoder", "KSerializer", "List", "Long", "PrimitiveKind", "PrimitiveSerialDescriptor",
        "Protocol", "Sendable",
        "SerialDescriptor", "SerialName", "Serializable", "String", "Type",
      ])
  }
}

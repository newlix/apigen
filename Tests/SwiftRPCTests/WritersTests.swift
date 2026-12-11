import Testing

@testable import SwiftRPC

private func field(_ name: String, _ type: FieldType) -> Field {
  Field(name: name, isEscaped: false, jsonName: name, type: type)
}

/// The two writers, given structures as values: no schema is read.
struct WritersTests {
  @Test func initFromDecoderNamesAStructWithAPIUnderEveryListAndOptional() {
    let holder = Structure(
      name: "A",
      fields: [
        field("kids", .value(.list(.structure("B")))),
        field("top", .value(.optional(.structure("B")))),
        field("slots", .value(.list(.optional(.structure("B"))))),
        field("rows", .value(.optional(.list(.structure("B"))))),
      ])
    let swift = swiftText(
      methods: [], pathPrefix: "", schemaFolder: "Schema/",
      structures: [Structure(name: "B", fields: []), holder])
    let want = """
              try self.init(
                  kids: c.decodeIfPresent([API.B].self, forKey: .kids) ?? [],
                  top: c.decodeIfPresent(API.B.self, forKey: .top),
                  slots: c.decodeIfPresent([API.B?].self, forKey: .slots) ?? [],
                  rows: c.decodeIfPresent([API.B].self, forKey: .rows)
              )

      """
    #expect(swift.contains(want), "the Swift file is\n\(swift)")
  }

  @Test func aStructWithNoFieldsIsWrittenInSwiftWithAnInitAloneAndNoExtension() {
    let swift = swiftText(
      methods: [], pathPrefix: "", schemaFolder: "Schema/",
      structures: [Structure(name: "E", fields: [])])
    let want = """
          public struct E: Codable, Hashable, Sendable {
              public init() {}
          }


      """
    #expect(swift.contains(want), "the Swift file is\n\(swift)")
    #expect(!swift.contains("extension API.E"), "the Swift file is\n\(swift)")
  }

  @Test func aTimeIsWrittenInKotlinWithTheTimeSerializer() {
    let kotlin = kotlinText(
      KotlinTarget(file: "Api.generated.kt", package: "app.api", posts: []), pathPrefix: "",
      schemaFolder: "Schema/",
      structures: [Structure(name: "A", fields: [field("due", .time), field("n", .value(.int))])])
    let want = """
      data class A(
          @SerialName("due") @Serializable(with = ApiTimeSerializer::class) val due: kotlin.time.Instant? = null,
          @SerialName("n") val n: Long = 0L,
      )

      """
    #expect(kotlin.contains(want), "the Kotlin file is\n\(kotlin)")
  }
}

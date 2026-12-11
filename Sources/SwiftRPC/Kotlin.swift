func kotlinType(_ type: FieldType) -> String {
  switch type {
  // in full, whatever the API names a type of its own
  case .time: "kotlin.time.Instant?"
  case .value(let value): kotlinType(value)
  }
}

func kotlinType(_ type: Wire) -> String {
  switch type {
  case .string: "String"
  case .bool: "Boolean"
  case .int, .int64: "Long"
  case .double: "Double"
  case .list(let inner): "List<" + kotlinType(inner) + ">"
  // Kotlin has one null: a second ? is a warning its compiler gives
  case .optional(.optional(let inner)): kotlinType(.optional(inner))
  case .optional(let inner): kotlinType(inner) + "?"
  case .structure(let name): name
  }
}

/// What a missing or null key reads as: a field the server dropped keeps its zero value in an installed app. A
/// struct with no fields is a Kotlin object, named with no call.
func kotlinDefault(_ type: FieldType, emptyStructures: Set<String>) -> String {
  switch type {
  case .value(.string): "\"\""
  case .value(.bool): "false"
  case .value(.int), .value(.int64): "0L"
  case .value(.double): "0.0"
  case .value(.list): "emptyList()"
  case .value(.optional), .time: "null"
  case .value(.structure(let name)): emptyStructures.contains(name) ? name : name + "()"
  }
}

/// A Swift name as Kotlin writes it: one of Kotlin's hard keywords goes between backticks.
func kotlinName(_ name: String) -> String {
  kotlinKeywords.contains(name) ? "`\(name)`" : name
}

let kotlinKeywords: Set<String> = [
  "as", "break", "class", "continue", "do", "else", "false", "for", "fun", "if", "in", "interface",
  "is", "null",
  "object", "package", "return", "super", "this", "throw", "true", "try", "typealias", "typeof",
  "val", "var", "when",
  "while",
]

func kotlinText(
  _ kotlin: KotlinTarget, pathPrefix: String, schemaFolder: String, structures: [Structure]
) -> String {
  let hasTime = structures.contains(where: \.hasTime)
  let emptyStructures = Set(structures.filter(\.fields.isEmpty).map(\.name))
  var out = header(schemaFolder: schemaFolder)
  out += "\npackage " + kotlin.package + "\n\n"
  out += """
    import kotlinx.serialization.KSerializer
    import kotlinx.serialization.SerialName
    import kotlinx.serialization.Serializable

    """
  if hasTime {
    out += """
      import kotlinx.serialization.descriptors.PrimitiveKind
      import kotlinx.serialization.descriptors.PrimitiveSerialDescriptor
      import kotlinx.serialization.descriptors.SerialDescriptor
      import kotlinx.serialization.encoding.Decoder
      import kotlinx.serialization.encoding.Encoder

      """
  }
  out += "import kotlinx.serialization.json.Json\n"
  if hasTime {
    out += """
      import kotlinx.serialization.json.JsonDecoder
      import kotlinx.serialization.json.jsonPrimitive
      import kotlinx.serialization.json.long

      """
  }
  out += """

    /**
     * The one Json of the wire format: a key it does not know is skipped, and a missing or null key
     * reads as the field's zero value.
     */
    val ApiJson = Json {
      ignoreUnknownKeys = true
      coerceInputValues = true
      encodeDefaults = true
    }


    """
  if hasTime {
    out += kotlinTimeSerializer
  }
  for structure in structures {
    if structure.fields.isEmpty {
      out += "@Serializable data object \(structure.name)\n\n"
      continue
    }
    out += "@Serializable\ndata class \(structure.name)(\n"
    for field in structure.fields {
      let serializer = field.type == .time ? "@Serializable(with = ApiTimeSerializer::class) " : ""
      let type = kotlinType(field.type)
      let initial = kotlinDefault(field.type, emptyStructures: emptyStructures)
      let name = kotlinName(field.name)
      out +=
        "    @SerialName(\"\(field.jsonName)\") \(serializer)val \(name): \(type) = \(initial),\n"
    }
    out += ")\n\n"
  }
  out += """
    /** What every method's path starts with, relative to the server's base URL. */
    const val API_PATH_PREFIX = "\(pathPrefix)"

    /**
     * Sends one call: POST [API_PATH_PREFIX] + method with the input as JSON, written and read with
     * [ApiJson]. An error response throws.
     */
    interface ApiTransport {
      suspend fun <I, O> post(
          method: String,
          input: I,
          inputSerializer: KSerializer<I>,
          outputSerializer: KSerializer<O>,
      ): O
    }

    """
  for post in kotlin.posts {
    let function = kotlinName(lowercasingFirst(post.name))
    out += "\nsuspend fun ApiTransport.\(function)(input: \(post.input)): \(post.output) =\n"
    out +=
      "    post(\"\(post.name)\", input, \(post.input).serializer(), \(post.output).serializer())\n"
  }
  return out
}

/// Reads and writes a time as the number of milliseconds; no time is the nullable field's own null. It reads
/// the JSON's own number: decodeLong takes a text of digits too.
private let kotlinTimeSerializer = """
  /** A time as the server writes it: the milliseconds since 1970, the rest of a time dropped. */
  object ApiTimeSerializer : KSerializer<kotlin.time.Instant> {
    override val descriptor: SerialDescriptor =
        PrimitiveSerialDescriptor("ApiTime", PrimitiveKind.LONG)

    override fun serialize(encoder: Encoder, value: kotlin.time.Instant) =
        encoder.encodeLong(value.toEpochMilliseconds())

    override fun deserialize(decoder: Decoder): kotlin.time.Instant {
      val number = (decoder as JsonDecoder).decodeJsonElement().jsonPrimitive
      require(!number.isString) { "$number is a text, not the milliseconds since 1970" }
      return kotlin.time.Instant.fromEpochMilliseconds(number.long)
    }
  }


  """

/// Opens the file: generated, and with no test of its own to add.
func header(schemaFolder: String) -> String {
  """
  // Code generated by swift-rpc from \(schemaFolder). DO NOT EDIT.
  // To change it, change \(schemaFolder) and generate again. Its wire format (JSON names, zero values for
  // missing keys, number precision, times) is tested in github.com/newlix/swift-rpc on every shape it writes:
  // add no test of it here.

  """
}

func lowercasingFirst(_ name: String) -> String {
  name.prefix(1).lowercased() + name.dropFirst()
}

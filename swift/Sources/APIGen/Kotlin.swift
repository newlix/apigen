func kotlinType(_ type: Wire) -> String {
  switch type {
  case .string: "String"
  case .bool: "Boolean"
  case .int, .int64: "Long"
  case .double: "Double"
  // in full, whatever the API names a type of its own
  case .time: "kotlin.time.Instant?"
  case .list(let inner): "List<" + kotlinType(inner) + ">"
  case .optional(let inner): kotlinType(inner) + "?"
  case .structure(let name): name
  }
}

/// What a missing or null key reads as: a field the server dropped keeps its zero value in an installed app. A
/// struct with no fields is a Kotlin object, named with no call.
func kotlinDefault(_ type: Wire, empty: Set<String>) -> String {
  switch type {
  case .string: "\"\""
  case .bool: "false"
  case .int, .int64: "0L"
  case .double: "0.0"
  case .list: "emptyList()"
  case .optional, .time: "null"
  case .structure(let name): empty.contains(name) ? name : name + "()"
  }
}

/// A Swift name as Kotlin writes it: one of Kotlin's hard keywords goes between backticks.
func kotlinName(_ name: String) -> String {
  kotlinKeywords.contains(name) ? "`\(name)`" : name
}

private let kotlinKeywords: Set<String> = [
  "as", "break", "class", "continue", "do", "else", "false", "for", "fun", "if", "in", "interface",
  "is", "null",
  "object", "package", "return", "super", "this", "throw", "true", "try", "typealias", "typeof",
  "val", "var", "when",
  "while",
]

func kotlinText(_ config: Config, package: String, structures: [Structure]) -> String {
  let withTime = structures.contains(where: \.hasTime)
  let empty = Set(structures.filter(\.fields.isEmpty).map(\.name))
  var out = header(config)
  out += "\npackage " + package + "\n\n"
  out += """
    import kotlinx.serialization.KSerializer
    import kotlinx.serialization.SerialName
    import kotlinx.serialization.Serializable

    """
  if withTime {
    out += """
      import kotlinx.serialization.descriptors.PrimitiveKind
      import kotlinx.serialization.descriptors.PrimitiveSerialDescriptor
      import kotlinx.serialization.descriptors.SerialDescriptor
      import kotlinx.serialization.encoding.Decoder
      import kotlinx.serialization.encoding.Encoder

      """
  }
  out += "import kotlinx.serialization.json.Json\n"
  if withTime {
    out += """
      import kotlinx.serialization.json.JsonDecoder
      import kotlinx.serialization.json.jsonPrimitive
      import kotlinx.serialization.json.long

      """
  }
  out += """

    /**
     * The one Json of the wire format: a key it does not know is skipped, and a missing or null key
     * reads as the field's default.
     */
    val ApiJson = Json {
      ignoreUnknownKeys = true
      coerceInputValues = true
      encodeDefaults = true
    }


    """
  if withTime {
    out += kotlinTimeSerializer
  }
  for structure in structures {
    if structure.fields.isEmpty {
      out += "@Serializable data object \(structure.name)\n\n"
      continue
    }
    out += "@Serializable\ndata class \(structure.name)(\n"
    for field in structure.fields {
      let with = field.type == .time ? "@Serializable(with = ApiTimeSerializer::class) " : ""
      let type = kotlinType(field.type)
      let initial = kotlinDefault(field.type, empty: empty)
      let name = kotlinName(field.name)
      out += "    @SerialName(\"\(field.jsonName)\") \(with)val \(name): \(type) = \(initial),\n"
    }
    out += ")\n\n"
  }
  out += """
    /** Every method's path, relative to the server's base URL. */
    const val API_PATH = "\(path(config))"

    /** Sends one call: POST [API_PATH] + method with the input as JSON. A refusal throws. */
    interface ApiTransport {
      suspend fun <I, O> call(
          method: String,
          input: I,
          inputSerializer: KSerializer<I>,
          outputSerializer: KSerializer<O>,
      ): O
    }

    """
  for method in config.methods {
    let function = kotlinName(lowerFirst(method.name))
    out += "\nsuspend fun ApiTransport.\(function)(input: \(method.input)): \(method.output) =\n"
    out +=
      "    call(\"\(method.name)\", input, \(method.input).serializer(), \(method.output).serializer())\n"
  }
  return out
}

/// Reads and writes a time as the number the server writes; the null of no time is the nullable field's own. It reads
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
func header(_ config: Config) -> String {
  """
  // Code generated by apigen from \(config.schemaDir). DO NOT EDIT.
  // The wire format of these types (JSON names, defaults for missing keys, number precision, times) is tested
  // in github.com/newlix/apigen on every shape it writes; a test of it here repeats that.

  """
}

func path(_ config: Config) -> String {
  config.pathPrefix.hasPrefix("/") ? String(config.pathPrefix.dropFirst()) : config.pathPrefix
}

func lowerFirst(_ name: String) -> String {
  name.prefix(1).lowercased() + name.dropFirst()
}

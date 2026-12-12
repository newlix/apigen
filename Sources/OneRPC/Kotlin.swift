private func kotlinType(_ type: FieldType) -> String {
  switch type {
  // in full: a struct of the API may be named Instant
  case .time: "kotlin.time.Instant?"
  case .value(let value): kotlinType(value)
  }
}

private func kotlinType(_ type: Wire) -> String {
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

private func kotlinName(_ name: String) -> String {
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
  methods: [Method], package: String, pathPrefix: String, schemaFolder: String,
  structures: [Structure]
) -> String {
  let hasTime = structures.contains(where: \.hasTime)
  let emptyStructures = Set(structures.filter(\.fields.isEmpty).map(\.name))
  var out = header(schemaFolder: schemaFolder)
  out += "\npackage " + package + "\n\n"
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

    enum class ApiVerb {
      GET,
      POST,
    }

    /**
     * One request of the API: [path] is relative to the server's base URL, and [body] is the JSON a
     * POST carries, null for a GET.
     */
    data class ApiRequest(val verb: ApiVerb, val path: String, val body: String?)

    /** What the server answered, whatever its status. */
    data class ApiResponse(val status: Int, val body: String)

    /**
     * Sends one request to the server, its verb, path and body, and returns the answer, whatever the
     * status; send throws when no answer came.
     */
    fun interface ApiTransport {
      suspend fun send(request: ApiRequest): ApiResponse
    }

    /** What a method's client function throws, besides what send threw. */
    sealed class ApiCallException(message: String, cause: Throwable?) : Exception(message, cause)

    /** The input is one JSON cannot hold (a Double that is no number); nothing was sent. */
    class ApiUnwritableInput(val method: String, cause: IllegalArgumentException) :
        ApiCallException("$method's input is not written as JSON", cause)

    /** The server answered with another status than 200. */
    class ApiRefused(val method: String, val response: ApiResponse) :
        ApiCallException("$method was answered ${response.status}: ${response.body}", null)

    /** The body of a 200 is not the method's output as JSON. */
    class ApiUnreadableOutput(
        val method: String,
        val response: ApiResponse,
        cause: IllegalArgumentException,
    ) : ApiCallException("$method's output is not read from ${response.body}", cause)

    private suspend fun <O> ApiTransport.answer(
        request: ApiRequest,
        method: String,
        serializer: KSerializer<O>,
    ): O {
      val response = send(request)
      if (response.status != 200) throw ApiRefused(method, response)
      try {
        return ApiJson.decodeFromString(serializer, response.body)
      } catch (e: IllegalArgumentException) {
        // a SerializationException is one, and the time serializer refuses a text with one
        throw ApiUnreadableOutput(method, response, e)
      }
    }

    private fun <I> body(input: I, method: String, serializer: KSerializer<I>): String =
        try {
          ApiJson.encodeToString(serializer, input)
        } catch (e: IllegalArgumentException) {
          throw ApiUnwritableInput(method, e)
        }

    """
  for method in methods {
    let function = kotlinName(lowercasingFirst(method.name))
    let path = "API_PATH_PREFIX + \"\(method.name)\""
    switch method {
    case .get(let name, let output):
      out += "\nsuspend fun ApiTransport.\(function)(): \(output) =\n"
      out +=
        "    answer(ApiRequest(ApiVerb.GET, \(path), null), \"\(name)\", \(output).serializer())\n"
    case .post(let name, let input, let output, _):
      out += "\nsuspend fun ApiTransport.\(function)(input: \(input)): \(output) =\n"
      out += "    answer(\n"
      out +=
        "        ApiRequest(ApiVerb.POST, \(path), body(input, \"\(name)\", \(input).serializer())),\n"
      out += "        \"\(name)\",\n        \(output).serializer(),\n    )\n"
    }
  }
  return out
}

/// It reads the JSON element, not decodeLong, which takes a text of digits too.
private let kotlinTimeSerializer = """
  /** A time as the server writes it: the milliseconds since 1970, a finer time written as the nearest. */
  object ApiTimeSerializer : KSerializer<kotlin.time.Instant> {
    override val descriptor: SerialDescriptor =
        PrimitiveSerialDescriptor("ApiTime", PrimitiveKind.LONG)

    override fun serialize(encoder: Encoder, value: kotlin.time.Instant) {
      val milliseconds = value.toEpochMilliseconds()
      val pastTheHalf = value.nanosecondsOfSecond % 1_000_000 >= 500_000
      encoder.encodeLong(if (pastTheHalf) milliseconds + 1 else milliseconds)
    }

    override fun deserialize(decoder: Decoder): kotlin.time.Instant {
      val number = (decoder as JsonDecoder).decodeJsonElement().jsonPrimitive
      require(!number.isString) { "$number is a text, not the milliseconds since 1970" }
      return kotlin.time.Instant.fromEpochMilliseconds(number.long)
    }
  }


  """

package apigen

import (
	"bytes"
	"fmt"
	"reflect"
	"slices"
)

func kotlinType(t reflect.Type) string {
	switch kindOf(t) {
	case kindString:
		return "String"
	case kindBool:
		return "Boolean"
	case kindInt, kindInt64:
		return "Long"
	case kindFloat64:
		return "Double"
	case kindTime:
		// in full, whatever the API names a type of its own
		return "kotlin.time.Instant?"
	case kindSlice:
		return "List<" + kotlinType(t.Elem()) + ">"
	case kindPointer:
		return kotlinType(t.Elem()) + "?"
	case kindStruct:
		return t.Name()
	case kindUnreadable:
	}
	panic(fmt.Sprintf("apigen: no Kotlin type for %v", t))
}

// kotlinDefault is what a missing or null key reads as, as swiftDefault is.
func kotlinDefault(t reflect.Type) string {
	switch kindOf(t) {
	case kindString:
		return `""`
	case kindBool:
		return "false"
	case kindInt, kindInt64:
		return "0L"
	case kindFloat64:
		return "0.0"
	case kindSlice:
		return "emptyList()"
	case kindPointer, kindTime:
		return "null"
	case kindStruct:
		if t.NumField() == 0 {
			return t.Name()
		}
		return t.Name() + "()"
	case kindUnreadable:
	}
	panic(fmt.Sprintf("apigen: no Kotlin default for %v", t))
}

func (g generator) kotlin() []byte {
	var b bytes.Buffer
	withTime := slices.ContainsFunc(g.structs, hasTime)
	b.WriteString(g.cfg.header())
	b.WriteString("\npackage " + g.cfg.KotlinPackage + "\n\n")
	b.WriteString("import kotlinx.serialization.KSerializer\nimport kotlinx.serialization.SerialName\nimport kotlinx.serialization.Serializable\n")
	if withTime {
		b.WriteString(`import kotlinx.serialization.descriptors.PrimitiveKind
import kotlinx.serialization.descriptors.PrimitiveSerialDescriptor
import kotlinx.serialization.descriptors.SerialDescriptor
import kotlinx.serialization.encoding.Decoder
import kotlinx.serialization.encoding.Encoder
`)
	}
	b.WriteString("import kotlinx.serialization.json.Json\n")
	if withTime {
		b.WriteString("import kotlinx.serialization.json.JsonDecoder\nimport kotlinx.serialization.json.jsonPrimitive\nimport kotlinx.serialization.json.long\n")
	}
	b.WriteString(`
/**
 * The one Json of the wire format: a key it does not know is skipped, and a missing or null key
 * reads as the field's default.
 */
val ApiJson = Json {
  ignoreUnknownKeys = true
  coerceInputValues = true
  encodeDefaults = true
}

`)
	if withTime {
		b.WriteString(kotlinTimeSerializer)
	}
	for _, s := range g.structs {
		if len(s.fields) == 0 {
			fmt.Fprintf(&b, "@Serializable data object %s\n\n", s.name)
			continue
		}
		fmt.Fprintf(&b, "@Serializable\ndata class %s(\n", s.name)
		for _, f := range s.fields {
			with := ""
			if kindOf(f.typ) == kindTime {
				with = "@Serializable(with = ApiTimeSerializer::class) "
			}
			fmt.Fprintf(&b, "    @SerialName(%q) %sval %s: %s = %s,\n", f.wire, with, f.name, kotlinType(f.typ), kotlinDefault(f.typ))
		}
		b.WriteString(")\n\n")
	}
	b.WriteString(`/** Every method's path, relative to the server's base URL. */
const val API_PATH = "` + g.cfg.path() + `"

/** Sends one call: POST [API_PATH] + method with the input as JSON. A refusal throws. */
interface ApiTransport {
  suspend fun <I, O> call(
      method: String,
      input: I,
      inputSerializer: KSerializer<I>,
      outputSerializer: KSerializer<O>,
  ): O
}
`)
	for _, m := range g.cfg.Methods {
		fmt.Fprintf(&b, "\nsuspend fun ApiTransport.%s(input: %s): %s =\n    call(%q, input, %s.serializer(), %s.serializer())\n",
			lowerFirst(m.Name), m.Input.Name(), m.Output.Name(), m.Name, m.Input.Name(), m.Output.Name())
	}
	return b.Bytes()
}

// kotlinTimeSerializer reads and writes a time as the number Go's Time writes; the null of no time is the nullable
// field's own. It reads the JSON's own number: decodeLong takes a text of digits too.
const kotlinTimeSerializer = `/** A time as the server writes it: the milliseconds since 1970, the rest of a time dropped. */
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

`

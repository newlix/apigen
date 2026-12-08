package apigen

import (
	"bytes"
	"fmt"
	"reflect"
	"strings"
)

func kotlinType(t reflect.Type) string {
	switch t.Kind() {
	case reflect.String:
		return "String"
	case reflect.Bool:
		return "Boolean"
	case reflect.Int64:
		return "Long"
	case reflect.Float64:
		return "Double"
	case reflect.Slice:
		return "List<" + kotlinType(t.Elem()) + ">"
	case reflect.Pointer:
		return kotlinType(t.Elem()) + "?"
	case reflect.Struct:
		return t.Name()
	}
	panic(fmt.Sprintf("apigen: no Kotlin type for %v", t))
}

// kotlinDefault is what a missing or null key reads as, as swiftDefault is.
func kotlinDefault(t reflect.Type) string {
	switch t.Kind() {
	case reflect.String:
		return `""`
	case reflect.Bool:
		return "false"
	case reflect.Int64:
		return "0L"
	case reflect.Float64:
		return "0.0"
	case reflect.Slice:
		return "emptyList()"
	case reflect.Pointer:
		return "null"
	case reflect.Struct:
		if t.NumField() == 0 {
			return t.Name()
		}
		return t.Name() + "()"
	}
	panic(fmt.Sprintf("apigen: no Kotlin default for %v", t))
}

func (g generator) kotlin() []byte {
	var b bytes.Buffer
	b.WriteString(g.cfg.header())
	b.WriteString(`
package ` + g.cfg.Kotlin.Package + `

import kotlinx.serialization.KSerializer
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json

/**
 * The one Json of the wire format: a key it does not know is skipped, and a missing or null key
 * reads as the field's default (` + g.cfg.Rules + `).
 */
val ApiJson = Json {
  ignoreUnknownKeys = true
  coerceInputValues = true
  encodeDefaults = true
}

`)
	for _, s := range g.structs {
		if len(s.fields) == 0 {
			fmt.Fprintf(&b, "@Serializable data object %s\n\n", s.name)
			continue
		}
		fmt.Fprintf(&b, "@Serializable\ndata class %s(\n", s.name)
		for _, f := range s.fields {
			fmt.Fprintf(&b, "    @SerialName(%q) val %s: %s = %s,\n", f.wire, f.name, kotlinType(f.typ), kotlinDefault(f.typ))
		}
		b.WriteString(")\n\n")
	}
	b.WriteString(`/** Every method's path, relative to ` + g.cfg.BaseURL + ` base URL. */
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

func (g generator) kotlinTest() []byte {
	var b bytes.Buffer
	b.WriteString(g.cfg.header())
	b.WriteString(`
package ` + g.cfg.Kotlin.Package + `

import java.io.File
import kotlinx.serialization.KSerializer
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonObject
import org.junit.Assert.assertEquals
import org.junit.Test

/**
 * Every wire type decodes its sample in ` + g.cfg.Fixture + ` and encodes back to the same JSON:
 * the names and types match Go's.
 */
class ApiWireTest {
  private val samples: JsonObject =
      ApiJson.parseToJsonElement(File("` + strings.Repeat("../", climb(g.cfg.Kotlin.ModuleDir)) + g.cfg.Fixture + `").readText()).jsonObject

  private val unknownKey = """{"zz_key_this_build_does_not_know":1}"""

  /** The sample of the wire type called name in the fixture file. */
  private fun sample(name: String): JsonElement = samples.getValue(name)

  /** The sample decoded with serializer and encoded back. */
  private fun <T> roundTripped(serializer: KSerializer<T>, sample: JsonElement): JsonElement =
      ApiJson.encodeToJsonElement(serializer, ApiJson.decodeFromJsonElement(serializer, sample))

  private fun <T> decoded(serializer: KSerializer<T>, json: String): T =
      ApiJson.decodeFromString(serializer, json)

  @Test
  fun everyTypeRoundTripsItsSample() {
`)
	for _, s := range g.structs {
		fmt.Fprintf(&b, "    assertEquals(%q, sample(%q), roundTripped(%s.serializer(), sample(%q)))\n", s.name, s.name, s.name, s.name)
	}
	fmt.Fprintf(&b, "    assertEquals(%d, samples.size)\n  }\n", len(g.structs))
	b.WriteString(`
  /** A key the server dropped or never sent, a null, and a key this build does not know. */
  @Test
  fun everyTypeReadsAMissingNullOrUnknownKeyAsItsDefaults() {
`)
	for _, s := range g.structs {
		fmt.Fprintf(&b, "    for (json in listOf(\"{}\", %q, unknownKey)) {\n      assertEquals(\"%s from $json\", %s, decoded(%s.serializer(), json))\n    }\n", nullObject(s), s.name, kotlinDefault(s.typ), s.name)
	}
	b.WriteString("  }\n}\n")
	return b.Bytes()
}

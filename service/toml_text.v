module service

import json2
import strings

// TOML as the edits write it (M14 step 4): values from the request's JSON,
// keys quoted where they must be, a new line in the file's own line ending.

// eol is the file's line ending: CRLF if it has one, else LF.
fn eol(text string) string {
	return if text.contains('\r\n') { '\r\n' } else { '\n' }
}

// toml_string is text as a TOML basic string, every control character
// escaped (TOML refuses them raw).
fn toml_string(text string) string {
	mut b := strings.new_builder(text.len + 2)
	b.write_u8(`"`)
	for c in text {
		match c {
			`\\` { b.write_string(r'\\') }
			`"` { b.write_string(r'\"') }
			`\n` { b.write_string(r'\n') }
			`\r` { b.write_string(r'\r') }
			`\t` { b.write_string(r'\t') }
			`\f` { b.write_string(r'\f') }
			`\b` { b.write_string(r'\b') }
			else {
				if c < 0x20 || c == 0x7f {
					b.write_string('\\u00${c.hex()}')
				} else {
					b.write_u8(c)
				}
			}
		}
	}
	b.write_u8(`"`)
	return b.str()
}

// toml_key is a key, bare where TOML allows it, else quoted.
fn toml_key(key string) string {
	bare := key != '' && key.bytes().all(it.is_letter() || it.is_digit() || it == `_` || it == `-`)
	return if bare { key } else { toml_string(key) }
}

// toml_number is a double as TOML writes it: JSON's shortest form, which
// TOML reads (a whole number as an integer).
fn toml_number(x f64) !string {
	if x != x || x > 1.7976931348623157e308 || x < -1.7976931348623157e308 {
		return refuse('a number in the file must be finite')
	}
	if x == f64(i64(x)) && x > -9.0e15 && x < 9.0e15 {
		return i64(x).str()
	}
	return json2.encode(x)
}

// toml_value is a request's JSON value as TOML: a string quoted, a number,
// true or false, an array, an object as an inline table. null has no TOML.
fn toml_value(v json2.Any) !string {
	match v {
		string {
			// reflux's reader refuses a \u escape (V's can crash on one), so a
			// control character with no escape of its own can't be written.
			if v.bytes().any(unescapable(it)) {
				return refuse("a value has a control character a flowsheet file can't hold: ${v.bytes()}")
			}
			return toml_string(v)
		}
		f64 {
			return toml_number(v)!
		}
		bool {
			return if v { 'true' } else { 'false' }
		}
		[]json2.Any {
			mut items := []string{cap: v.len}
			for x in v {
				items << toml_value(x)!
			}
			return '[${items.join(', ')}]'
		}
		map[string]json2.Any {
			if v.len == 0 {
				return '{}'
			}
			mut items := []string{cap: v.len}
			for k, x in v {
				items << '${toml_key(k)} = ${toml_value(x)!}'
			}
			return '{ ${items.join(', ')} }'
		}
		else {
			return refuse('a value must be a string, number, boolean, array or object, not ${v.json_str()}')
		}
	}
}

// unescapable is a control character TOML has no escape of its own for.
fn unescapable(c u8) bool {
	return (c < 0x20 && c !in [`\t`, `\n`, `\r`, `\f`, `\b`]) || c == 0x7f
}

// expression_name is a unit's or stream's name as an expression writes it,
// inside a TOML string opened by quote: bare if it's an identifier, else
// quoted by the quote the TOML string doesn't use.
fn expression_name(name string, quote u8) string {
	if is_identifier(name) {
		return name
	}
	return if quote == `'` { '"${name}"' } else { "'${name}'" }
}

// is_identifier is expr's rule for a bare name.
fn is_identifier(s string) bool {
	if s == '' || !s[0].is_letter() {
		return false
	}
	return s.bytes().all(it.is_letter() || it.is_digit() || it == `_`)
}

// name_problem is why a new name can't be one, or '': a name is written in
// headers, strings and expressions, so it has no quote, backslash, dot or
// control character, and no space at either end.
fn name_problem(name string) string {
	if name == '' {
		return 'a name is needed'
	}
	if name != name.trim_space() {
		return 'a name has no space at its start or end'
	}
	for c in name {
		if c < 0x20 || c == 0x7f || c in [`'`, `"`, `\\`, `.`] {
			return 'a name has no quote, backslash, dot or control character: ${toml_string(name)}'
		}
	}
	return ''
}

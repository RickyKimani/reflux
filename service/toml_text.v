module service

import flowsheet
import json2

// TOML as the edits write it (M14 step 4): values from the request's JSON,
// keys quoted where they must be, a new line in the file's own line ending.

// eol is the file's line ending: CRLF if it has one, else LF.
fn eol(text string) string {
	return if text.contains('\r\n') { '\r\n' } else { '\n' }
}

// toml_key is a key, bare where TOML allows it, else quoted.
fn toml_key(key string) string {
	bare := key != '' && key.bytes().all(it.is_letter() || it.is_digit() || it == `_` || it == `-`)
	return if bare { key } else { flowsheet.basic_string(key) }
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
			return flowsheet.basic_string(v)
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

// most_across is how long a list of tables may be and stay on its key's line.
const most_across = 100

// written_value is a key's value as a file has it: toml_value's, but for a list of
// tables too long to read across, a reconciliation's readings say, a row to each.
fn written_value(text string, v json2.Any) !string {
	across := toml_value(v)!
	if across.len > most_across && v is []json2.Any {
		if v.len > 1 {
			return in_rows(text, v) or { across }
		}
	}
	return across
}

// in_rows is a list of tables, a row to each, or none if it's of anything else.
fn in_rows(text string, list []json2.Any) ?string {
	if list.len == 0 || !list.all(it is map[string]json2.Any) {
		return none
	}
	mut rows := ['[']
	for x in list {
		rows << '    ${toml_value(x) or { return none }},'
	}
	rows << ']'
	return rows.join(eol(text))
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
			return 'a name has no quote, backslash, dot or control character: ${flowsheet.basic_string(name)}'
		}
	}
	return ''
}

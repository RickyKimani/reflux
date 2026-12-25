module service

import flowsheet
import json2
import toml

// reflux/values (M14 step 8): a document's values as JSON, read by V's TOML
// parser behind check_text, as load reads them, so the basis editors show
// what the file says without a parser of their own. Keys keep the file's
// order (json2 would sort a map's). A text that doesn't parse answers its
// last one that did, marked stale.

// toml_json writes a TOML value as JSON: tables in the file's order, each
// string escaped, a date or time as its text. A float that isn't finite
// (TOML's inf and nan) has no JSON, so it's null.
fn toml_json(a toml.Any) string {
	return match a {
		map[string]toml.Any {
			mut items := []string{cap: a.len}
			for k, v in a {
				items << '${str_json(k)}:${toml_json(v)}'
			}
			'{${items.join(',')}}'
		}
		[]toml.Any {
			'[${a.map(toml_json(it)).join(',')}]'
		}
		string {
			str_json(a)
		}
		bool {
			if a { 'true' } else { 'false' }
		}
		f64 {
			json_number(a)
		}
		f32 {
			json_number(f64(a))
		}
		i64 {
			a.str()
		}
		int {
			a.str()
		}
		u64 {
			a.str()
		}
		toml.Null {
			'null'
		}
		toml.Date, toml.Time, toml.DateTime {
			str_json(a.str())
		}
	}
}

// values_of is a text's values as JSON, or none where it doesn't parse.
fn values_of(text string) ?string {
	// check_text first: V's parser can crash on a \u escape and spin on a
	// key like 1-b (CLAUDE.md).
	flowsheet.check_text(text) or { return none }
	doc := toml.parse_text(text) or { return none }
	return toml_json(doc.to_any())
}

fn (mut s Server) values_request(params json2.Any) !string {
	uri := s.uri_of(params)!
	doc := s.docs[uri] or { return rpc_error(invalid_params, '${uri} is not open') }
	if v := values_of(doc.text) {
		s.good_values[uri] = v
		return '{"values":${v},"stale":false}'
	}
	if v := s.good_values[uri] {
		return '{"values":${v},"stale":true}'
	}
	return '{"values":null,"stale":true,"why":"the text has not parsed as TOML yet: its diagnostics say why"}'
}

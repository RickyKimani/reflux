module service

import expr
import flowsheet

// Language features (M14 step 3): semantic tokens (D11), hover, completion,
// definitions and references, and the outline. Each reads the document's
// last check (State): its spans, and what each key was read as, so a value
// is coloured, explained and completed by what its reader made of it.

// token_types and token_modifiers are the semantic tokens' legend, in
// LSP's order of indices. unitOfMeasure, definition, family, species and
// stream are reflux's own; the rest are LSP's.
pub const token_types = ['property', 'number', 'unitOfMeasure', 'keyword', 'variable', 'constant',
	'definition', 'function', 'family', 'species', 'namespace', 'operator', 'stream', 'enumMember']
pub const token_modifiers = ['reading']

const t_property = 0
const t_number = 1
const t_unit = 2
const t_keyword = 3
const t_variable = 4
const t_constant = 5
const t_definition = 6
const t_function = 7
const t_family = 8
const t_species = 9
const t_namespace = 10
const t_operator = 11
const t_stream = 12
const t_choice = 13
const m_reading = 1

// Tok is a semantic token by byte offsets.
pub struct Tok {
pub:
	start int
	end   int
	typ   int
	mods  int
}

// Content is a string value's text between its quotes: its runes as the
// file's reader decodes them, and each rune's first byte in the document,
// with the end's after the last.
struct Content {
	runes []rune
	at    []int
}

fn (c Content) str() string {
	return c.runes.string()
}

// string_content is a string value's bytes between its quotes, and whether
// it has escapes (a basic string's).
fn string_content(text string, sp Span) (int, int, bool) {
	q := text[sp.start]
	triple := sp.end - sp.start >= 6 && text[sp.start + 1] == q && text[sp.start + 2] == q
	n := if triple { 3 } else { 1 }
	mut a := sp.start + n
	b := sp.end - n
	if triple && a < b && text[a] == `\n` {
		a++
	} else if triple && a + 1 < b && text[a] == `\r` && text[a + 1] == `\n` {
		a += 2
	}
	return a, if b < a { a } else { b }, q == `"`
}

// content is a string value's runes and their bytes. An escape is one
// rune: TOML's \b \t \n \f \r \" \\ and \uXXXX \UXXXXXXXX.
fn content(text string, sp Span) Content {
	a, b, escapes := string_content(text, sp)
	mut runes := []rune{}
	mut at := []int{}
	mut i := a
	for i < b {
		at << i
		if escapes && text[i] == `\\` && i + 1 < b {
			e := text[i + 1]
			match e {
				`n` {
					runes << `\n`
					i += 2
				}
				`t` {
					runes << `\t`
					i += 2
				}
				`r` {
					runes << `\r`
					i += 2
				}
				`b` {
					runes << rune(8)
					i += 2
				}
				`f` {
					runes << rune(12)
					i += 2
				}
				`u`, `U` {
					w := if e == `u` { 4 } else { 8 }
					end := if i + 2 + w <= b { i + 2 + w } else { b }
					runes << rune(hex_value(text[i + 2..end]))
					i = end
				}
				else {
					runes << rune(e)
					i += 2
				}
			}
			continue
		}
		n := utf8_len(text[i])
		end := if i + n <= b { i + n } else { b }
		runes << text[i..end].runes()[0] or { rune(text[i]) }
		i = end
	}
	at << b
	return Content{runes, at}
}

fn hex_value(s string) int {
	mut v := 0
	for c in s {
		if !is_hex(c) {
			break
		}
		v = v * 16 + hex(c)
	}
	return v
}

// read_of is what a path was read as: its own read, or for a list's
// element its list's.
fn read_of(reads Known, path string) ?flowsheet.Read {
	if r := reads.get(path) {
		return r
	}
	if path.ends_with(']') {
		if r := reads.get(path.all_before_last('[')) {
			return r
		}
	}
	// A unit's in and out are streams, read or not: a load that stopped
	// before them still names its streams there.
	p := path.all_before('[').split('.')
	if p.len == 3 && p[0] == 'unit' && p[2] in ['in', 'out'] {
		return flowsheet.Read{
			key:  path
			kind: .stream
		}
	}
	return none
}

// definitions are the names the file's [definitions] gives.
fn definitions(spans []Span) []string {
	mut out := []string{}
	for sp in spans {
		if sp.kind == .entry && sp.depth == 0 && sp.path.starts_with('definitions.') {
			out << sp.path.all_after('definitions.')
		}
	}
	return out
}

// variable_names are the names an expression's context may have, for
// telling a name after a number from a unit, as parse does ("2 T").
fn variable_names(st &State) []string {
	mut out := ['T', 'P', 'V', 'x', 'y', 'z']
	if l := st.loaded {
		for v in l.variables.context.variables {
			out << v.name
		}
		for f in l.variables.context.families {
			out << f.name
		}
	}
	return out
}

// semantic_tokens are a document's tokens, in order.
pub fn semantic_tokens(text string, st &State) []Tok {
	spans := st.checked.spans
	defs := definitions(spans)
	known := variable_names(st)
	mut out := []Tok{}
	for sp in spans {
		if sp.kind !in [.entry, .element] {
			continue
		}
		if sp.kind == .entry && sp.keys.len > 0 {
			last := sp.keys[sp.keys.len - 1]
			parent := if sp.path.contains('.') { sp.path.all_before_last('.') } else { '' }
			pr := read_of(st.reads, parent) or { flowsheet.Read{} }
			if pr.key != '' && pr.kind == .by_species {
				out << Tok{last.start, last.end, t_species, 0}
			} else if _ := st.reads.get(sp.path) {
				out << Tok{last.start, last.end, t_property, 0}
			}
		}
		if sp.value != .text {
			continue
		}
		r := read_of(st.reads, sp.path) or { continue }
		out << value_tokens(text, sp, r.kind, defs, known)
	}
	out.sort(a.start < b.start)
	return out
}

// value_tokens are a string value's tokens, by what it was read as.
fn value_tokens(text string, sp Span, kind flowsheet.ReadAs, defs []string, known []string) []Tok {
	a, b, _ := string_content(text, sp)
	if b <= a {
		return []
	}
	return match kind {
		.stream { [Tok{a, b, t_stream, 0}] }
		.species { [Tok{a, b, t_species, 0}] }
		.choice { [Tok{a, b, t_choice, 0}] }
		.input { [Tok{a, b, t_property, 0}] }
		.quantity { quantity_tokens(content(text, sp)) }
		.expression { expression_tokens(content(text, sp), 0, -1, defs, known) }
		.equation { equation_tokens(content(text, sp), defs, known) }
		.reaction { reaction_tokens(content(text, sp)) }
		else { []Tok{} }
	}
}

// expression_tokens are expr's tokens of the runes from k to stop (-1 the
// end), in the document's bytes.
fn expression_tokens(c Content, k int, stop int, defs []string, known []string) []Tok {
	end := if stop < 0 { c.runes.len } else { stop }
	mut out := []Tok{}
	for t in expr.tokens(c.runes[k..end].string(), defs, known) {
		typ, mods := token_type(t.kind)
		out << Tok{c.at[k + t.start], c.at[k + t.end], typ, mods}
	}
	return out
}

fn token_type(k expr.TokenKind) (int, int) {
	return match k {
		.number { t_number, 0 }
		.unit { t_unit, 0 }
		.reading { t_unit, m_reading }
		.keyword { t_keyword, 0 }
		.variable { t_variable, 0 }
		.constant { t_constant, 0 }
		.definition { t_definition, 0 }
		.function { t_function, 0 }
		.family { t_family, 0 }
		.member { t_species, 0 }
		.scope { t_namespace, 0 }
		.operator { t_operator, 0 }
	}
}

// relation is where an equation's relation is, and how long: <=, >= or =.
fn relation(r []rune) (int, int) {
	for i, c in r {
		if (c == `<` || c == `>`) && i + 1 < r.len && r[i + 1] == `=` {
			return i, 2
		}
		if c == `=` {
			return i, 1
		}
	}
	return -1, 0
}

fn equation_tokens(c Content, defs []string, known []string) []Tok {
	i, n := relation(c.runes)
	if i < 0 {
		return expression_tokens(c, 0, -1, defs, known)
	}
	mut out := expression_tokens(c, 0, i, defs, known)
	out << Tok{c.at[i], c.at[i + n], t_operator, 0}
	out << expression_tokens(c, i + n, -1, defs, known)
	return out
}

// quantity_tokens are "300 K": a number, then its unit.
fn quantity_tokens(c Content) []Tok {
	r := c.runes
	mut i := 0
	for i < r.len && r[i] == ` ` {
		i++
	}
	start := i
	if i < r.len && (r[i] == `+` || r[i] == `-`) {
		i++
	}
	for i < r.len && (is_digit_rune(r[i]) || r[i] == `.`) {
		i++
	}
	if i < r.len && (r[i] == `e` || r[i] == `E`) && i + 1 < r.len
		&& (is_digit_rune(r[i + 1]) || r[i + 1] == `-` || r[i + 1] == `+`) {
		i += 2
		for i < r.len && is_digit_rune(r[i]) {
			i++
		}
	}
	if i == start {
		return []
	}
	mut out := [Tok{c.at[start], c.at[i], t_number, 0}]
	for i < r.len && r[i] == ` ` {
		i++
	}
	mut end := r.len
	for end > i && r[end - 1] == ` ` {
		end--
	}
	if end > i {
		out << Tok{c.at[i], c.at[end], t_unit, 0}
	}
	return out
}

fn is_digit_rune(c rune) bool {
	return c >= `0` && c <= `9`
}

// reaction_tokens are a chemical equation's: coefficients, species, and
// the + and the arrow between them.
fn reaction_tokens(c Content) []Tok {
	r := c.runes
	mut out := []Tok{}
	mut i := 0
	for i < r.len {
		if r[i] == ` ` || r[i] == `\t` {
			i++
			continue
		}
		start := i
		for i < r.len && r[i] != ` ` && r[i] != `\t` {
			i++
		}
		word := r[start..i].string()
		typ := if word.runes().all(it in [`+`, `=`, `<`, `>`, `-`, `→`, `⇌`, `↔`]) {
			t_operator
		} else if word.runes().all(is_digit_rune(it) || it == `.` || it == `/`) {
			t_number
		} else {
			t_species
		}
		out << Tok{c.at[start], c.at[i], typ, 0}
	}
	return out
}

// encode is LSP's relative encoding of tokens: each a line's delta, a
// start's delta on the same line, a length, a type and modifiers, in the
// session's units. A token across lines is cut at each.
pub fn encode(doc &Document, toks []Tok, enc Encoding) []int {
	mut out := []int{cap: toks.len * 5}
	mut line, mut ch := 0, 0
	for t in toks {
		mut a := t.start
		for a < t.end {
			mut b := a
			for b < t.end && doc.text[b] != `\n` {
				b++
			}
			mut e := b
			if e > a && doc.text[e - 1] == `\r` {
				e--
			}
			if e > a {
				p := doc.position_in(a, enc)
				q := doc.position_in(e, enc)
				dl := p.line - line
				dc := if dl == 0 { p.character - ch } else { p.character }
				out << dl
				out << dc
				out << q.character - p.character
				out << t.typ
				out << t.mods
				line, ch = p.line, p.character
			}
			a = b + 1
		}
	}
	return out
}

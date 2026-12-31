module service

import components
import expr
import flowsheet
import quantity

// Hover (M14 step 3, criteria 5 and 7): what's under the cursor, by what its
// reader made of it. A quantity in SI and the session's units, a unit's
// dimension, a reading's scale, a constant's value, a stream's ends, a
// compound's record and source.

// Hovered is a hover's text, in Markdown, and the bytes it's about.
pub struct Hovered {
pub:
	text  string
	start int
	end   int
}

// innermost is the entry or element whose value holds offset, the smallest,
// and whether the offset is on its key instead.
fn innermost(spans []Span, offset int) ?(Span, bool) {
	mut best := ?Span(none)
	mut on_key := false
	for sp in spans {
		if sp.kind !in [.entry, .element] {
			continue
		}
		if sp.kind == .entry && sp.keys.len > 0 {
			last := sp.keys[sp.keys.len - 1]
			if offset >= last.start && offset < last.end {
				return sp, true
			}
		}
		if offset >= sp.start && offset < sp.end {
			if b := best {
				if sp.end - sp.start < b.end - b.start {
					best = sp
				}
			} else {
				best = sp
			}
		}
	}
	if b := best {
		return b, on_key
	}
	return none
}

// header_at is the table header whose key offset is on, and which of its
// keys.
fn header_at(spans []Span, offset int) ?(Span, int) {
	for sp in spans {
		if sp.kind !in [.table, .array_table] {
			continue
		}
		for k, key in sp.keys {
			if offset >= key.start && offset < key.end {
				return sp, k
			}
		}
	}
	return none
}

fn what_read(r flowsheet.Read) string {
	if n := r.named {
		return 'a ${n.name()}'
	}
	if d := r.dim {
		return if d.eq(quantity.Dim{}) { 'a pure number' } else { with_article(d.name()) }
	}
	return match r.kind {
		.text { 'text' }
		.choice {
			if r.words.len > 0 { 'one of ${r.words.join(', ')}' } else { 'a choice' }
		}
		.stream { "a stream's name" }
		.species { 'a component' }
		.number { 'a number' }
		.boolean { 'true or false' }
		.quantity { 'a quantity with its unit' }
		.expression { 'an expression' }
		.equation { 'an equation' }
		.reaction { 'a chemical equation' }
		.input { 'a key of this file' }
		.table { 'a table' }
		.by_species { 'a value for each component' }
		.list { 'a list' }
	}
}

fn with_article(name string) string {
	return if name != '' && name[0] in [`a`, `e`, `i`, `o`, `u`] {
		'an ${name}'
	} else {
		'a ${name}'
	}
}

// hover is what to show at a byte offset of a document, if anything.
pub fn (mut s Server) hover(uri string, offset int) ?Hovered {
	doc := s.docs[uri] or { return none }
	st := s.state(uri) or { return none }
	text := doc.text
	spans := st.checked.spans
	if h, k := header_at(spans, offset) {
		return s.hover_header(st, h, k)
	}
	sp, on_key := innermost(spans, offset) or { return none }
	key := if sp.keys.len > 0 { sp.keys[sp.keys.len - 1] } else { KeyPart{} }
	r := read_of(st.reads, sp.path) or {
		if on_key {
			return Hovered{'**${key.name}**: not read here', key.start, key.end}
		}
		return none
	}
	if on_key {
		mut lines := ['**${key.name}**: ${what_read(r)}']
		if r.kind == .quantity && sp.value == .text {
			if v := s.quantity_text(content(text, sp).str(), r) {
				lines << v
			}
		}
		return Hovered{lines.join('\n\n'), key.start, key.end}
	}
	if sp.value != .text {
		return Hovered{what_read(r), sp.start, sp.end}
	}
	c := content(text, sp)
	a, b, _ := string_content(text, sp)
	match r.kind {
		.quantity {
			v := s.quantity_text(c.str(), r) or { return none }
			return Hovered{v, a, b}
		}
		.expression, .equation {
			return s.hover_expression(text, sp, r, st, offset)
		}
		.stream {
			// An open port's "" has no content to cover: its quotes, then.
			if a == b {
				return Hovered{stream_text('', st), sp.start, sp.end}
			}
			return Hovered{stream_text(c.str(), st), a, b}
		}
		.species {
			return Hovered{s.species_text(c.str(), st), a, b}
		}
		else {
			return Hovered{what_read(r), a, b}
		}
	}
}

// quantity_text is a quantity's value in SI and the session's units.
fn (s &Server) quantity_text(value string, r flowsheet.Read) ?string {
	n := r.named or { return none }
	si := quantity.parse(value, n) or { return '${n.name()}: ${err.msg()}' }
	si_text := shown(si, n, si_set)
	mine := shown(si, n, s.units)
	return if mine == si_text {
		'**${value.trim_space()}** = ${si_text}, ${with_article(n.name())}'
	} else {
		'**${value.trim_space()}** = ${si_text} = ${mine}, ${with_article(n.name())}'
	}
}

// stream_text is a stream's ends, as the last flowsheet loaded has them.
fn stream_text(name string, st &State) string {
	if name == '' {
		return '**an open port**\n\nno stream yet: name one here, or join it on the diagram, to solve'
	}
	mut lines := ['**stream ${name}**']
	l := st.loaded or { return lines[0] }
	if l.sheet.feeds.any(it.name == name) {
		lines << 'a feed'
	}
	for u in l.sheet.units {
		for i, o in u.outlets {
			if o == name {
				lines << 'from ${u.unit.name} (${u.unit.outlet_ports()[i] or { '' }})'
			}
		}
		for i, o in u.inlets {
			if o == name {
				lines << 'to ${u.unit.name} (${u.unit.inlet_ports()[i] or { '' }})'
			}
		}
	}
	if lines.len == 1 {
		lines << 'named by no unit'
	}
	return lines.join('\n\n')
}

// loop_text is a closed loop's units, on the way round, as the last flowsheet loaded
// has them.
fn loop_text(name string, st &State) string {
	what := '**closed loop ${name}**'
	l := st.loaded or { return what }
	for net in l.sheet.nets() or { return what } {
		if net.loop >= 0 && l.sheet.loops[net.loop].name == name {
			round := net.units.map(l.sheet.units[it].unit.name).join(', ')
			return '${what}\n\nround ${round}, known at ${l.sheet.loops[net.loop].stream}'
		}
	}
	return what
}

// port_word is a port's stream, or "open" for an open port.
fn port_word(stream string) string {
	return if stream == '' { '(open)' } else { stream }
}

// species_text is a compound's record: its name, CAS number and source.
fn (s &Server) species_text(name string, st &State) string {
	oils := petroleum_names(st.checked.spans)
	if x := oil_of(name, oils) {
		return s.oil_text(name, if x.tail == '' { oils[name] } else { 'cut' }, st)
	}
	db := s.db or { return '**${name}**' }
	r := db.find(name) or { return '**${name}**: ${err.msg()}' }
	return '**${r.name}** (CAS ${r.ids.cas})\n\n${source_line(r)}'
}

fn source_line(r components.Record) string {
	return if r.source != '' { 'source: ${r.source}' } else { '' }
}

fn (s &Server) hover_header(st &State, h Span, k int) ?Hovered {
	key := h.keys[k]
	top := h.keys[0].name
	if k == 1 && top in ['feed', 'estimate'] {
		return Hovered{stream_text(key.name, st), key.start, key.end}
	}
	if k == 1 && top == 'loop' {
		return Hovered{loop_text(key.name, st), key.start, key.end}
	}
	if k == 1 && top in flowsheet.petroleum_tables {
		return Hovered{s.oil_text(key.name, top, st), key.start, key.end}
	}
	if k == 1 && top == 'unit' {
		mut what := '**unit ${key.name}**'
		if l := st.loaded {
			for u in l.sheet.units {
				if u.unit.name == key.name {
					what += '\n\nin: ${u.inlets.map(port_word).join(', ')}\n\nout: ${u.outlets.map(port_word).join(', ')}'
				}
			}
		}
		return Hovered{what, key.start, key.end}
	}
	return none
}

// hover_expression explains the token of an expression under the cursor.
fn (s &Server) hover_expression(text string, sp Span, r flowsheet.Read, st &State, offset int) ?Hovered {
	c := content(text, sp)
	defs := definitions(st.checked.spans)
	found := if r.kind == .equation {
		equation_tokens(c, defs, variable_names(st))
	} else {
		expression_tokens(c, 0, -1, defs, variable_names(st))
	}
	for i, t in found {
		if offset < t.start || offset >= t.end {
			continue
		}
		word := text[t.start..t.end]
		match t.typ {
			t_number {
				// A number with its unit after it: its value in SI.
				if i + 1 < found.len && found[i + 1].typ == t_unit && found[i + 1].mods == 0 {
					u := text[found[i + 1].start..found[i + 1].end]
					if unit := quantity.unit(u) {
						x := word.f64() * unit.scale
						return Hovered{'**${word} ${u}** = ${sig(x)} ${si_unit(unit.dim)}, ${with_article(unit.dim.name())}', t.start, found[i +
							1].end}
					}
				}
				return Hovered{'**${word}**', t.start, t.end}
			}
			t_unit {
				unit := quantity.unit(word) or {
					return Hovered{'**${word}**: ${err.msg()}', t.start, t.end}
				}
				if t.mods == m_reading {
					return Hovered{"**in ${word}**: the value read on ${word}'s scale, a pure number: ${reading_formula(unit)}", t.start, t.end}
				}
				return Hovered{'**${word}**: ${with_article(unit.dim.name())}, 1 ${word} = ${sig(unit.scale)} ${si_unit(unit.dim)}', t.start, t.end}
			}
			t_keyword {
				return Hovered{"**in** reads the value before it on a unit's scale, as a pure number: (T in degC)", t.start, t.end}
			}
			t_constant {
				for k in expr.constants {
					if k.name == word {
						return Hovered{'**${word}**: ${k.about}, ${k.value} ${k.unit}'.trim_space(), t.start, t.end}
					}
				}
			}
			t_function {
				return Hovered{'**${word}**(…): ${function_about(word)}', t.start, t.end}
			}
			t_definition {
				for d in st.checked.spans {
					if d.kind == .entry && d.path == 'definitions.${word}' && d.value == .text {
						return Hovered{'**${word}** = ${content(text, d).str()}', t.start, t.end}
					}
				}
			}
			t_species {
				return Hovered{s.species_text(word.trim('\'"'), st), t.start, t.end}
			}
			t_namespace {
				return Hovered{stream_text(word.trim('\'"'), st), t.start, t.end}
			}
			t_variable {
				if l := st.loaded {
					for v in l.variables.context.variables {
						if v.name == word || v.name.ends_with('.${word}') {
							return Hovered{'**${v.name}**: ${with_article(v.dim.name())}', t.start, t.end}
						}
					}
				}
				return Hovered{'**${word}**', t.start, t.end}
			}
			else {}
		}
		return none
	}
	return none
}

// si_unit is a dimension's SI unit, as quantity names it.
fn si_unit(d quantity.Dim) string {
	for n in [quantity.Dimension.temperature, .pressure, .molar_flow, .mass_flow, .volume_flow,
		.power, .molar_enthalpy, .specific_enthalpy] {
		if d.eq(n.dim()) {
			return display_unit(si_set, n)
		}
	}
	return d.str()
}

fn reading_formula(u quantity.Unit) string {
	mut f := 'x = v'
	if u.post != 0 {
		f = 'x = (v − ${sig(u.post)})'
	}
	if u.scale != 1 {
		f += '/${sig(u.scale)}'
	}
	if u.pre != 0 {
		f += ' − ${sig(u.pre)}'
	}
	return '${f}, v in ${si_unit(u.dim)}'
}

fn function_about(name string) string {
	return match name {
		'exp' { 'e to the power of a pure number' }
		'ln' { "a pure number's natural logarithm" }
		'log10' { "a pure number's logarithm to base 10" }
		'sqrt' { 'the square root, its dimension halved' }
		'abs' { 'the absolute value' }
		else { '' }
	}
}

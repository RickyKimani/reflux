module service

// Definitions, references and the outline (M14 step 3). A name in a file is
// a stream's (a feed's header, a port's value, a dotted name's scope), a
// unit's (its header, a dotted name's scope, a key a spec varies), a
// definition's or a reaction's; each place it's written is an occurrence,
// and one of them defines it.

pub enum NameKind {
	stream
	unit
	definition
	reaction
	spec
	study
	optimize
	reconcile
	controller
	dynamic
	loop
	cut
	assay
}

// analyses are the kinds of table that name themselves alone, by their table's name:
// [study.NAME.report] is no second [study.NAME].
const analyses = {
	'spec':       NameKind.spec
	'study':      .study
	'optimize':   .optimize
	'reconcile':  .reconcile
	'controller': .controller
	'dynamic':    .dynamic
	'loop':       .loop
	'cut':        .cut
	'assay':      .assay
}

// Occurrence is a name written at bytes of the document, and whether it's
// the place that defines it.
pub struct Occurrence {
pub:
	kind    NameKind
	name    string
	start   int
	end     int
	defines bool
	tail    string // what's written after the name in the same word: a curve's cut's _2
}

// occurrences are every name the document writes, in order.
pub fn occurrences(text string, st &State) []Occurrence {
	spans := st.checked.spans
	defs := definitions(spans)
	known := variable_names(st)
	oils := petroleum_names(spans)
	mut units := map[string]bool{}
	for name in unit_names(spans) {
		units[name] = true
	}
	mut outlet_ports := map[string][]string{}
	if l := st.loaded {
		for u in l.sheet.units {
			outlet_ports[u.unit.name] = u.unit.outlet_ports()
		}
	}
	// on_outlet[k]: out[k] is a stream written on a unit's outlet port.
	mut on_outlet := map[int]bool{}
	mut out := []Occurrence{}
	for sp in spans {
		if sp.kind in [.table, .array_table] && sp.keys.len >= 2 {
			// [diagram.unit.NAME] and [diagram.stream.NAME] (step 4) name
			// what they draw.
			if sp.keys[0].name == 'diagram' && sp.keys.len >= 3
				&& sp.keys[1].name in ['unit', 'stream'] {
				key := sp.keys[2]
				kind := if sp.keys[1].name == 'unit' { NameKind.unit } else { NameKind.stream }
				out << Occurrence{
					kind:  kind
					name:  key.name
					start: key.start
					end:   key.end
				}
				continue
			}
			top := sp.keys[0].name
			if top !in ['feed', 'estimate', 'unit', 'reaction'] && top !in analyses {
				continue
			}
			key := sp.keys[1]
			kind := match top {
				'feed', 'estimate' { NameKind.stream }
				'unit' { NameKind.unit }
				'reaction' { NameKind.reaction }
				else { analyses[top] }
			}
			// [study.NAME.report] names the study [study.NAME] defines.
			whole := sp.keys.len == 2 || top !in analyses
			out << Occurrence{
				kind:    kind
				name:    key.name
				start:   key.start
				end:     key.end
				defines: whole && sp.keys[0].name != 'estimate'
			}
			continue
		}
		if sp.kind == .entry && sp.depth == 0 && sp.path.starts_with('definitions.')
			&& sp.keys.len > 0 {
			key := sp.keys[sp.keys.len - 1]
			out << Occurrence{
				kind:    .definition
				name:    key.name
				start:   key.start
				end:     key.end
				defines: true
			}
		}
		if sp.kind == .entry && oils.len > 0 && sp.keys.len > 0 && sp.path.contains('.') {
			// A key of a table by component.
			key := sp.keys.last()
			if o := oil_at(key.name, key.start, key.end, oils) {
				if holder := read_of(st.reads, sp.path.all_before_last('.')) {
					if holder.kind == .by_species {
						out << o
					}
				}
			}
		}
		if sp.kind !in [.entry, .element] || sp.value != .text {
			continue
		}
		r := read_of(st.reads, sp.path) or { continue }
		a, b, _ := string_content(text, sp)
		match r.kind {
			.stream {
				if is_outlet(sp.path, outlet_ports) {
					on_outlet[out.len] = true
				}
				out << Occurrence{
					kind:  .stream
					name:  text[a..b]
					start: a
					end:   b
				}
			}
			.choice {
				if sp.path.ends_with('.reaction') {
					out << Occurrence{
						kind:  .reaction
						name:  text[a..b]
						start: a
						end:   b
					}
				}
			}
			.species {
				if o := oil_at(text[a..b], a, b, oils) {
					out << o
				}
			}
			.input {
				// unit.cooler.outlet_T names the unit cooler, and
				// controller.level.set_point, in a run, the controller level.
				c := content(text, sp)
				v := c.str()
				p := v.split('.')
				if p.len >= 3 && p[0] in ['unit', 'feed', 'controller', 'loop', 'cut', 'assay'] {
					from := p[0].len + 1
					of := match p[0] {
						'unit' { NameKind.unit }
						'feed' { NameKind.stream }
						'loop' { NameKind.loop }
						'cut' { NameKind.cut }
						'assay' { NameKind.assay }
						else { NameKind.controller }
					}
					out << Occurrence{
						kind:  of
						name:  p[1]
						start: c.at[from]
						end:   c.at[from + p[1].runes().len]
					}
				}
				// feed.crude.molar_flows.naphtha names a component too.
				last := p.last()
				if p.len >= 4 {
					from := c.runes.len - last.runes().len
					if o := oil_at(last, c.at[from], c.at[c.runes.len], oils) {
						out << o
					}
				}
			}
			.list {
				if sp.kind == .element && sp.path.all_before_last('[').ends_with('.reactions') {
					out << Occurrence{
						kind:  .reaction
						name:  text[a..b]
						start: a
						end:   b
					}
				}
			}
			.expression, .equation {
				c := content(text, sp)
				found := if r.kind == .equation {
					equation_tokens(c, defs, known)
				} else {
					expression_tokens(c, 0, -1, defs, known)
				}
				for t in found {
					word := text[t.start..t.end]
					if t.typ == t_namespace {
						name := word.trim('\'"')
						kind := if units[name] { NameKind.unit } else { NameKind.stream }
						out << Occurrence{
							kind:  kind
							name:  name
							start: t.start
							end:   t.end
						}
					} else if t.typ == t_definition {
						out << Occurrence{
							kind:  .definition
							name:  word
							start: t.start
							end:   t.end
						}
					} else if t.typ == t_species {
						if o := oil_at(word.trim('\'"'), t.start, t.end, oils) {
							out << o
						}
					}
				}
			}
			else {}
		}
	}
	// A stream no feed defines is defined at the outlet that makes it.
	if l := st.loaded {
		mut made := map[string]bool{}
		for u in l.sheet.units {
			for o in u.outlets {
				made[o] = true
			}
		}
		mut defined := map[string]bool{}
		for o in out {
			if o.defines && o.kind == .stream {
				defined[o.name] = true
			}
		}
		for i, o in out {
			if o.kind == .stream && !defined[o.name] && made[o.name] && on_outlet[i] {
				out[i] = Occurrence{
					...o
					defines: true
				}
				defined[o.name] = true
			}
		}
	}
	return out
}

// is_outlet is whether a value's path is a unit's outlet port: out, or
// one of the loaded unit's outlet ports.
fn is_outlet(path string, outlet_ports map[string][]string) bool {
	p := path.split('.')
	if p.len < 3 || p[0] != 'unit' {
		return false
	}
	port := p[2].all_before('[')
	return port == 'out' || port in outlet_ports[p[1]]
}

fn unit_names(spans []Span) []string {
	mut out := []string{}
	for sp in spans {
		if sp.kind == .table && sp.keys.len == 2 && sp.keys[0].name == 'unit' {
			out << sp.keys[1].name
		}
	}
	return out
}

// occurrence_at is the name at a byte offset, if one's written there.
fn occurrence_at(all []Occurrence, offset int) ?Occurrence {
	for o in all {
		if offset >= o.start && offset < o.end {
			return o
		}
	}
	// The end of a name, as a cursor just after it.
	for o in all {
		if offset == o.end {
			return o
		}
	}
	return none
}

// definition_of is where the name at an offset is defined.
pub fn (mut s Server) definition_of(uri string, offset int) ?Occurrence {
	doc := s.docs[uri] or { return none }
	st := s.state(uri) or { return none }
	all := occurrences(doc.text, st)
	o := occurrence_at(all, offset) or { return none }
	for d in all {
		if d.defines && d.kind == o.kind && d.name == o.name {
			return d
		}
	}
	return none
}

// references_of are where the name at an offset is written, its definition
// too if asked.
pub fn (mut s Server) references_of(uri string, offset int, declaration bool) []Occurrence {
	doc := s.docs[uri] or { return [] }
	st := s.state(uri) or { return [] }
	all := occurrences(doc.text, st)
	o := occurrence_at(all, offset) or { return [] }
	return all.filter(it.kind == o.kind && it.name == o.name && (declaration || !it.defines))
}

// Symbol is one row of the outline: a group, a table or an entry within it.
pub struct Symbol {
pub:
	name     string
	detail   string
	kind     int // LSP's SymbolKind
	start    int
	end      int
	sel_from int
	sel_to   int
pub mut:
	children []Symbol
}

const s_namespace = 3
const s_class = 5
const s_field = 8
const s_function = 12
const s_variable = 13
const s_object = 19
const s_event = 24

// sections are the model tree's three (D8), and settings.
const sections = ['Basis', 'Flowsheet', 'Analysis', 'Settings']

// section_of is where a table goes among them.
fn section_of(top string) int {
	return match top {
		'components', 'cut', 'assay', 'model', 'transport', 'reaction', 'site', 'definitions' { 0 }
		'feed', 'loop', 'estimate', 'unit' { 1 }
		'controller', 'spec', 'study', 'optimize', 'reconcile', 'dynamic', 'fit' { 2 }
		else { 3 }
	}
}

fn symbol_kind(top string) int {
	return match top {
		'unit' { s_class }
		'feed', 'loop', 'estimate', 'cut', 'assay' { s_object }
		'reaction' { s_event }
		'definitions' { s_variable }
		'controller', 'spec', 'study', 'optimize', 'reconcile', 'dynamic', 'fit' { s_function }
		else { s_namespace }
	}
}

// outline is the document's tables in the model tree's sections, each with
// its name, a unit's type as its detail.
pub fn outline(text string, st &State) []Symbol {
	spans := st.checked.spans
	mut types := map[string]string{}
	for sp in spans {
		if sp.kind == .entry && sp.value == .text && sp.path.starts_with('unit.')
			&& sp.path.ends_with('.type') && sp.path !in types {
			types[sp.path] = content(text, sp).str()
		}
	}
	mut groups := [4][]Symbol{}
	for sp in spans {
		if sp.kind !in [.table, .array_table] || sp.keys.len == 0 {
			continue
		}
		top := sp.keys[0].name
		g := section_of(top)
		key := sp.keys[sp.keys.len - 1]
		mut detail := ''
		if top == 'unit' && sp.keys.len == 2 {
			detail = types['${sp.path}.type']
		}
		name := if sp.keys.len >= 2 { sp.keys[1..].map(it.name).join('.') } else { top }
		mut sym := Symbol{
			name:     name
			detail:   detail
			kind:     if sp.keys.len >= 2 { symbol_kind(top) } else { s_namespace }
			start:    sp.whole_start
			end:      trimmed_end(text, sp.whole_start, sp.whole_end)
			sel_from: key.start
			sel_to:   key.end
		}
		// A table's own entries, as fields: [definitions], [components].
		if sp.keys.len == 1 {
			for e in spans {
				if e.kind == .entry && e.depth == 0 && e.path.starts_with(sp.path + '.')
					&& e.keys.len > 0 && e.start >= sp.whole_start && e.end <= sp.whole_end {
					k := e.keys[e.keys.len - 1]
					sym.children << Symbol{
						name:     e.path.all_after(sp.path + '.')
						kind:     s_field
						start:    e.whole_start
						end:      trimmed_end(text, e.whole_start, e.whole_end)
						sel_from: k.start
						sel_to:   k.end
					}
				}
			}
		}
		groups[g] << sym
	}
	mut out := []Symbol{}
	for g in 0 .. 4 {
		if groups[g].len == 0 {
			continue
		}
		first := groups[g][0]
		mut end := first.end
		for c in groups[g] {
			if c.end > end {
				end = c.end
			}
		}
		out << Symbol{
			name:     sections[g]
			kind:     s_namespace
			start:    first.start
			end:      end
			sel_from: first.sel_from
			sel_to:   first.sel_to
			children: groups[g]
		}
	}
	return out
}

// trimmed_end is a range's end without its trailing blank lines.
fn trimmed_end(text string, start int, end int) int {
	mut e := end
	for e > start && (text[e - 1] == `\n` || text[e - 1] == `\r` || text[e - 1] == ` `
		|| text[e - 1] == `\t`) {
		e--
	}
	return e
}

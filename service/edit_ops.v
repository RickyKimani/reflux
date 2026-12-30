module service

import json2
import flowsheet

// reflux/edit's operations (M14 step 4). Each reads the spans of the text as
// the operations before it left it, and makes its change through
// Editing.change. A key is a JSON array of names, an index after an
// array's name: ["unit", "cooler", "outlet_T"], ["model", "pairs", 1, "a"].

// Part is one part of a key: a name, or an index into the array before it.
struct Part {
	name  string
	index int = -1
}

fn parts_of(op json2.Any, key string) ![]Part {
	v := field(op, key) or { return refuse('${key} is missing') }
	if v is []json2.Any {
		mut out := []Part{cap: v.len}
		for x in v {
			if x is string {
				if x == '' {
					return refuse('${key} has an empty name')
				}
				out << Part{
					name: x
				}
			} else if n := as_int(x) {
				if out.len == 0 || n < 0 || out.last().index >= 0 {
					return refuse("${key}: an index follows an array's name, and is 0 or more")
				}
				out << Part{
					index: n
				}
			} else {
				return refuse('${key} is a list of names and indexes')
			}
		}
		if out.len == 0 {
			return refuse('${key} is empty')
		}
		return out
	}
	return refuse('${key} is a list of names and indexes, as ["unit", "cooler", "outlet_T"]')
}

fn names_parts(names ...string) []Part {
	return names.map(Part{
		name: it
	})
}

// path_text is a key as spans name it: unit.cooler.outlet_T, model.pairs[1].
fn path_text(parts []Part) string {
	mut b := ''
	for p in parts {
		if p.index >= 0 {
			b += '[${p.index}]'
		} else {
			b = if b == '' { p.name } else { b + '.' + p.name }
		}
	}
	return b
}

// header_text is a table's key as its header writes it, indexes left out.
fn header_text(parts []Part) string {
	return parts.filter(it.index < 0).map(toml_key(it.name)).join('.')
}

// Lookups in spans.

fn header_span(spans []Span, path string) ?Span {
	for sp in spans {
		if sp.kind in [.table, .array_table] && sp.path == path {
			return sp
		}
	}
	return none
}

fn value_span(spans []Span, path string) ?Span {
	for sp in spans {
		if sp.kind in [.entry, .element] && sp.path == path {
			return sp
		}
	}
	return none
}

// item_start is where an entry or element begins: its key, or its value.
fn item_start(sp Span) int {
	return if sp.kind == .entry && sp.keys.len > 0 { sp.keys[0].start } else { sp.start }
}

// kids_of are the entries or elements directly inside a container (an
// array or inline table's span) or a table (a header's span), in order.
fn kids_of(spans []Span, c Span) []Span {
	mut out := []Span{}
	if c.kind in [.table, .array_table] {
		for sp in spans {
			if sp.kind == .entry && sp.depth == 0 && sp.start > c.end && sp.start < c.whole_end {
				out << sp
			}
		}
		return out
	}
	for sp in spans {
		if sp.kind in [.entry, .element] && sp.depth == c.depth + 1 && sp.start > c.start
			&& sp.end < c.end {
			out << sp
		}
	}
	return out
}

// container is the array or inline table an entry or element is in.
fn container(spans []Span, sp Span) ?Span {
	for c in spans {
		if c.kind in [.entry, .element] && c.value in [.array, .inline_table]
			&& c.depth == sp.depth - 1 && c.start < sp.start && c.end > sp.end {
			return c
		}
	}
	return none
}

// remove_item takes an entry or element out: a table's entry with its lines,
// one in an array or inline table with the comma between it and the next
// (or the one before, if it's the last).
fn remove_item(spans []Span, sp Span) TextEdit {
	if sp.kind == .entry && sp.depth == 0 {
		return TextEdit{sp.whole_start, sp.whole_end, ''}
	}
	c := container(spans, sp) or { return TextEdit{item_start(sp), sp.end, ''} }
	kids := kids_of(spans, c)
	if kids.len == 1 {
		return TextEdit{c.start + 1, c.end - 1, ''}
	}
	k := kids.map(it.start).index(sp.start)
	if k + 1 < kids.len {
		return TextEdit{item_start(sp), item_start(kids[k + 1]), ''}
	}
	return TextEdit{kids[k - 1].end, sp.end, ''}
}

// insert_item puts an item into an array or inline table at its k-th place.
fn insert_item(text string, spans []Span, c Span, k int, item string) TextEdit {
	kids := kids_of(spans, c)
	if kids.len == 0 {
		inner := if c.value == .inline_table { ' ${item} ' } else { item }
		return TextEdit{c.start + 1, c.end - 1, inner}
	}
	starts := kids.map(item_start(it))
	indent, apart := own_rows(text, starts)
	nl := eol(text)
	if k < kids.len {
		return TextEdit{starts[k], starts[k], if apart {
			'${item},${nl}${indent}'
		} else {
			'${item}, '
		}}
	}
	end := kids.last().end
	if !apart {
		return TextEdit{end, end, ', ${item}'}
	}
	next := line_after(text, end)
	if next >= c.end {
		return TextEdit{end, end, ',${nl}${indent}${item}'}
	}
	// Below its line, so that what's said after it there stays beside it.
	rest := text[end..next]
	if rest.trim_left(' \t').starts_with(',') {
		return TextEdit{next, next, '${indent}${item},${nl}'}
	}
	return TextEdit{end, next, ',${rest}${indent}${item}${nl}'}
}

// own_rows is whether each of a list's items begins a line of its own, and how far in
// the last one does.
fn own_rows(text string, starts []int) (string, bool) {
	mut indent := ''
	for at in starts {
		from := if k := text[..at].last_index('\n') { k + 1 } else { 0 }
		indent = text[from..at]
		if indent.trim_space() != '' {
			return '', false
		}
	}
	return indent, true
}

// line_after is the start of the line after offset i's.
fn line_after(text string, i int) int {
	k := text.index_after('\n', i) or { return text.len }
	return k + 1
}

// insert_lines puts whole lines in at a line's start, or at the text's end
// after a newline if it has none.
fn insert_lines(text string, at int, lines string) TextEdit {
	if at > 0 && text[at - 1] != `\n` {
		return TextEdit{at, at, eol(text) + lines}
	}
	return TextEdit{at, at, lines}
}

// entry_place is where a new entry goes in a table: after its last.
fn entry_place(text string, spans []Span, h Span) int {
	mut at := line_after(text, h.end)
	for sp in kids_of(spans, h) {
		if sp.whole_end > at {
			at = sp.whole_end
		}
	}
	return at
}

// The order of the file's tables, as flowsheet's write keeps it, [diagram]
// last (D6).
const table_order = ['components', 'cut', 'assay', 'model', 'transport', 'solver', 'definitions',
	'feed', 'loop', 'estimate', 'unit', 'site', 'reaction', 'spec', 'study', 'optimize', 'reconcile',
	'controller', 'dynamic', 'diagram.unit', 'diagram.stream']

fn group_rank(path string) int {
	for k, g in table_order {
		if path == g || path.starts_with(g + '.') || path.starts_with(g + '[') {
			return k
		}
	}
	return table_order.len
}

fn table_group(parts []Part) string {
	if parts[0].name == 'diagram' && parts.len > 1 {
		return 'diagram.${parts[1].name}'
	}
	return parts[0].name
}

// table_place is where a new table goes: before the first of its own
// sub-tables ([study.s] before [study.s.report], since V's parser refuses
// it after), else after the last of its own (an array table's own, or its
// parent's), else of its group, else before the first of a later group,
// else at the end.
fn table_place(text string, spans []Span, parts []Part, array bool) int {
	if !array {
		own := path_text(parts) + '.'
		for sp in spans {
			if sp.kind in [.table, .array_table] && sp.path.starts_with(own) {
				return sp.whole_start
			}
		}
	}
	mut wants := []string{}
	if parts.len > 1 {
		wants << path_text(parts.filter(it.index < 0))
		wants << path_text(parts[..parts.len - 1].filter(it.index < 0))
	}
	wants << table_group(parts)
	for want in wants {
		mut at := -1
		for sp in spans {
			if sp.kind in [.table, .array_table] && (sp.path == want
				|| sp.path.starts_with(want + '.') || sp.path.starts_with(want + '[')) {
				at = sp.whole_end
			}
		}
		if at >= 0 {
			return at
		}
	}
	rank := group_rank(table_group(parts))
	for sp in spans {
		if sp.kind in [.table, .array_table] && group_rank(sp.path) > rank {
			return sp.whole_start
		}
	}
	return text.len
}

// new_table is a table's lines put in at its place, set apart by a blank
// line.
fn new_table(text string, spans []Span, parts []Part, array bool, entries []string) TextEdit {
	nl := eol(text)
	h := header_text(parts)
	mut body := if array { '[[${h}]]${nl}' } else { '[${h}]${nl}' }
	for x in entries {
		body += x + nl
	}
	at := table_place(text, spans, parts, array)
	if at < text.len {
		return TextEdit{at, at, body + nl}
	}
	mut lead := ''
	if text.len > 0 && !text.ends_with('\n') {
		lead = nl + nl
	} else if text.len > 0 && !text.ends_with('\n\n') && !text.ends_with('\n\r\n') {
		lead = nl
	}
	return TextEdit{at, at, lead + body}
}

// nested is `rest = value`, the rest of a key nested as inline tables.
fn nested(rest []Part, value string) !string {
	if rest.any(it.index >= 0) {
		return refuse("an element of an array that isn't there yet")
	}
	mut v := value
	for k := rest.len - 1; k >= 1; k-- {
		v = '{ ${toml_key(rest[k].name)} = ${v} }'
	}
	return '${toml_key(rest[0].name)} = ${v}'
}

// named_tables are the tables each of whose own has a name, [feed.NAME].
const named_tables = ['cut', 'assay', 'feed', 'loop', 'estimate', 'unit', 'site', 'reaction', 'spec',
	'study', 'optimize', 'reconcile', 'controller', 'dynamic']

// table_depth is how many of a key's parts a new table for it takes: one for
// [model] and the like, two for [unit.NAME], three for [diagram.unit.NAME].
fn table_depth(parts []Part) int {
	first := parts[0].name
	return if first == 'diagram' {
		3
	} else if first in named_tables || (first == 'model' && parts.len >= 3) {
		2
	} else {
		1
	}
}

// set_text sets a key's value to TOML text: in place if it's there, else a
// new entry in the nearest table or inline table holding it, else in a new
// table.
fn (mut e Editing) set_text(parts []Part, value string) ! {
	spans := scan(e.text) or { return refuse("the file doesn't scan: ${err.msg()}") }
	path := path_text(parts)
	if sp := value_span(spans, path) {
		e.change([TextEdit{sp.start, sp.end, value}])
		return
	}
	if _ := header_span(spans, path) {
		return refuse('${path} is a table: set its keys')
	}
	if parts.last().index >= 0 {
		// An element: the array's next.
		array := path_text(parts[..parts.len - 1])
		c := value_span(spans, array) or { return refuse('the file has no ${array}') }
		if c.value != .array {
			return refuse("${array} isn't an array")
		}
		n := kids_of(spans, c).len
		if parts.last().index != n {
			return refuse('${array} has ${n} elements: ${parts.last().index} is past the next')
		}
		e.change([insert_item(e.text, spans, c, n, value)])
		return
	}
	for j := parts.len - 1; j >= 1; j-- {
		up := path_text(parts[..j])
		if h := header_span(spans, up) {
			at := entry_place(e.text, spans, h)
			rest := parts[j..]
			// Beside dotted keys of the same table (report.gas), one more.
			own := path_text(parts[..j + 1]) + '.'
			dotted := rest.all(it.index < 0)
				&& spans.any(it.kind == .entry && it.depth == 0 && it.path.starts_with(own))
			line := if dotted {
				'${rest.map(toml_key(it.name)).join('.')} = ${value}'
			} else {
				nested(rest, value)!
			}
			e.change([insert_lines(e.text, at, line + eol(e.text))])
			return
		}
		if c := value_span(spans, up) {
			if c.value != .inline_table {
				return refuse("${up} isn't a table")
			}
			item := nested(parts[j..], value)!
			e.change([insert_item(e.text, spans, c, kids_of(spans, c).len, item)])
			return
		}
	}
	if parts.len < 2 {
		return refuse('the file has no ${path}')
	}
	d := if table_depth(parts) < parts.len { table_depth(parts) } else { parts.len - 1 }
	if parts[..d].any(it.index >= 0) {
		return refuse('the file has no ${path_text(parts[..d])}')
	}
	e.change([new_table(e.text, spans, parts[..d], false, [nested(parts[d..], value)!])])
}

// next_table puts a row after the last of a list written as tables of its
// own ([[study.s.vary]]), as one more of them. It says whether the list is
// written so.
fn (mut e Editing) next_table(parts []Part, row map[string]json2.Any) !bool {
	at := parts.last().index
	if at < 0 {
		return false
	}
	spans := scan(e.text) or { return refuse("the file doesn't scan: ${err.msg()}") }
	list := parts[..parts.len - 1]
	path := path_text(list)
	n := spans.filter(it.kind == .array_table && it.path.starts_with(path + '[')).len
	if n == 0 || at < n {
		return false
	}
	if at > n {
		return refuse('${path} has ${n} elements: ${at} is past the next')
	}
	mut entries := []string{cap: row.len}
	for k, x in row {
		entries << '${toml_key(k)} = ${toml_value(x)!}'
	}
	e.change([new_table(e.text, spans, list, true, entries)])
	return true
}

// remove_key takes a key out: a table with its sub-tables, or an entry or
// element. It says whether there was one.
fn (mut e Editing) remove_key(path string) !bool {
	spans := scan(e.text) or { return refuse("the file doesn't scan: ${err.msg()}") }
	if _ := header_span(spans, path) {
		mut edits := []TextEdit{}
		for sp in spans {
			if sp.kind in [.table, .array_table] && (sp.path == path
				|| sp.path.starts_with(path + '.') || sp.path.starts_with(path + '[')) {
				edits << TextEdit{sp.whole_start, sp.whole_end, ''}
			}
		}
		e.change(edits)
		return true
	}
	if sp := value_span(spans, path) {
		e.change([remove_item(spans, sp)])
		return true
	}
	return false
}

// add: table, values (an object), and array for an array table [[...]].
fn (mut s Server) op_add(mut e Editing, op json2.Any) ! {
	parts := parts_of(op, 'table')!
	if parts.any(it.index >= 0) {
		return refuse('table names a table, with no index')
	}
	array := if a := field(op, 'array') { a is bool && a } else { false }
	if !array && parts.len >= 2 && (parts[0].name in named_tables || parts[0].name == 'model') {
		why := name_problem(parts[1].name)
		if why != '' {
			return refuse(why)
		}
	}
	spans := scan(e.text) or { return refuse("the file doesn't scan: ${err.msg()}") }
	path := path_text(parts)
	if !array {
		if _ := header_span(spans, path) {
			return refuse("there's already a [${header_text(parts)}]")
		}
		if _ := value_span(spans, path) {
			return refuse('the file already has ${path}')
		}
		if parts[0].name in ['feed', 'unit'] && parts.len == 2 {
			// A feed and a unit's outlet are both streams, and a unit and a
			// stream share expressions' names.
			for sp in spans {
				if sp.kind == .table && sp.keys.len == 2 && sp.keys[0].name in ['feed', 'unit']
					&& sp.keys[1].name == parts[1].name {
					return refuse("there's already a ${sp.keys[0].name} ${parts[1].name}")
				}
			}
		}
	}
	mut entries := []string{}
	if v := field(op, 'values') {
		if v is map[string]json2.Any {
			for k, x in v {
				entries << '${toml_key(k)} = ${written_value(e.text, x)!}'
			}
			if parts.len == 2 && parts[0].name == 'unit' {
				e.joined << taken_by(v)
			}
		} else if v !is json2.Null {
			return refuse('values is an object of keys and their values')
		}
	}
	e.change([new_table(e.text, spans, parts, array, entries)])
}

// taken_by are the streams a new unit's table takes.
fn taken_by(values map[string]json2.Any) []string {
	mut out := []string{}
	mut ports := ['in', 'hot_in', 'cold_in']
	// A column's feeds are ports of their own names.
	if feeds := values['feeds'] {
		if feeds is map[string]json2.Any {
			ports << feeds.keys()
		}
	}
	for key in ports {
		x := values[key] or { continue }
		if x is []json2.Any {
			out << x.map(it.str())
		} else if x is string {
			out << x
		}
	}
	return out
}

// remove: key, a table (with its sub-tables, and a unit's or feed's place on
// the diagram) or an entry or element.
fn (mut s Server) op_remove(mut e Editing, op json2.Any) ! {
	parts := parts_of(op, 'key')!
	path := path_text(parts)
	mut gone := []string{}
	if parts.len == 2 && parts[0].name in ['unit', 'feed'] {
		name := parts[1].name
		st := s.state_of(mut e)
		if parts[0].name == 'feed' {
			gone << name
		} else if l := st.loaded {
			for u in l.sheet.units {
				if u.unit.name == name {
					gone << u.outlets
				}
			}
		}
	}
	if !e.remove_key(path)! {
		return refuse('the file has no ${path}')
	}
	if parts.len == 2 && parts[0].name == 'unit' {
		e.remove_key('diagram.unit.${parts[1].name}')!
	}
	for name in gone {
		e.remove_key('diagram.stream.${name}')!
	}
}

// in_its_style is a value written as the one its key has: a list of tables that's a row to
// each stays so however short, and one along a line longer than reflux would write stays
// along it, since that's how whoever wrote the file wants it.
fn (e Editing) in_its_style(path string, v json2.Any) !string {
	if spans := scan(e.text) {
		if sp := value_span(spans, path) {
			had := e.text[sp.start..sp.end]
			if had.contains('\n') {
				if v is []json2.Any {
					return in_rows(e.text, v) or { toml_value(v)! }
				}
			} else if had.len > most_across {
				return toml_value(v)
			}
		}
	}
	return written_value(e.text, v)
}

// set: key, value (null takes the key out), and prune: the keys of its
// table the file then doesn't read are taken out (a model's family changed).
fn (mut s Server) op_set(mut e Editing, op json2.Any) ! {
	parts := parts_of(op, 'key')!
	v := given(op, 'value') or { return refuse('value is missing: null takes the key out') }
	if v is json2.Null {
		e.remove_key(path_text(parts))!
	} else {
		apart := if v is map[string]json2.Any { e.next_table(parts, v)! } else { false }
		if !apart {
			e.set_text(parts, e.in_its_style(path_text(parts), v)!)!
		}
		e.set << path_text(parts)
	}
	if p := field(op, 'prune') {
		if p is bool && p && parts.len >= 2 {
			e.prune << path_text(parts[..parts.len - 1])
		}
	}
}

// input: key, one of `reflux/inputs`' (unit.valve.outlet_P), and value, in
// SI: its number written where the file has it, in the unit the file writes
// it in. An optimum put in the flowsheet is one of these for each input
// (M15's D19).
fn (mut s Server) op_input(mut e Editing, op json2.Any) ! {
	key := need_string(op, '', 'key') or { return refuse(err.msg()) }
	given_ := given(op, 'value') or { return refuse('value is missing') }
	value := if given_ is f64 {
		given_
	} else {
		return refuse('value is a number, in SI')
	}
	st := s.state_of(mut e)
	l := st.loaded or { return refuse(not_loaded(st)) }
	i := l.input(key) or {
		return refuse(if err is flowsheet.FlowsheetError { err.reason } else { err.msg() })
	}
	mut parts := names_parts(i.table, i.name)
	for step in i.path.split('.') {
		parts << Part{
			name: step.all_before('[')
		}
		if step.contains('[') {
			parts << Part{
				index: step.all_after('[').all_before(']').int()
			}
		}
	}
	text := i.text_at(value)
	pure := text.bytes().all(it.is_digit() || it in [`+`, `-`, `.`, `e`])
	e.set_text(parts, if pure { text } else { flowsheet.basic_string(text) })!
}

// connect: unit, port, stream, and index for a port written as a list (in
// = ["a", "b"]), its place there. A stream of "" opens the port (format 9:
// M14, the owner's notes of 2026-12-23).
fn (mut s Server) op_connect(mut e Editing, op json2.Any) ! {
	unit := need_string(op, '', 'unit') or { return refuse(err.msg()) }
	port := need_string(op, '', 'port') or { return refuse(err.msg()) }
	stream := need_string(op, '', 'stream') or { return refuse(err.msg()) }
	why := if stream == '' { '' } else { name_problem(stream) }
	if why != '' {
		return refuse(why)
	}
	spans := scan(e.text) or { return refuse("the file doesn't scan: ${err.msg()}") }
	if _ := header_span(spans, 'unit.${unit}') {
	} else {
		return refuse("there's no unit ${unit}")
	}
	mut parts := names_parts('unit', unit, port)
	if x := field(op, 'index') {
		n := as_int(x) or { return refuse('index is a whole number') }
		parts << Part{
			index: n
		}
	}
	// A splitter's outlet with a flow of its own (M7's D18) is named by its
	// stream there: the flow stays the outlet's, whatever stream it makes.
	if was := value_span(spans, path_text(parts)) {
		old := e.text[was.start..was.end].trim('"\'')
		for sp in spans {
			if sp.kind == .entry && sp.path == 'unit.${unit}.flows.${old}' {
				k := sp.keys.last()
				e.change([TextEdit{k.start, k.end, toml_key(stream)}])
				break
			}
		}
	}
	e.set_text(parts, flowsheet.basic_string(stream))!
	if stream != '' {
		e.joined << stream
	}
}

// move (unit or stream, at), flip (unit, flip) and bends (stream, bends):
// the diagram's table (D6), the file's format moved to 9 if it's older.
fn (mut s Server) op_draw(mut e Editing, op json2.Any, kind string) ! {
	spans := scan(e.text) or { return refuse("the file doesn't scan: ${err.msg()}") }
	unit := if u := field(op, 'unit') { u.str() } else { '' }
	stream := if x := field(op, 'stream') { x.str() } else { '' }
	if (unit == '') == (stream == '') || (kind == 'flip' && unit == '')
		|| (kind == 'bends' && stream == '') {
		return refuse(match kind {
			'move' { 'move takes a unit or a stream' }
			'flip' { 'flip takes a unit' }
			else { 'bends takes a stream' }
		})
	}
	if unit != '' {
		if _ := header_span(spans, 'unit.${unit}') {
		} else {
			return refuse("there's no unit ${unit}")
		}
	} else {
		st := s.state_of(mut e)
		if stream !in occurrences(e.text, st).filter(it.kind == .stream).map(it.name) {
			return refuse("there's no stream ${stream}")
		}
	}
	e.to_format(9, 'for [diagram]')!
	table := if unit != '' {
		names_parts('diagram', 'unit', unit)
	} else {
		names_parts('diagram',
			'stream', stream)
	}
	match kind {
		'move' {
			at := field(op, 'at') or { return refuse('at is missing: a cell, [x, y]') }
			mut key := table.clone()
			key << Part{
				name: 'at'
			}
			e.set_text(key, toml_value(at)!)!
		}
		'flip' {
			placed := scan(e.text) or { return refuse("the file doesn't scan") }
			if _ := header_span(placed, path_text(table)) {
			} else {
				return refuse('${unit} has no place on the diagram yet: move it first')
			}
			ways := 'none, horizontal, vertical or both'
			f := field(op, 'flip') or { return refuse('flip is missing: ${ways}') }
			w := if f is string { f } else { '' }
			if w != 'none' && w !in flowsheet.flips {
				return refuse('a flip is ${ways}')
			}
			mut key := table.clone()
			key << Part{
				name: 'flip'
			}
			if w == 'none' {
				e.remove_key(path_text(key))!
			} else {
				e.set_text(key, flowsheet.basic_string(w))!
			}
		}
		else {
			b := field(op, 'bends') or { return refuse('bends is missing: a list of cells') }
			mut key := table.clone()
			key << Part{
				name: 'bends'
			}
			if b is []json2.Any && b.len > 0 {
				e.set_text(key, toml_value(b)!)!
			} else {
				e.remove_key(path_text(key))!
				// A stream's table with nothing left in it goes too.
				e.drop_empty(path_text(table))!
			}
		}
	}
}

// to_format moves an older file's format to a newer one, which reads every older
// format's tables as it did (D6). what is what it's moved for, for the note.
fn (mut e Editing) to_format(format int, what string) ! {
	spans := scan(e.text) or { return refuse("the file doesn't scan") }
	sp := value_span(spans, 'format') or { return refuse('the file has no format') }
	old := e.text[sp.start..sp.end]
	if sp.value == .number && old.int() < format {
		e.change([TextEdit{sp.start, sp.end, format.str()}])
		e.notes << 'format ${old} moved to ${format}, ${what}'
	}
}

// rename_kinds are the kinds rename takes, by the words it takes them in: a
// spec's, study's and optimisation's its table's (M15 step 4), as M13's three are.
const rename_kinds = {
	'unit':       NameKind.unit
	'stream':     .stream
	'definition': .definition
	'reaction':   .reaction
	'spec':       .spec
	'study':      .study
	'optimize':   .optimize
	'reconcile':  .reconcile
	'controller': .controller
	'dynamic':    .dynamic
	'loop':       .loop
	'cut':        .cut
	'assay':      .assay
}

// kind_word is a kind for a message.
fn kind_word(k NameKind) string {
	return match k {
		.spec { 'specification' }
		.optimize { 'optimisation' }
		.reconcile { 'reconciliation' }
		.dynamic { 'run' }
		.loop { 'closed loop' }
		.cut { 'petroleum cut' }
		.assay { 'distillation curve' }
		else { k.str() }
	}
}

// rename: kind (unit, stream, definition, reaction, spec, study, optimize, reconcile,
// controller, dynamic, loop, cut or assay), from and to, at every place the file writes it
// (occurrences, step 3); or a study's output, by kind output and its study.
fn (mut s Server) op_rename(mut e Editing, op json2.Any) ! {
	kind_text := need_string(op, '', 'kind') or { return refuse(err.msg()) }
	from := need_string(op, '', 'from') or { return refuse(err.msg()) }
	to := need_string(op, '', 'to') or { return refuse(err.msg()) }
	why := name_problem(to)
	if why != '' {
		return refuse(why)
	}
	if kind_text == 'output' {
		study := need_string(op, '', 'study') or { return refuse(err.msg()) }
		return e.rename_output(study, from, to)
	}
	kind := rename_kinds[kind_text] or {
		return refuse('kind is ${rename_kinds.keys().join(', ')} or output, not ${kind_text}')
	}
	st := s.state_of(mut e)
	all := occurrences(e.text, st)
	these := all.filter(it.kind == kind && it.name == from)
	if these.len == 0 {
		return refuse("there's no ${kind_word(kind)} ${from}${suggest(from, all.filter(it.kind == kind).map(it.name))}")
	}
	// Units and streams share expressions' names (cooler.duty, gas.F), and cuts and
	// curves the list of components.
	clash := match kind {
		.unit, .stream { [NameKind.unit, .stream] }
		.cut, .assay { [NameKind.cut, .assay] }
		else { [kind] }
	}
	if other := all.filter(it.kind in clash && it.name == to)[0] {
		a := if other.kind == .optimize { 'an' } else { 'a' }
		return refuse("there's already ${a} ${kind_word(other.kind)} ${to}")
	}
	spans := st.checked.spans
	mut keys := map[int]bool{}
	for sp in spans {
		for k in sp.keys {
			keys[k.start] = true
		}
	}
	mut edits := []TextEdit{}
	for o in these {
		name := to + o.tail
		text := if keys[o.start] {
			toml_key(name)
		} else if q := expression_quote(e.text, spans, st, o.start) {
			expression_name(name, q)
		} else {
			name
		}
		edits << TextEdit{o.start, o.end, text}
	}
	e.change(edits)
}

// rename_output renames one of a study's outputs, in place: its key in
// report, and its name among the sensitivities' outputs.
fn (mut e Editing) rename_output(study string, from string, to string) ! {
	spans := scan(e.text) or { return refuse("the file doesn't scan: ${err.msg()}") }
	report := 'study.${study}.report'
	sp := value_span(spans, '${report}.${from}') or {
		return refuse('study ${study} reports no ${from}')
	}
	if _ := value_span(spans, '${report}.${to}') {
		return refuse('study ${study} already reports ${to}')
	}
	key := sp.keys.last()
	mut edits := [TextEdit{key.start, key.end, toml_key(to)}]
	for other in spans {
		if other.kind == .element && other.value == .text
			&& other.path.starts_with('study.${study}.sensitivities.outputs[')
			&& content(e.text, other).str() == from {
			edits << TextEdit{other.start, other.end, toml_value(json2.Any(to))!}
		}
	}
	e.change(edits)
}

// expression_quote is the quote of the TOML string holding an expression
// at an offset, or none if what's there isn't an expression.
fn expression_quote(text string, spans []Span, st &State, at int) ?u8 {
	for sp in spans {
		if sp.kind in [.entry, .element] && sp.value == .text && sp.start < at && at < sp.end {
			r := read_of(st.reads, sp.path)?
			if r.kind in [.expression, .equation] {
				return text[sp.start]
			}
			return none
		}
	}
	return none
}

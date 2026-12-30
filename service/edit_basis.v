module service

import flowsheet
import kinetics
import json2

// The basis editors' edits (M14 step 4, D17 as amended in step 0): a
// compound added, moved or removed, with its uses when asked; a pair set by
// hand. The model's options, named models, sites, reactions, definitions
// and a reactor's reactions are set, add and remove's (edit_ops.v).

// op_compound: add (at), move (to) or remove (uses: from the feeds, pairs
// and reactions that name it).
fn (mut s Server) op_compound(mut e Editing, op json2.Any) ! {
	before := s.state_of(mut e)
	spans := scan(e.text) or { return refuse("the file doesn't scan: ${err.msg()}") }
	c := value_span(spans, 'components.names') or {
		return refuse('the file has no components.names')
	}
	if c.value != .array {
		return refuse("components.names isn't a list")
	}
	kids := kids_of(spans, c)
	listed := kids.map(if it.value == .text { content(e.text, it).str() } else { '' })
	if a := field(op, 'add') {
		name := a.str()
		if name == '' || a !is string {
			return refuse('add names a compound')
		}
		if name in listed {
			return refuse('${name} is listed already')
		}
		at := if x := field(op, 'at') { as_int(x) or { -1 } } else { listed.len }
		if at < 0 || at > listed.len {
			return refuse('at is a place in the list, 0 to ${listed.len}')
		}
		e.change([insert_item(e.text, spans, c, at, flowsheet.basic_string(name))])
		return
	}
	if m := field(op, 'move') {
		name := m.str()
		k := listed.index(name)
		if k < 0 {
			return refuse("${name} isn't listed${suggest(name, listed)}")
		}
		to := if x := field(op, 'to') { as_int(x) or { -1 } } else { -1 }
		if to < 0 || to >= listed.len {
			return refuse('to is a place in the list, 0 to ${listed.len - 1}')
		}
		if to == k {
			return
		}
		item := e.text[kids[k].start..kids[k].end]
		e.change([remove_item(spans, kids[k])])
		after := scan(e.text) or { return refuse("the file doesn't scan") }
		c2 := value_span(after, 'components.names') or { return refuse('the list went') }
		e.change([insert_item(e.text, after, c2, to, item)])
		return
	}
	if r := field(op, 'remove') {
		name := r.str()
		k := listed.index(name)
		if k < 0 {
			return refuse("${name} isn't listed${suggest(name, listed)}")
		}
		if listed.len == 1 {
			return refuse('a flowsheet needs at least one component')
		}
		uses := if u := field(op, 'uses') { u is bool && u } else { false }
		e.change([remove_item(spans, kids[k])])
		if uses {
			s.remove_uses(mut e, before, name)!
		}
		return
	}
	return refuse('compound takes add, move or remove')
}

// remove_uses takes a compound out of what names it, one place at a time:
// a feed's, closed loop's or estimate's composition (its other fractions
// scaled to sum to 1), a unit's table by compound, a pair, a reaction (and a
// reactor's list naming it). before is the check from before the compound
// went, for what each key was read as.
//
// A cut's or a curve's own table goes with it, since nothing else is made of it.
fn (mut s Server) remove_uses(mut e Editing, before &State, name string) ! {
	// Every other way the file may write it (CAS number, alias, formula)
	// is kinetics.find's, but of a cut or a curve, which has no other but a
	// curve's cuts' own names.
	mut words := [name]
	mut species := []kinetics.Species{}
	mut k := -2
	if l := before.loaded {
		species = l.context.species
		at := l.names.index(name)
		if at >= 0 {
			k = at
		}
		for a in l.petroleum.assays.filter(it.name == name) {
			words << a.cuts.map(it.name)
		}
	}
	if table := petroleum_names(before.checked.spans)[name] {
		e.remove_key(path_text(names_parts(table, name)))!
		e.notes << '[${header_text(names_parts(table, name))}] taken out with it'
	}
	mut reactions := []string{}
	for _ in 0 .. 10000 {
		spans := scan(e.text) or { return refuse("the file doesn't scan: ${err.msg()}") }
		edits := next_use(e.text, spans, before, name, words, species, k, mut reactions, mut
			e.notes)!
		if edits.len == 0 {
			return
		}
		e.change(edits)
	}
}

// next_use is the edits that take out the first place left naming the
// compound, none when there's none left, or why it can't be taken out. A
// reaction names it as kinetics reads the equation (`kinetics.find`):
// methanol as CH3OH too.
fn next_use(text string, spans []Span, before &State, name string, words []string, species []kinetics.Species, k int, mut reactions []string, mut notes []string) ![]TextEdit {
	// A composition, a unit's table by compound, or a rate's or site's
	// powers, whose keys are formulas as often as names (CO = 1).
	for sp in spans {
		if sp.kind != .entry || sp.keys.len == 0 {
			continue
		}
		key := sp.keys.last().name
		if key != name && key !in words && (kinetics.find(species, key) or { -1 }) != k {
			continue
		}
		found := if sp.depth > 0 { container(spans, sp) } else { header_of(spans, sp) }
		holder := found or { continue }
		r := read_of(before.reads, holder.path) or { continue }
		if r.kind != .by_species {
			continue
		}
		mut edits := [remove_item(spans, sp)]
		fraction := if n := r.named { n == .fraction } else { false }
		if fraction && ['feed.', 'loop.', 'estimate.'].any(holder.path.starts_with(it)) {
			others := kids_of(spans, holder).filter(it.start != sp.start)
			if others.all(it.value == .number) {
				sum := sum_of(text, others)
				if !(sum > 0) {
					return refuse('${holder.path} is ${name} alone: take it out, or give it another compound, first')
				}
				for o in others {
					x := text[o.start..o.end].f64() / sum
					if xt := toml_number(x) {
						edits << TextEdit{o.start, o.end, xt}
					}
				}
				notes << '${holder.path} scaled by 1/${toml_number(sum) or { '' }} to sum to 1 without ${name}'
			}
		}
		// A site's term whose powers were the compound's alone goes whole:
		// a term with no species is no term.
		if kids_of(spans, holder).len == 1 && holder.depth > 0 {
			if el := container(spans, holder) {
				if el.kind == .element && holder.keys.len > 0 {
					notes << '${el.path} taken out: its ${holder.keys.last().name} was ${key} alone'
					return [remove_item(spans, el)]
				}
			}
		}
		return edits
	}
	// A pair set by hand: kij_overrides' element, or a [[...pairs]] table.
	for sp in spans {
		if sp.kind == .element && sp.value == .inline_table
			&& sp.path.all_before_last('[').ends_with('kij_overrides') {
			a, b := pair_names(text, spans, sp)
			if a in words || b in words {
				return [remove_item(spans, sp)]
			}
		}
		if sp.kind == .array_table && (sp.path.all_before_last('[').ends_with('pairs')) {
			a, b := pair_names(text, spans, sp)
			if a in words || b in words {
				return [TextEdit{sp.whole_start, sp.whole_end, ''}]
			}
		}
	}
	// A reaction whose equation names it, and then a reactor's list naming
	// the reaction.
	for sp in spans {
		if sp.kind != .entry || sp.value != .text || !sp.path.starts_with('reaction.') {
			continue
		}
		r := read_of(before.reads, sp.path) or { continue }
		if r.kind != .reaction {
			continue
		}
		tokens := content(text, sp).str().fields()
		if tokens.any(it in words || (kinetics.find(species, it) or { -1 }) == k) {
			table := sp.path.all_before_last('.')
			h := header_span(spans, table) or { continue }
			reactions << table.all_after('reaction.')
			notes << '[${table}] taken out: its equation names ${name}'
			return [TextEdit{h.whole_start, h.whole_end, ''}]
		}
	}
	for sp in spans {
		if sp.kind == .element && sp.value == .text
			&& sp.path.all_before_last('[').ends_with('.reactions')
			&& content(text, sp).str() in reactions {
			return [remove_item(spans, sp)]
		}
	}
	return []TextEdit{}
}

// header_of is the table a top-level entry is in.
fn header_of(spans []Span, sp Span) ?Span {
	mut h := ?Span(none)
	for x in spans {
		if x.start > sp.start {
			break
		}
		if x.kind in [.table, .array_table] {
			h = x
		}
	}
	return h
}

fn sum_of(text string, spans []Span) f64 {
	mut sum := 0.0
	for sp in spans {
		sum += text[sp.start..sp.end].f64()
	}
	return sum
}

// pair_names are a pair's a and b, in an inline table or a table.
fn pair_names(text string, spans []Span, holder Span) (string, string) {
	mut a, mut b := '', ''
	for x in kids_of(spans, holder) {
		if x.value != .text || x.keys.len == 0 {
			continue
		}
		match x.keys.last().name {
			'a' { a = content(text, x).str() }
			'b' { b = content(text, x).str() }
			else {}
		}
	}
	return a, b
}

// op_pair: list (kij, pairs, eos_pairs or transport), model (a named
// model's, if not [model]'s), a, b, and values (an object, or null to take
// the pair out). kij's pairs are either way round; the others' values have
// a direction, so their order is the file's.
fn (mut s Server) op_pair(mut e Editing, op json2.Any) ! {
	list := need_string(op, '', 'list') or { return refuse(err.msg()) }
	a := need_string(op, '', 'a') or { return refuse(err.msg()) }
	b := need_string(op, '', 'b') or { return refuse(err.msg()) }
	if a == b {
		return refuse('a pair is two compounds')
	}
	mut base := []Part{}
	if list == 'transport' {
		base = names_parts('transport', 'pairs')
	} else {
		key := match list {
			'kij' { 'kij_overrides' }
			'pairs', 'eos_pairs' { list }
			else {
				return refuse('list is kij, pairs, eos_pairs or transport, not ${list}${suggest(list, [
					'kij',
					'pairs',
					'eos_pairs',
					'transport',
				])}')
			}
		}
		base = names_parts('model')
		if m := field(op, 'model') {
			if m is string {
				base << Part{
					name: m
				}
			}
		}
		base << Part{
			name: key
		}
	}
	values := given(op, 'values') or { return refuse('values is missing: an object, or null') }
	mut entries := map[string]json2.Any{}
	if values is map[string]json2.Any {
		if 'a' in values || 'b' in values {
			return refuse("a and b are the pair's own keys, not values")
		}
		entries = values.clone()
	} else if values !is json2.Null {
		return refuse('values is an object, or null to take the pair out')
	}
	spans := scan(e.text) or { return refuse("the file doesn't scan: ${err.msg()}") }
	path := path_text(base)
	if list == 'kij' {
		c := value_span(spans, path)
		mut n := 0
		if cc := c {
			for i, el in kids_of(spans, cc) {
				n = i + 1
				x, y := pair_names(e.text, spans, el)
				if (x == a && y == b) || (x == b && y == a) {
					if values is json2.Null {
						e.change([remove_item(spans, el)])
						return
					}
					for k, v in entries {
						mut key := base.clone()
						key << Part{
							index: i
						}
						key << Part{
							name: k
						}
						e.set_text(key, toml_value(v)!)!
					}
					return
				}
			}
		}
		if values is json2.Null {
			return refuse("there's no pair ${a}–${b} in ${path}")
		}
		mut items := ['a = ${flowsheet.basic_string(a)}', 'b = ${flowsheet.basic_string(b)}']
		for k, v in entries {
			items << '${toml_key(k)} = ${toml_value(v)!}'
		}
		item := '{ ${items.join(', ')} }'
		if _ := c {
			mut key := base.clone()
			key << Part{
				index: n
			}
			e.set_text(key, item)!
		} else {
			e.set_text(base, '[${item}]')!
		}
		return
	}
	for sp in spans {
		if sp.kind != .array_table || sp.path.all_before_last('[') != path {
			continue
		}
		x, y := pair_names(e.text, spans, sp)
		if x == b && y == a {
			return refuse('the file has the pair as ${b}–${a}: its values are that way round')
		}
		if x == a && y == b {
			if values is json2.Null {
				e.change([TextEdit{sp.whole_start, sp.whole_end, ''}])
				return
			}
			i := sp.path.all_after_last('[').trim_right(']').int()
			for k, v in entries {
				mut key := base.clone()
				key << Part{
					index: i
				}
				key << Part{
					name: k
				}
				e.set_text(key, toml_value(v)!)!
			}
			return
		}
	}
	if values is json2.Null {
		return refuse("there's no pair ${a}–${b} in [[${header_text(base)}]]")
	}
	mut lines := ['a = ${flowsheet.basic_string(a)}', 'b = ${flowsheet.basic_string(b)}']
	for k, v in entries {
		lines << '${toml_key(k)} = ${toml_value(v)!}'
	}
	e.change([new_table(e.text, spans, base, true, lines)])
}

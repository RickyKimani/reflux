module service

import flowsheet

// A closed loop's [loop] names one of its streams (M16's D5), and edits on the diagram
// rename streams and take units out. What goes round is still what was typed, so it's
// kept: the table follows its stream, or moves to another of the loop's.

// loops_follow puts right each [loop] whose stream the operations took away: the name its
// outlet makes now, or else the next stream on the way round, its first guess at T and P
// dropped, since that was of another place. A loop that's open, a unit of it taken out
// already, has the streams before it too. One with none of its streams left goes.
fn (mut s Server) loops_follow(mut e Editing, before &State) ! {
	l := before.loaded or { return }
	if l.sheet.loops.len == 0 {
		return
	}
	st := s.state_of(mut e)
	mut left := map[string]bool{}
	for sp in st.checked.spans {
		if sp.kind in [.entry, .element] && sp.value == .text && sp.path.starts_with('unit.') {
			r := read_of(st.reads, sp.path) or { continue }
			if r.kind == .stream {
				left[content(e.text, sp).str()] = true
			}
		}
	}
	for x in l.sheet.loops {
		if left[x.stream] || value_span(st.checked.spans, 'loop.${x.name}.stream') == none {
			continue
		}
		key := names_parts('loop', x.name, 'stream')
		if name := made_there(l, x.stream, e.text, st) {
			e.set_text(key, flowsheet.basic_string(name))!
			continue
		}
		to := l.sheet.near(x.stream).filter(left[it])[0] or {
			e.remove_key('loop.${x.name}')!
			e.notes << 'closed loop ${x.name} went with its streams'
			continue
		}
		e.set_text(key, flowsheet.basic_string(to))!
		for guess in ['T', 'P'] {
			e.remove_key('loop.${x.name}.${guess}')!
		}
		e.notes << 'closed loop ${x.name} is known by ${to} now, since ${x.stream} went'
	}
}

// made_there is the stream that the outlet which made one makes now, if it makes one.
fn made_there(l flowsheet.Loaded, stream string, text string, st &State) ?string {
	for p in l.sheet.units {
		for k, name in p.outlets {
			if name != stream {
				continue
			}
			key, index := port_place(unit_table(l, p.unit.name), p.unit.outlet_ports()[k],
				'out', k, p.outlets.len)
			path := 'unit.${p.unit.name}.${key}' + if index >= 0 { '[${index}]' } else { '' }
			sp := value_span(st.checked.spans, path) or { return none }
			now := content(text, sp).str()
			return if now == '' { none } else { now }
		}
	}
	return none
}

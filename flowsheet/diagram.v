module flowsheet

import quantity
import toml.ast

// The diagram's layout (M14 step 4, D6): file format 9's [diagram] table,
// at a file's end, which load checks and the solver reads past. Positions
// are grid cells, whole numbers, so they carry no unit:
//
//   [diagram.unit.cooler]
//   at = [24, 10]
//   flip = "horizontal"
//
//   [diagram.stream.cold]
//   bends = [[30, 10], [30, 14]]
//
// A file without it is laid out by the application (D10).

// max_cell bounds a cell's coordinates: far past any drawing, it keeps a
// typo of many digits from making one miles wide.
pub const max_cell = 100000

// Cell is a place on the diagram's grid.
pub struct Cell {
pub:
	x int
	y int
}

// UnitDrawing is where a unit's block sits, its top left cell, and how
// it's mirrored.
pub struct UnitDrawing {
pub:
	at   Cell
	flip Flip
}

// Flip is how a unit's symbol is mirrored (M14's D6 as amended): left to
// right, its inlets then on the right; top to bottom, what was at its top
// then at its foot; or both, turned half round. Its name is never mirrored.
pub struct Flip {
pub:
	horizontal bool
	vertical   bool
}

// flips are the words a flip is written with; none is no key at all.
pub const flips = ['horizontal', 'vertical', 'both']

// flip_of is the flip a word names: none for any other.
pub fn flip_of(word string) Flip {
	return Flip{
		horizontal: word in ['horizontal', 'both']
		vertical:   word in ['vertical', 'both']
	}
}

// word is the flip's word in the file, or none.
pub fn (f Flip) word() string {
	return if f.horizontal && f.vertical {
		'both'
	} else if f.horizontal {
		'horizontal'
	} else if f.vertical {
		'vertical'
	} else {
		'none'
	}
}

// StreamDrawing is a stream's line as the user set it: its bends, in order
// from where it leaves to where it arrives, and for a feed or a product the
// cell of its open end. With none, the application routes it.
pub struct StreamDrawing {
pub:
	bends []Cell
	at    ?Cell
}

// Diagram is a file's [diagram]: its units' blocks and its streams' lines,
// by name, in the file's order.
pub struct Diagram {
pub:
	units   map[string]UnitDrawing
	streams map[string]StreamDrawing
}

// read_diagram reads [diagram]: unit and stream, each a table by name, every
// name one the flowsheet has.
fn read_diagram(mut d Section, sheet Flowsheet) !Diagram {
	unit_names := sheet.units.map(it.unit.name)
	feeds := sheet.feeds.map(it.name)
	mut made := []string{}
	mut taken := []string{}
	for u in sheet.units {
		made << u.outlets.filter(it != '')
		taken << u.inlets
	}
	mut stream_names := feeds.clone()
	for name in made {
		if name !in stream_names {
			stream_names << name
		}
	}
	mut units := map[string]UnitDrawing{}
	mut streams := map[string]StreamDrawing{}
	if d.has('unit') {
		mut us := d.child('unit')!
		for name in us.table.keys() {
			if name !in unit_names {
				return us.fail(name, 'the flowsheet has no unit ${name}', quantity.closest(name,
					unit_names))
			}
			mut u := us.child(name)!
			at := u.cell('at')!
			mut flip := Flip{}
			if u.has('flip') {
				w := u.word('flip', flips)!
				if w !in flips {
					return u.fail('flip', 'a flip is "horizontal", "vertical" or "both"',
						quantity.closest(w, flips))
				}
				flip = flip_of(w)
			}
			u.finish()!
			units[name] = UnitDrawing{at, flip}
		}
		us.finish()!
	}
	if d.has('stream') {
		mut ss := d.child('stream')!
		for name in ss.table.keys() {
			if name !in stream_names {
				return ss.fail(name, 'the flowsheet has no stream ${name}', quantity.closest(name,
					stream_names))
			}
			mut s := ss.child(name)!
			bends := if s.has('bends') { s.cells('bends')! } else { []Cell{} }
			mut at := ?Cell(none)
			if s.has('at') {
				// Only a feed's start or a product's end is free: every other
				// end is a unit's port.
				if name !in feeds && name in taken {
					return s.fail('at', "at places a feed's start or a product's end, and ${name} runs between two units",
						[])
				}
				at = s.cell('at')!
			}
			s.finish()!
			streams[name] = StreamDrawing{bends, at}
		}
		ss.finish()!
	}
	d.finish()!
	return Diagram{units, streams}
}

// cell is a key's cell, two whole numbers.
fn (mut s Section) cell(key string) !Cell {
	v := s.require(key)!
	s.mark(key, .list)
	// `return` inside: an or-block whose value is an error built with `[]`
	// makes C that tcc refuses (v-for-go).
	return cell_of(v) or {
		return s.fail(key, 'it should be a cell, two whole numbers within ${max_cell} of 0, as [24, 10]',
			[])
	}
}

// cells is a key's list of cells.
fn (mut s Section) cells(key string) ![]Cell {
	v := s.require(key)!
	s.mark(key, .list)
	if v is []ast.Value {
		mut out := []Cell{cap: v.len}
		for i, c in v {
			out << cell_of(c) or {
				return s.fail(key, 'its cell ${i + 1} should be two whole numbers within ${max_cell} of 0, as [30, 10]',
					[])
			}
		}
		return out
	}
	return s.fail(key, 'it should be a list of cells, as [[30, 10], [30, 14]]', [])
}

fn cell_of(v ast.Value) ?Cell {
	if v is []ast.Value {
		if v.len == 2 {
			x := whole_cell(v[0])?
			y := whole_cell(v[1])?
			return Cell{x, y}
		}
	}
	return none
}

fn whole_cell(v ast.Value) ?int {
	if v is ast.Number {
		f := v.f64()
		if f == f64(v.i64()) && f >= -max_cell && f <= max_cell {
			return int(f)
		}
	}
	return none
}

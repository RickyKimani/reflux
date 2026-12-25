module flowsheet

import thermo
import toml.ast

// What a unit still lacks (M14, the owner's review of 2026-12-23, D5 as
// amended). From format 9 a unit may be saved before it's finished: a
// setting its type needs may be left out, or left as "", as an open port
// is, and the file loads. Its maker is given a stand-in for each, so that it
// goes on to the rest and the unit has its ports, and what was missing is
// noted. Nothing stands in for good: a unit with a lack is planned and
// solved by nobody (Flowsheet.closed refuses it). A setting that's there and
// wrong is refused as it always was, and so is every lack before format 9.

// Lack is a setting a unit needs and hasn't got.
pub struct Lack {
pub:
	key    string   // its whole path, 'unit.pump.efficiency'; a choice's first key, if none of its keys is there
	reason string   // 'efficiency is missing'
	one_of []string // the keys it may be given by, where any of several does: outlet_P, delta_P
}

// Lacks are a unit's, in the order its maker came to them. They're off, and
// a missing setting refused, unless make_unit turns them on.
@[heap]
pub struct Lacks {
pub mut:
	list []Lack
	off  bool
}

fn (mut l Lacks) add(x Lack) {
	if !l.list.any(it.key == x.key) {
		l.list << x
	}
}

// lack notes that a unit's maker needs something at a key and hasn't got
// it, and says whether it may go on without: false before format 9, when
// it's to refuse the unit itself. A probe (keys.v) goes on, its lacks its
// own: what its maker reads after is among its keys too, reactions or none.
pub fn (s Section) lack(key string, reason string) bool {
	if s.lacks.off {
		return false
	}
	s.lacks.add(Lack{
		key:    s.full(key)
		reason: reason
	})
	return true
}

// lacks_any is whether anything in this table has been found missing.
pub fn (s Section) lacks_any() bool {
	return s.lacks.list.any(it.key.starts_with(s.path + '.'))
}

// lacks_key is whether a key of this table has been found missing.
pub fn (s Section) lacks_key(key string) bool {
	full := s.full(key)
	return s.lacks.list.any(it.key == full)
}

// left_open is a value written "": a setting still to be given, in a list
// or a table of them too.
fn left_open(v ast.Value) bool {
	return v is ast.Quoted && v.text == ''
}

// blank is whether a required key is missing, or left as "", in a unit that
// may be unfinished: it's noted, marked used, and its reader answers a
// stand-in. Never `in` and `out`, whose streams ports reads.
fn (mut s Section) blank(key string) bool {
	if s.lacks.off || key in ['in', 'out'] {
		return false
	}
	if v := s.table[key] {
		if !left_open(v) {
			return false
		}
	}
	s.used << key
	// A choice with none of its keys there is noted by one_of, with them all.
	return s.lack(key, '${key} is missing')
}

// blank_at is blank for a value inside a key's list or table, at its path.
fn (s Section) blank_at(path string, v ast.Value) bool {
	return !s.lacks.off && left_open(v) && s.lack(path, '${path} is missing')
}

// Unfinished stands in for a unit that can't be built from what its table
// has so far, as a reactor with no reaction: its name and ports, for the
// diagram, and nothing to calculate.
pub struct Unfinished {
pub:
	name    string
	inlets  []string
	outlets []string
	energy  []string
}

// inlet_ports are the ports its table has streams into, or left open.
pub fn (u Unfinished) inlet_ports() []string {
	return u.inlets
}

// outlet_ports are the ports its table has streams out of, or left open.
pub fn (u Unfinished) outlet_ports() []string {
	return u.outlets
}

// energy_ports are the energy streams it will have, so that a file whose
// expressions name them still loads.
pub fn (u Unfinished) energy_ports() []string {
	return u.energy
}

// calculate refuses: a flowsheet with an unfinished unit is refused before
// it comes to this.
pub fn (u Unfinished) calculate(fl thermo.Fluid, inlets []Stream) !Outcome {
	return bad_spec(u.name, 'it is not finished')
}

module flowsheet

import os
import toml

// What each key was read as (M14 step 3): a load records it, and the probe
// of a unit type's maker finds every key the type reads, for completion.

const sheets = os.join_path(@VMODROOT, 'testdata', 'flowsheets')

fn test_a_load_records_what_each_key_was_read_as() {
	reads := &Reads{}
	text := os.read_file(os.join_path(sheets, 'reference.toml'))!
	load_text(text, dir: sheets, reads: reads)!
	feed := reads.get('feed.feed.T') or { panic('feed.feed.T not read') }
	assert feed.kind == .quantity
	assert feed.named or { panic('no dimension') } == .temperature
	assert (reads.get('unit.cooler.in') or { panic('no port') }).kind == .stream
	assert (reads.get('unit.cooler.type') or { panic('no type') }).kind == .choice
	assert (reads.get('components.names') or { panic('no names') }).kind == .species
	assert (reads.get('feed.feed.mole_fractions') or { panic('no fractions') }).kind == .by_species
}

fn test_a_failed_load_keeps_what_it_read_before_it_stopped() {
	reads := &Reads{}
	mut text := os.read_file(os.join_path(sheets, 'reference.toml'))!
	text = text.replace('type = "flash_drum"', 'type = "flash_drum"\nwrong = 1')
	load_text(text, dir: sheets, reads: reads) or {
		assert reads.get('feed.feed.T') != none
		assert reads.get('components.names') != none
		return
	}
	assert false, 'an unknown key must be refused'
}

fn test_the_probe_finds_a_heaters_keys() {
	keys := unit_keys('heater', map[string]Maker{}, Context{})
	names := keys.map(it.key)
	assert names[0] == 'type'
	for k in ['model', 'outlet_T', 'delta_T', 'duty', 'outlet_vapour_fraction', 'pressure_drop',
		'in', 'out'] {
		assert k in names, '${k} not in ${names}'
	}
	t := keys.filter(it.key == 'outlet_T')[0]
	assert t.kind == .quantity && (t.named or { panic('no dimension') }) == .temperature
	assert 'delta_T' in t.one_of && 'duty' in t.one_of
}

fn test_the_probe_knows_a_choices_words() {
	keys := unit_keys('heat_exchanger', map[string]Maker{}, Context{})
	flow := keys.filter(it.key == 'flow')
	assert flow.len == 1 && flow[0].kind == .choice
}

// Every key of every unit in the test files is one its type's probe finds,
// but a column's ports, which name its feeds and draws (completion adds a
// loaded unit's own ports).
fn test_every_unit_key_in_the_test_files_is_found() {
	mut files := os.walk_ext(os.join_path(@VMODROOT, 'testdata'), '.toml')
	files.sort()
	mut checked := 0
	for f in files {
		text := os.read_file(f)!
		l := load_text(text, dir: os.dir(f)) or { continue }
		doc := toml.parse_text(text) or { continue }
		units := doc.value('unit')
		if units is toml.Null {
			continue
		}
		for name, u in units.as_map() {
			t := u.as_map()
			kind := (t['type'] or { continue }).string()
			keys := unit_keys(kind, map[string]Maker{}, l.context).map(it.key)
			mut ports := []string{}
			for x in l.sheet.units {
				if x.unit.name == name {
					ports << x.unit.inlet_ports()
					ports << x.unit.outlet_ports()
				}
			}
			for k, _ in t {
				assert k in keys || k in ports, '${f}: ${name} (${kind}) has ${k}, which its probe misses'
				checked++
			}
		}
	}
	assert checked > 100
}

// probe_maker reads a key only after a choice's second word.
fn probe_maker(mut s Section) !Unit {
	mode := s.word('mode', ['plain', 'extra'])!
	if mode == 'extra' {
		_ = s.quantity('extra_T', .temperature)!
	}
	return make_heater(mut s)
}

// The probe tries each of a choice's words, so a key read after any of
// them is found.
fn test_the_probe_tries_each_word() {
	keys := unit_keys('probed', {
		'probed': Maker(probe_maker)
	}, Context{})
	names := keys.map(it.key)
	assert 'mode' in names && 'extra_T' in names, '${names}'
}

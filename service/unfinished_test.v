module service

import columns
import components
import flowsheet
import json2
import os
import reactors

// A unit still short of a setting (M14, the owner's review of 2026-12-23,
// D5 as amended): the file loads, the finding names the setting, the solve
// is refused with it, and before format 9 it's all refused as it was.

const sheets = os.join_path(@VMODROOT, 'testdata', 'flowsheets')

fn all_makers() map[string]flowsheet.Maker {
	mut makers := reactors.makers()
	for kind, maker in columns.makers() {
		makers[kind] = maker
	}
	return makers
}

fn checker() Checker {
	return Checker{
		db:     components.open(components.data_root(), []string{}) or { panic(err) }
		makers: all_makers()
	}
}

// units_of is each unit's table's own entries in a file, by unit.
fn units_of(spans []Span) map[string][]Span {
	mut out := map[string][]Span{}
	for h in spans {
		if h.kind == .table && h.keys.len == 2 && h.keys[0].name == 'unit' {
			out[h.keys[1].name] = kids_of(spans, h)
		}
	}
	return out
}

// newest is a flowsheet's text in the newest format, 11.
fn newest(name string) string {
	text := os.read_file(os.join_path(sheets, name)) or { panic(err) }
	sp := value_span(scan(text) or { panic(err) }, 'format') or { panic(name) }
	return text[..sp.start] + '11' + text[sp.end..]
}

fn cut(text string, sp Span) string {
	return text[..sp.whole_start] + text[sp.whole_end..]
}

fn emptied(text string, sp Span) string {
	return text[..sp.start] + '""' + text[sp.end..]
}

// elsewhere is whether a refusal is of something that needs what was taken
// out: the inlet of a stream with nothing to make it now, a port's own key
// that a column's feeds or condenser gives it, or a spec, a study or an
// optimisation that varies the setting.
fn elsewhere(message string) bool {
	return message.contains('comes from no feed or outlet') || message.contains('no stream')
		|| message.contains("can't be varied") || message.contains('in the file: it gives')
		|| (message.starts_with('no key ')
			&& message.all_before(' (did you mean').ends_with(' here'))
}

// The types no flowsheet in testdata has: a python unit is still to be solved
// from Python, whatever else it has.
const the_rest = 'format = 9

[components]
names = ["carbon monoxide", "hydrogen", "methanol"]

[model]
equation = "PR"

[reaction.synthesis]
equation = "CO + 2 H2 = CH3OH"
law = "power_law"
k = "1e-3 mol/(m^3*s*bar^2)"
orders = { CO = 1, H2 = 1 }
K = "none"
per = "volume"

[feed.syngas]
T = "500 K"
P = "30 bar"
flow = "1 mol/s"
mole_fractions = { "carbon monoxide" = 0.3, hydrogen = 0.7 }

[unit.tank]
type = "cstr"
in = "syngas"
out = "stirred"
volume = "0.2 m^3"
T = "500 K"

[unit.shift]
type = "equilibrium_reactor"
in = "stirred"
out = "shifted"
reactions = ["synthesis"]
duty = "0 W"
pressure_drop = "0 bar"

[feed.gas]
T = "300 K"
P = "30 bar"
flow = "1 mol/s"
mole_fractions = { hydrogen = 1 }

[unit.exchanger]
type = "heat_exchanger"
hot_in = "shifted"
cold_in = "gas"
hot_out = "cooled"
cold_out = "warmed"
duty = "1 kW"
flow = "co"
hot_pressure_drop = "0 bar"

[unit.own]
type = "python"
class = "Own"
in = "warmed"
out = "last"
reacts = true
parameters = { k = "0.2 s^-1" }
'

// Every key of every unit in every flowsheet, left out and left "": the file
// loads, and what it lacks is that key, or nothing, where it can do without.
fn test_any_setting_of_any_unit_may_be_missing() {
	c := checker()
	flashes := flowsheet.new_flashes()
	mut tried, mut lacking, mut optional, mut varied := 0, 0, 0, 0
	mut kinds := map[string]bool{}
	mut wrong := []string{}
	for name in ['the rest', ...os.ls(sheets) or { panic(err) }.filter(it.ends_with('.toml'))] {
		text := if name == 'the rest' { the_rest } else { newest(name) }
		whole := c.check(text, sheets, flashes: flashes)
		assert whole.clean, name
		assert whole.diagnostics.map(it.key) == if name == 'the rest' { ['class'] } else { [] }, '${name}: ${whole.diagnostics}'
		spans := scan(text) or { panic(err) }
		for unit, entries in units_of(spans) {
			for sp in entries {
				key := sp.keys.map(it.name).join('.')
				if key in ['type', 'model'] {
					if key == 'type' {
						kinds[text[sp.start..sp.end]] = true
					}
					continue
				}
				for blank in [false, true] {
					tried++
					what := '${name}: ${unit}.${key} ${if blank { 'left ""' } else { 'left out' }}'
					changed := if blank { emptied(text, sp) } else { cut(text, sp) }
					got := c.check(changed, sheets, flashes: flashes)
					if !got.clean && elsewhere(got.diagnostics[0].message) {
						varied++
						continue
					}
					l := got.loaded or {
						wrong << '${what}: ${got.diagnostics[0].message}'
						continue
					}
					if !got.clean {
						wrong << '${what}: ${got.diagnostics[0].message}'
						continue
					}
					if got.diagnostics.len == 0 {
						if blank {
							wrong << '${what}: nothing is said to be missing'
						}
						optional++
						continue
					}
					lacking++
					for d in got.diagnostics {
						if d.code != unfinished || d.severity != .information {
							wrong << '${what}: ${d}'
						}
						if d.unit != unit {
							// The stream is open at its other end, or a feed goes nowhere.
							continue
						}
						at := changed[d.start..d.end]
						// Yields that no longer make a whole are marked where they are.
						if at.trim('"') != unit && at != '""' && d.key !in ['class', 'yields'] {
							wrong << '${what}: ${d.message}, at ${at}'
						}
					}
					l.solve() or {
						said := err.msg()
						if !got.diagnostics.any(said.contains(it.message)) {
							wrong << '${what}: the solve says ${said}'
						}
						continue
					}
					wrong << '${what}: it solved'
				}
			}
		}
	}
	assert wrong.len == 0, wrong.join('\n')
	println('${tried} settings of ${kinds.len} unit types: ${lacking} lacking, ${optional} optional, ${varied} varied by a spec or study')
	assert kinds.len == 22, '${kinds.keys()}'
	assert lacking > 200 && optional >= 10
}

const beginning = 'format = 9\n\n[components]\nnames = ["methane", "n-butane"]\n\n[model]\nequation = "PR"\n\n[feed.gas]\nT = "300 K"\nP = "10 bar"\nflow = "1 mol/s"\nmole_fractions = { methane = 0.5, n-butane = 0.5 }\n'

fn still(text string) []Diagnostic {
	got := checker().check(text, sheets, Kept{})
	assert got.clean, '${got.diagnostics}\n${text}'
	assert got.diagnostics.all(it.code == unfinished), '${got.diagnostics}'
	return got.diagnostics
}

// What a client is told: the unit, the setting's key as the unit's table has
// it, and the keys any one of which would do.
fn test_a_finding_names_its_unit_and_setting() {
	// An expander put down with nothing given, and one half given.
	bare := beginning + '\n[unit.expander1]\ntype = "expander"\nin = "gas"\nout = ""\n'
	d := still(bare)
	assert d.map('${it.unit} ${it.key}') == ['expander1 out', 'expander1 outlet_P',
		'expander1 efficiency']
	assert d[1].one_of == ['outlet_P', 'delta_P']
	assert d[0].one_of == [] && d[2].one_of == []
	assert d[2].message == 'efficiency is missing'
	assert bare[d[2].start..d[2].end] == 'expander1' && bare[d[0].start..d[0].end] == '""'
	half := bare + 'delta_P = ""\nefficiency = 0.75\n'
	h := still(half)
	assert h.map('${it.unit} ${it.key}') == ['expander1 out', 'expander1 delta_P']
	assert h[1].one_of == [], '${h[1]}'
	assert half[h[1].start..h[1].end] == '""' && h[1].start > half.index('delta_P') or { 0 }
	// A value inside a list or a table, by its whole path.
	split := beginning + '\n[unit.part]\ntype = "splitter"\nin = "gas"\nout = ["a", "b"]\nfractions = [0.5, ""]\n'
	assert still(split).map(it.key) == ['fractions[1]']
	// The client's: LSP's own field for it.
	assert about(d[1]) == ',"data":{"unit":"expander1","key":"outlet_P","one_of":["outlet_P","delta_P"]}'
	assert about(Diagnostic{}) == ''
}

// A side's list left "" is each of its ports open; one's own key gives it.
fn test_a_side_left_empty_is_every_port_of_it_open() {
	mix := beginning + '\n[unit.mix]\ntype = "mixer"\nin = ""\nout = "mixed"\n'
	assert still(mix).map(it.key).filter(it != '') == ['in1', 'in2']
	assert still(mix + 'in2 = "gas"\n').map(it.key) == ['in1']
	part := beginning + '\n[unit.part]\ntype = "splitter"\nin = "gas"\nout = ""\nfractions = [0.2, 0.3, 0.5]\n'
	assert still(part).map(it.key) == ['out1', 'out2', 'out3']
	// Before format 9, each is refused as it was.
	for text in [mix, part] {
		got := checker().check(text.replace('format = 9', 'format = 6'), sheets, Kept{})
		assert !got.clean && got.diagnostics.len == 1, '${got.diagnostics}'
	}
}

// A setting that's there and wrong is an error, whatever else is missing.
fn test_a_wrong_setting_is_still_an_error() {
	unit := beginning + '\n[unit.c]\ntype = "compressor"\nin = "gas"\nout = ""\n'
	for line, why in {
		'outlet_P = "20 K"':                     'outlet_P'
		'outlet_P = 20':                         'outlet_P'
		'efficiency = 1.5':                      'efficiency'
		'efficency = 0.75':                      'did you mean efficiency'
		'delta_p = "2 bar"':                     'did you mean delta_P'
		'outlet_P = "2 bar"\ndelta_P = "1 bar"': 'give only one of'
	} {
		got := checker().check(unit + line + '\n', sheets, Kept{})
		assert !got.clean && got.diagnostics.len == 1, '${line}: ${got.diagnostics}'
		assert got.diagnostics[0].severity == .error && got.diagnostics[0].unit == '', line
		assert '${got.diagnostics[0].message} ${line}'.contains(why), '${line}: ${got.diagnostics[0].message}'
	}
}

fn serving() (&Server, string) {
	mut rec := &Recorder{}
	mut s := new_server(mut rec,
		makers: all_makers()
		db:     components.open(components.data_root(), []string{}) or { panic(err) }
	)
	s.handle('{"jsonrpc":"2.0","id":0,"method":"initialize","params":{"capabilities":{}}}')
	return s, 'file:///' + os.join_path(sheets, 'new.toml').replace('\\', '/').trim_left('/')
}

fn edited(mut s Server, uri string, text string, request string) !(string, []string) {
	s.handle('{"jsonrpc":"2.0","method":"textDocument/didOpen","params":{"textDocument":{"uri":${str_json(uri)},"version":1,"text":${str_json(text)}}}}')
	ops := json2.decode[json2.Any](request)! as []json2.Any
	got := s.edit(uri, ops)!
	return apply_edits(text, got.edits), got.notes
}

// An edit that leaves an older file's unit unfinished takes the file to
// format 9, saying so; one the file loads with as it is leaves its format.
fn test_an_edit_that_leaves_a_unit_unfinished_moves_the_file_to_format_9() {
	mut s, uri := serving()
	old := os.read_file(os.join_path(sheets, 'reference.toml')) or { panic(err) }
	assert old.contains('format = 1\n')
	blank, notes := edited(mut s, uri, old, '[{"op":"set","key":["unit","cooler","outlet_T"],"value":""}]')!
	assert blank == old.replace('format = 1\n', 'format = 9\n').replace('outlet_T = "230 K"', 'outlet_T = ""')
	assert notes == ['format 1 moved to 9, for what is still to do']
	kept, none_ := edited(mut s, uri, old, '[{"op":"set","key":["unit","cooler","outlet_T"],"value":"240 K"}]')!
	assert kept == old.replace('"230 K"', '"240 K"') && none_ == []
	// What format 9 refuses too is refused with the older format's reason.
	edited(mut s, uri, old, '[{"op":"set","key":["unit","cooler","outlet_T"],"value":"240 bar"}]') or {
		assert err.msg().starts_with('it would leave the file not loading: line '), err.msg()
		return
	}
	assert false, 'a pressure was taken for a temperature'
}

// A splitter's flow is its outlet's, whatever stream it makes: joined to
// another, or to none, the flow goes with it.
fn test_a_splitters_flow_follows_its_outlet() {
	mut s, uri := serving()
	text := beginning + '\n[unit.part]\ntype = "splitter"\nin = "gas"\nout = ["a", "rest"]\nflows = { a = "0.2 mol/s" }\n'
	named, _ := edited(mut s, uri, text, '[{"op":"connect","unit":"part","port":"out","index":0,"stream":"b c"}]')!
	assert named == text.replace('["a", "rest"]', '["b c", "rest"]').replace('{ a =', '{ "b c" =')
	off, _ := edited(mut s, uri, named, '[{"op":"connect","unit":"part","port":"out","index":0,"stream":""}]')!
	assert off.contains('out = ["", "rest"]\nflows = { "" = "0.2 mol/s" }'), off
	assert still(off).map(it.key) == ['out1']
	back, _ := edited(mut s, uri, off, '[{"op":"connect","unit":"part","port":"out","index":0,"stream":"a"}]')!
	assert back == text
	// The other outlet's stream has no flow to move.
	other, _ := edited(mut s, uri, text, '[{"op":"connect","unit":"part","port":"out","index":1,"stream":"r"}]')!
	assert other == text.replace('"rest"', '"r"')
	// A flow of a stream that's no outlet's, while one is open: still to do.
	assert still(text.replace('out = ["a", "rest"]', 'out = ["", "rest"]')).map(it.key) == [
		'out1',
		'flows',
	]
}

// A place in a table of the components may be left "" too, as a component
// separator's shares are while they're typed.
fn test_a_components_share_may_be_still_to_give() {
	cut_ := beginning + '\n[unit.cut]\ntype = "component_separator"\nin = "gas"\nout = ["a", "b"]\nT = "300 K"\nP = "1 bar"\nfractions = { methane = 0.9, n-butane = "" }\n'
	assert still(cut_).map(it.key) == ['fractions.n-butane']
	// The other is checked all the same.
	got := checker().check(cut_.replace('0.9', '1.9'), sheets, Kept{})
	assert !got.clean && got.diagnostics[0].severity == .error
}

// A splitter with a share still to give isn't told its others don't add up,
// and one with none given has every outlet it names.
fn test_a_splitters_shares_may_be_still_to_give() {
	three := beginning + '\n[unit.part]\ntype = "splitter"\nin = "gas"\nout = ["a", "b", "c"]\n'
	assert still(three + 'fractions = [0.2, 0.3, ""]\n').map(it.key) == ['fractions[2]']
	assert still(three).map(it.key) == ['fractions']
	l := checker().check(three, sheets, Kept{}).loaded or { panic('it did not load') }
	assert l.sheet.units[0].unit.outlet_ports() == ['out1', 'out2', 'out3']
	got := checker().check(three + 'fractions = [0.2, 0.3, 0.4]\n', sheets, Kept{})
	assert !got.clean && got.diagnostics[0].severity == .error
}

// A column as the application puts it down: its feed's stage inside a table,
// its specifications wanted once its ends are chosen.
fn test_a_column_put_down_has_all_of_it_to_give() {
	column := beginning + '\n[unit.col]\ntype = "column"\nfeed = "gas"\ndistillate = "d"\nbottoms = "b"\nfeeds = { feed = "" }\n'
	assert still(column).map(it.key) == ['stages', 'feeds.feed', 'condenser', 'reboiler', 'pressure']
	// A stage still to give is in the shortest column there is.
	short := still(column + 'stages = 2\n')
	assert short.map(it.key) == ['feeds.feed', 'condenser', 'reboiler', 'pressure']
	// How many specifications it takes isn't known by one end alone.
	one := column + 'condenser = "total"\n'
	assert still(one).map(it.key) == ['stages', 'feeds.feed', 'reboiler', 'pressure']
	ends := one + 'reboiler = "partial"\n'
	assert still(ends).map(it.key) == ['stages', 'feeds.feed', 'pressure', 'specs']
	// With no stage given to any, it has an inlet for each stream it lists.
	listed := column.replace('feed = "gas"', 'in = ["gas", ""]').replace('feeds = { feed = "" }\n', '')
	l := checker().check(listed, sheets, Kept{}).loaded or { panic('it did not load') }
	assert l.sheet.units[0].unit.inlet_ports() == ['feed', 'feed2']
	assert 'feeds' in still(listed).map(it.key)
	// A stage inside the column is asked of the ones given.
	more := column.replace('{ feed = "" }', '{ feed = 40 }') + 'stages = 12\n'
	got := checker().check(more, sheets, Kept{})
	assert !got.clean && got.diagnostics[0].severity == .error, '${got.diagnostics}'
}

const reacting = the_rest.all_before('[unit.tank]')

// A reactor put down before the file has a reaction waits for one, whichever
// type it is, and says so at its own key for them.
fn test_a_reactor_waits_for_the_files_reactions() {
	for kind, wants in {
		'conversion_reactor':  ['conversions']
		'equilibrium_reactor': ['reactions']
		'cstr':                ['reactions', 'volume']
		'pfr':                 ['reactions', 'volume']
	} {
		text := beginning + '\n[unit.r]\ntype = "${kind}"\nin = "gas"\nout = "made"\n'
		d := still(text)
		mut keys := d.map(it.key)
		keys.sort()
		assert keys == wants, kind
		assert d.any(it.message.contains('the file has no reactions yet')), kind
		// Before format 9, no reactor without them.
		got := checker().check(text.replace('format = 9', 'format = 6'), sheets, Kept{})
		assert !got.clean && got.diagnostics[0].message.contains("needs the file's reactions"), kind
	}
}

// Each step of a conversion reactor is judged by itself: one with something
// still to give doesn't excuse the next.
fn test_a_step_short_of_something_leaves_the_rest_checked() {
	steps := reacting + '\n[unit.r]\ntype = "conversion_reactor"\nin = "syngas"\nout = "made"\nconversions = [\n  { reaction = "synthesis", key = "CO", conversion = "" },\n  { reaction = "synthesis", key = "CO", conversion = 0.5 },\n]\n'
	assert still(steps).map(it.key) == ['conversions[0].conversion']
	wrong := checker().check(steps.replace('conversion = 0.5', 'conversion = 1.5'), sheets,
		Kept{})
	assert !wrong.clean, 'a conversion of 1.5 beside an unfinished step'
	none_ := reacting + '\n[unit.r]\ntype = "conversion_reactor"\nin = "syngas"\nout = "made"\nconversions = []\n'
	assert still(none_).map(it.key) == ['conversions']
}

// Ergun's equation needs the reactor's length and its packing, each asked for
// by itself; with all of them the bed is checked as any is.
fn test_a_bed_short_of_something_is_still_a_pfr() {
	bed := reacting + '\n[unit.r]\ntype = "pfr"\nin = "syngas"\nout = "made"\nvolume = "0.1 m^3"\npressure_drop = "ergun"\n'
	void, grain := 'catalyst.void_fraction', 'catalyst.particle_diameter'
	assert still(bed).map(it.key) == ['length', void, grain]
	assert still(bed + 'length = "2 m"\n').map(it.key) == [void, grain]
	packed := bed + 'length = "2 m"\ncatalyst = { loading = "300 kg/m^3", void_fraction = 0.4, particle_diameter = "3 mm" }\n'
	assert still(packed) == []
	assert still(packed.replace('length = "2 m"\n', '')).map(it.key) == ['length']
	assert still(packed.replace(', particle_diameter = "3 mm"', '')).map(it.key) == [grain]
}

// A reactor with nothing to run has the duty it will have, so what reads it
// still loads.
fn test_an_unfinished_reactors_duty_has_a_name() {
	text := reacting + '\n[unit.r]\ntype = "conversion_reactor"\nin = "syngas"\nout = "made"\nT = "500 K"\n\n[study.heat]\nvary = [{ key = "unit.r.T", values = ["500 K", "520 K"] }]\nreport = { heat = "r.duty" }\n'
	assert still(text).map(it.key) == ['conversions']
	adiabatic := text.replace('T = "500 K"\n\n[study.heat]', 'adiabatic = true\n\n[study.heat]').replace('key = "unit.r.T"',
		'key = "feed.syngas.T"')
	got := checker().check(adiabatic, sheets, Kept{})
	assert !got.clean && got.diagnostics[0].message.contains('duty'), '${got.diagnostics}'
}

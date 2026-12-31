// Every number that a unit's table may hold has a derivative (M13's D8): its
// own, from the unit, or by differences of that unit, and a type's new key
// fails here until it's one or the other.
import columns
import flowsheet
import os
import reactors

// by_differences are the keys that no unit takes exactly, and why. A Python unit's
// parameters are its class's to say (jacobian_test.v).
const by_differences = {
	'pipe.length':    whole_pipe
	'pipe.diameter':  whole_pipe
	'pipe.roughness': whole_pipe
	'pipe.rise':      whole_pipe
	'pipe.fittings':  whole_pipe
	'pipe.duty':      whole_pipe
	'pipe.U':         whole_pipe
	'pipe.outside_T': whole_pipe
}

// whole_pipe is why a pipe is differenced alone (M16's D17).
const whole_pipe = "the patterns of two phases' flow have edges"

// not_numbers are the keys that hold a count or a name, which nothing varies.
const not_numbers = {
	'column.stages':    'a count'
	'column.feeds':     "each feed's stage"
	'extractor.stages': 'a count'
}

fn makers() map[string]flowsheet.Maker {
	mut all := reactors.makers()
	for kind, maker in columns.makers() {
		all[kind] = maker
	}
	return all
}

fn test_every_number_is_taken_exactly_or_said_not_to_be() {
	l := flowsheet.load(os.join_path(@VMODROOT, 'testdata', 'flowsheets', 'methanol.toml'),
		makers: makers()
	)!
	mut kinds := flowsheet.built_in_makers().keys()
	kinds << makers().keys()
	kinds = kinds.filter(it != 'python')
	assert kinds.len == 22
	exact := exact_of_each()!
	for kind in kinds {
		taken := exact[kind] or {
			assert false, 'no flowsheet here has a ${kind}'
			continue
		}
		mut left := taken.clone()
		for k in flowsheet.unit_keys(kind, makers(), flowsheet.Context{ ...l.context, format: 11 }) {
			left = left.filter(it != k.key)
			name := '${kind}.${k.key}'
			// A list of names, of ports, reactions or compounds, is no number.
			named := k.kind == .list && k.key in ['in', 'out', 'reactions', 'inert']
			if k.kind in [.stream, .choice, .boolean, .text] || named || name in not_numbers {
				continue
			}
			assert k.key in taken || name in by_differences, '${name} has no derivative, and nothing says so'
		}
		// A reactor's drop may be the word "ergun", so its key reads as text.
		assert left == [], '${kind} says it takes ${left}, which its table has no key for'
	}
}

// exact_of_each is what each type says it takes exactly, from a unit of it in
// the repository's flowsheets, or here.
fn exact_of_each() !map[string][]string {
	mut files := []string{}
	for dir in ['testdata/flowsheets', 'examples'] {
		at := os.join_path(@VMODROOT, dir)
		for f in os.ls(at)! {
			if f.ends_with('.toml') {
				files << os.join_path(at, f)
			}
		}
	}
	files.sort()
	mut out := map[string][]string{}
	for f in files {
		// Only a file with a type not met yet is worth its flashes.
		text := os.read_file(f)!
		if text.split_into_lines().filter(it.starts_with('type = ')).all(it.all_after('"').all_before('"') in out) {
			continue
		}
		add(flowsheet.load(f, makers: makers()) or { continue }, mut out)
	}
	add(flowsheet.load_text('format = 10
[components]
names = ["n-pentane", "isopentane"]
[model]
equation = "PR"
[feed.f]
T = "400 K"
P = "1 bar"
molar_flows = { n-pentane = "1 mol/s" }
[reaction.first]
equation = "n-pentane = isopentane"
law = "power_law"
k = "1 mol/(m^3*s*Pa)"
orders = { n-pentane = 1 }
K = "none"
per = "volume"
[unit.stirred]
type = "cstr"
in = "f"
out = "g"
volume = "1 m^3"
[unit.tank]
type = "tank"
in = "g"
out = "h"
volume = "1 m^3"
', makers: makers())!, mut out)
	return out
}

fn add(l flowsheet.Loaded, mut out map[string][]string) {
	for i, p in l.sheet.units {
		u := p.unit
		out[l.types[i]] = if u is flowsheet.Differentiable { u.exact_inputs() } else { []string{} }
	}
}

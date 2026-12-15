// Feeds' flashes kept between loads (M14 step 2), for an editor that loads a
// file at each keystroke: a kept flash is the one a load without them makes,
// to the bit; an edited feed is flashed again, and the one it replaced
// forgotten; a change to what builds the fluids forgets them all.
import components
import flowsheet { Loaded }
import math
import os

const db = components.load_default() or { panic(err) }

fn flowsheets() []string {
	dir := os.join_path(@VMODROOT, 'testdata', 'flowsheets')
	return os.ls(dir) or { panic(err) }.filter(it.ends_with('.toml')).map(os.join_path(dir,
		it))
}

fn load_with(text string, dir string, kept ?&flowsheet.Flashes) !Loaded {
	return flowsheet.load_text(text,
		db:      db
		dir:     dir
		flashes: kept
	)!
}

// bits is every number in a load's feeds and estimates, to the bit.
fn bits(l Loaded) []u64 {
	mut out := []u64{}
	mut streams := l.sheet.feeds.map(it.stream)
	for name in l.params.estimates.keys() {
		streams << l.params.estimates[name]
	}
	for s in streams {
		for x in s.flows {
			out << math.f64_bits(x)
		}
		for x in [s.t, s.p, s.beta, s.h, s.s, s.v] {
			out << math.f64_bits(x)
		}
		for ph in s.result.phases {
			mut xs := ph.state.n.clone()
			xs << ph.state.ln_phi
			xs << [ph.state.v, ph.fraction]
			for x in xs {
				out << math.f64_bits(x)
			}
		}
	}
	return out
}

fn test_a_kept_flash_is_the_flash() {
	mut files := 0
	for path in flowsheets() {
		text := os.read_file(path) or { panic(err) }
		dir := os.dir(path)
		plain := load_with(text, dir, none) or { continue }
		kept := flowsheet.new_flashes()
		first := load_with(text, dir, kept)!
		n := kept.len()
		assert n > 0 || plain.sheet.feeds.len == 0, path
		second := load_with(text, dir, kept)!
		// The second load found every flash kept: none added, none swept.
		assert kept.len() == n, path
		assert bits(first) == bits(plain), path
		assert bits(second) == bits(plain), path
		files++
	}
	// The others need reactors' or columns' makers, which flowsheet can't
	// import: service/diagnostics_test.v keeps theirs.
	assert files >= 14, '${files} files'
}

fn test_a_kept_flash_solves_as_the_flash() {
	path := os.join_path(@VMODROOT, 'testdata', 'flowsheets', 'reference.toml')
	text := os.read_file(path) or { panic(err) }
	kept := flowsheet.new_flashes()
	load_with(text, '', kept)!
	a := load_with(text, '', none)!.solve()!
	b := load_with(text, '', kept)!.solve()!
	for name, x in a.streams {
		y := b.streams[name] or { panic(name) }
		assert x.t == y.t && x.p == y.p && x.h == y.h && x.flows == y.flows, name
	}
}

fn test_an_edited_feed_is_flashed_again_and_its_old_flash_forgotten() {
	path := os.join_path(@VMODROOT, 'testdata', 'flowsheets', 'reference.toml')
	text := os.read_file(path) or { panic(err) }
	assert text.count('T = "300 K"') == 1
	kept := flowsheet.new_flashes()
	load_with(text, '', kept)!
	n := kept.len()
	warmer := text.replace('T = "300 K"', 'T = "301 K"')
	edited := load_with(warmer, '', kept)!
	assert kept.len() == n
	assert bits(edited) == bits(load_with(warmer, '', none)!)
	// A load that fails keeps them all, for the keystroke that mends it.
	load_with(text.replace('T = "300 K"', 'T = "300 kg"'), '', kept) or {
		assert kept.len() == n
		back := load_with(text, '', kept)!
		assert kept.len() == n
		assert bits(back) == bits(load_with(text, '', none)!)
		return
	}
	assert false, 'a temperature in kg read'
}

fn test_another_fluid_forgets_every_flash() {
	path := os.join_path(@VMODROOT, 'testdata', 'flowsheets', 'reference.toml')
	text := os.read_file(path) or { panic(err) }
	assert text.count('equation = "PR"') == 1
	kept := flowsheet.new_flashes()
	load_with(text, '', kept)!
	srk := text.replace('equation = "PR"', 'equation = "SRK"')
	l := load_with(srk, '', kept)!
	assert bits(l) == bits(load_with(srk, '', none)!)
	// A comment, or a unit's setting, builds no fluid: every flash is kept.
	n := kept.len()
	again := load_with('# a comment\n' + srk.replace('outlet_T = "230 K"', 'outlet_T = "231 K"'),
		'', kept)!
	assert kept.len() == n
	assert bits(again) == bits(l)
}

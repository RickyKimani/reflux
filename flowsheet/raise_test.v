module flowsheet

import math

// A recycle's pressure (raise.v): the highest that closes it, whatever it
// begins from.

const pressure_head = '[components]
names = ["propane", "n-pentane"]
[model]
equation = "PR"
'

fn feed_at(name string, bar string) string {
	return '[feed.${name}]
T = "300 K"
P = "${bar} bar"
flow = "10 mol/s"
mole_fractions = { propane = 0.4, n-pentane = 0.6 }
'
}

// A drum's liquid goes half back, with no drop on the way.
const round = '[unit.mix]
type = "mixer"
in = ["back", "f"]
out = "mixed"
[unit.warm]
type = "heater"
in = "mixed"
out = "hot"
outlet_T = "350 K"
[unit.drum]
type = "flash_drum"
in = "hot"
vapour = "gas"
liquid = "liquid"
duty = "0 W"
[unit.split]
type = "splitter"
in = "liquid"
out = ["back", "product"]
fractions = [0.5, 0.5]
'

fn by_method(method string, body string) !Loaded {
	return load_text('format = 10\n' + pressure_head + body + '[solver]\nmethod = "${method}"\ntol = 1e-11\nmax_iterations = 300\n')!
}

const every_method = ['direct', 'wegstein', 'broyden', 'newton']

fn agree(a Solution, b Solution, what string) {
	for name, s in a.streams {
		o := b.streams[name]
		assert math.abs(s.p - o.p) <= 1e-9 * o.p, '${what}: ${name} at ${s.p} against ${o.p}'
		assert math.abs(s.total() - o.total()) <= 1e-7 * (1.0 + o.total()), '${what}: ${name}: ${s.total()} against ${o.total()}'
	}
}

// Begun from a neighbour's answer at another pressure, up or down, each method
// gives the cold solve's. Before M13 a study by direct substitution kept the
// first point's pressure on the way up, and said nothing.
fn test_a_neighbour_at_another_pressure() {
	for method in every_method {
		mut last := by_method(method, feed_at('f', '5') + round)!.solve()!
		assert last.streams['back'].p == 5e5
		for k, bar in ['6', '9', '8', '4', '7.5'] {
			// With more of the feed each time, or the loop would close on the first
			// pass at the pressure it had.
			l := by_method(method, feed_at('f', bar).replace('"10 mol/s"', '"${11 + k} mol/s"') + round)!
			cold := l.solve()!
			assert cold.streams['back'].p == bar.f64() * 1e5
			warm := l.solve_from(Start{ last: last })!
			agree(warm, cold, '${method} at ${bar} bar')
			assert method != 'newton' || warm.history[0].solved_by == 'newton', '${bar}: ${warm.history[0].solved_by}, ${warm.history[0].residuals}'
			passes, whole := warm.history[0].residuals.len, cold.history[0].residuals.len
			println('${method} at ${bar} bar: ${whole} passes cold, ${passes} warm')
			// Raised after the first pass, not once it has closed at the wrong one.
			assert passes <= whole + 2, '${method}: ${passes} passes, ${whole} cold'
			last = warm
		}
	}
}

// A valve before the mixer keeps its feed's enthalpy whatever it lets it down to,
// so a neighbour's recycle closes at once, at the neighbour's pressure.
fn test_a_recycle_closed_already_at_another_pressure() {
	body := fn (bar string) string {
		return feed_at('high', '15') + round + '[unit.let]
type = "valve"
in = "high"
out = "f"
outlet_P = "${bar} bar"
'
	}
	for method in every_method {
		last := by_method(method, body('6'))!.solve()!
		l := by_method(method, body('8'))!
		cold, warm := l.solve()!, l.solve_from(Start{ last: last })!
		assert cold.streams['back'].p == 8e5
		agree(warm, cold, '${method}, let down')
		// Or by an estimate that's the answer at another pressure.
		x := last.streams['back']
		guess := '[estimate.back]\nT = "${x.t} K"\nP = "6 bar"\nmolar_flows = { propane = "${x.flows[0]} mol/s", n-pentane = "${x.flows[1]} mol/s" }\n'
		guessed := torn_at(method, '["back"]', guess + body('8'))!.solve()!
		agree(guessed, cold, '${method}, from an estimate')
	}
}

// Two recycles, one within the other, and a pump between: the inner one is at
// the pump's pressure, not the feed's its tear might begin at, where every
// method left it before M13. The outer one comes back below the feed by its
// valve, and is left there.
fn test_a_recycle_behind_a_pump() {
	// One stream on both loops for a tear, then each recycle for its own, and those
	// two from estimates, each at a pressure that isn't its own.
	mut estimates := ''
	for name, bar in {
		'r1': '9.5'
		'r2': '12'
	} {
		estimates += '[estimate.${name}]\nT = "300 K"\nP = "${bar} bar"\nmolar_flows = { propane = "1 mol/s", n-pentane = "2 mol/s" }\n'
	}
	for n in 0 .. 3 * every_method.len {
		method := every_method[n % every_method.len]
		tears := if n < every_method.len { '[]' } else { '["r1", "r2"]' }
		guessed := if n < 2 * every_method.len { '' } else { estimates }
		mut last := ?Solution(none)
		for bar, back in {
			'20': '8'
			'15': '7'
			'25': '9'
		} {
			l := torn_at(method, tears, guessed + feed_at('f', '10') + '[unit.one]
type = "mixer"
in = ["f", "r1"]
out = "a"
[unit.lift]
type = "pump"
in = "a"
out = "b"
outlet_P = "${bar} bar"
efficiency = 0.75
[unit.two]
type = "mixer"
in = ["b", "r2"]
out = "c"
[unit.inner]
type = "splitter"
in = "c"
out = ["r2", "d"]
fractions = [0.3, 0.7]
[unit.down]
type = "valve"
in = "d"
out = "e"
outlet_P = "${back} bar"
[unit.outer]
type = "splitter"
in = "e"
out = ["r1", "product"]
fractions = [0.3, 0.7]
')!
			cold := l.solve()!
			for name, p in {
				'a':       back.f64() * 1e5
				'b':       bar.f64() * 1e5
				'c':       bar.f64() * 1e5
				'r2':      bar.f64() * 1e5
				'product': back.f64() * 1e5
			} {
				assert cold.streams[name].p == p, '${method}: ${name} at ${cold.streams[name].p}, with the pump at ${bar} bar'
			}
			if from := last {
				agree(l.solve_from(Start{ last: from })!, cold, '${method}, the pump at ${bar} bar')
			}
			last = cold
		}
	}
}

// A specification that varies the feed's pressure, up and down.
fn test_a_specification_of_the_feeds_pressure() {
	for want in [9e5, 6.5e5] {
		at := by_method('wegstein', feed_at('f', '${want / 1e5}') + round)!.solve()!
		x := at.streams['gas'].total()
		for method in every_method {
			l := by_method(method, feed_at('f', '7') + round + '[spec.s]
vary = "feed.f.P"
between = ["6 bar", "12 bar"]
until = "gas.F = ${x} mol/s"
')!
			s := l.solve()!
			assert math.abs(s.streams['f'].p - want) <= 1e-7 * want, '${method}: ${s.streams['f'].p} for ${want}'
			assert math.abs(s.streams['back'].p - s.streams['f'].p) <= 1e-9 * want
			assert method != 'newton' || s.history[0].solved_by == 'newton'
		}
	}
}

// A valve sends the recycle back below the feed: it's meant to, and stays so,
// from a cold start and a warm one. A pump makes up a drop: the feed's again.
fn test_a_recycle_that_sets_its_own_is_left() {
	for method in every_method {
		low := feed_at('f', '9') + round.replace('in = ["back", "f"]', 'in = ["low", "f"]') + '[unit.let]
type = "valve"
in = "back"
out = "low"
outlet_P = "7 bar"
'
		l := by_method(method, low)!
		cold := l.solve()!
		assert cold.streams['mixed'].p == 7e5 && cold.streams['f'].p == 9e5
		mut warm := l.solve_from(Start{ last: cold })!
		agree(warm, cold, '${method}, the valve')
		// Those that begin from a neighbour's tears are there already.
		if method in ['direct', 'newton'] {
			assert warm.history[0].residuals.len <= 2, '${method}: ${warm.history[0].residuals.len} passes'
		}

		made_up := fn (bar string) string {
			return feed_at('f', bar) + round.replace('in = ["back", "f"]', 'in = ["up", "f"]').replace('outlet_T = "350 K"', 'outlet_T = "350 K"\npressure_drop = "0.37 psi"') + '[unit.lift]
type = "pump"
in = "back"
out = "up"
delta_P = "0.37 psi"
efficiency = 0.75
'
		}
		start := by_method(method, made_up('6'))!.solve()!
		m := by_method(method, made_up('9'))!
		whole := m.solve()!
		assert math.abs(whole.streams['mixed'].p - 9e5) <= 1e-3
		warm = m.solve_from(Start{ last: start })!
		agree(warm, whole, '${method}, the pump')
	}
}

// solver_at is a solver at a solution, its only block in hand.
fn solver_at(l Loaded, sol Solution) !Solver {
	mut s := l.at_solution(sol)!
	s.block = sol.plan.blocks.filter(it.tears.len > 0)[0]
	return s
}

// A pass is only spent on a probe where a recycle comes back lowest: not where
// the feed is, and not where they're level.
fn test_when_its_looked_for() {
	pumped := fn (bar string) string {
		return feed_at('f', '9') + round.replace('in = ["back", "f"]', 'in = ["up", "f"]') + '[unit.lift]
type = "pump"
in = "back"
out = "up"
outlet_P = "${bar} bar"
efficiency = 0.75
'
	}
	for bar in ['9', '12'] {
		l := by_method('wegstein', pumped(bar))!
		s := solver_at(l, l.solve()!)!
		assert s.streams['mixed'].p == 9e5
		assert !s.led_from_within(), bar
	}
	low := by_method('wegstein', feed_at('f', '9') + round.replace('in = ["back", "f"]', 'in = ["low", "f"]') + '[unit.let]
type = "valve"
in = "back"
out = "low"
outlet_P = "7 bar"
')!
	assert solver_at(low, low.solve()!)!.led_from_within()
}

fn torn_at(method string, tears string, body string) !Loaded {
	return load_text('format = 10\n' + pressure_head + body + '[solver]\nmethod = "${method}"\ntears = ${tears}\ntol = 1e-11\nmax_iterations = 300\n')!
}

// Two tears at one mixer, one of them with no flow, whose pressure says
// nothing: a drum that makes no liquid has its vapour half back.
fn test_a_recycle_beside_an_empty_one() {
	body := fn (bar string) string {
		return feed_at('f', bar) + '[unit.mix]
type = "mixer"
in = ["back", "none", "f"]
out = "mixed"
[unit.warm]
type = "heater"
in = "mixed"
out = "hot"
outlet_T = "420 K"
[unit.drum]
type = "flash_drum"
in = "hot"
vapour = "gas"
liquid = "none"
duty = "0 W"
[unit.split]
type = "splitter"
in = "gas"
out = ["back", "product"]
fractions = [0.5, 0.5]
'
	}
	for method in every_method {
		last := torn_at(method, '["back", "none"]', body('3'))!.solve()!
		l := torn_at(method, '["back", "none"]', body('4'))!
		cold, warm := l.solve()!, l.solve_from(Start{ last: last })!
		assert cold.streams['none'].total() == 0.0 && cold.streams['mixed'].p == 4e5
		agree(warm, cold, '${method}, beside an empty one')
	}
}

// A second mixer the recycle passes, held lower by a feed of its own, doesn't
// follow it up, and says nothing of how far it can go.
fn test_a_recycle_past_a_lower_feed() {
	body := fn (bar string) string {
		return feed_at('f', bar) + feed_at('g', '3') + round.replace('in = ["back", "f"]', 'in = ["back", "f", "up"]').replace('["back", "product"]', '["back", "side", "product"]').replace('[0.5, 0.5]', '[0.3, 0.2, 0.5]') + '[unit.second]
type = "mixer"
in = ["side", "g"]
out = "joined"
[unit.cool]
type = "heater"
in = "joined"
out = "cold"
outlet_T = "280 K"
[unit.lift]
type = "pump"
in = "cold"
out = "up"
outlet_P = "20 bar"
efficiency = 0.75
'
	}
	for method in every_method {
		last := by_method(method, body('6'))!.solve()!
		l := by_method(method, body('8'))!
		cold, warm := l.solve()!, l.solve_from(Start{ last: last })!
		assert cold.streams['mixed'].p == 8e5 && cold.streams['joined'].p == 3e5
		agree(warm, cold, '${method}, past a lower feed')
	}
}

// Two tears on one loop, a valve's outlet and a stream that follows it: raised
// together the second comes back raised, and alone it doesn't, so neither holds
// a pressure of its own.
fn test_two_tears_on_a_valves_loop() {
	body := feed_at('f', '9') + feed_at('g', '9') + round.replace('in = ["back", "f"]', 'in = ["low", "f"]').replace('in = "mixed"', 'in = "both"') + '[unit.second]
type = "mixer"
in = ["mixed", "g"]
out = "both"
[unit.let]
type = "valve"
in = "back"
out = "low"
outlet_P = "7 bar"
'
	for method in every_method {
		l := torn_at(method, '["low", "both"]', body)!
		cold := l.solve()!
		assert cold.streams['both'].p == 7e5
		agree(l.solve_from(Start{ last: cold })!, cold, '${method}, two tears')
	}
}

// A pump that already gives what it's asked for won't take a higher inlet: the
// probe is refused, and the loop is left as it was, to the last bit. It needs an
// estimate, since the feed's pressure is over the pump's.
fn test_a_probe_refused() {
	body := '[estimate.up]\nT = "350 K"\nP = "7 bar"\nmolar_flows = { propane = "1 mol/s", n-pentane = "5 mol/s" }\n' + feed_at('f', '9') + round.replace('in = ["back", "f"]', 'in = ["up", "f"]') + '[unit.lift]
type = "pump"
in = "back"
out = "up"
outlet_P = "7 bar"
efficiency = 0.75
'
	for method in every_method {
		l := by_method(method, body)!
		cold := l.solve()!
		assert cold.streams['mixed'].p == 7e5
		mut s := solver_at(l, cold)!
		before := s.streams.clone()
		for name in s.block.tears {
			s.tears_from[name] = s.streams[name]
		}
		assert !s.raised()!
		for name, x in before {
			assert s.streams[name].p == x.p && s.streams[name].h == x.h
		}
	}
}

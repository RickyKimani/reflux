module flowsheet

import math

// The pressure of a recycle that sets none of its own (M13).
//
// A mixer's outlet is at the lowest of its inlets' pressures. Where a recycle
// comes back to one at the pressure it left it at, with no drop on the way or
// with one that a pump makes up, any pressure below the feed's closes it: the
// recycle is the lowest, and holds itself there. The pressure it has is the
// highest that closes it, the feed's, and that's where a solve ends which
// begins with nothing in the recycle. One that begins from a stream, a
// neighbour's answer at a lower pressure say, has to be raised to it.

// raised raises such a recycle to where another inlet of one of its mixers is
// as low, and says whether it did. It's asked after a pass, whose tears came
// back at the pressures they went in at. A probe tells the recycle from one
// that comes back low because a valve in it says so: raise its tears by a
// millionth, and see if they come back raised.
fn (mut s Solver) raised() !bool {
	b := s.block
	n := s.nc + 2
	if b.tears.len == 0 || !s.led_from_within() {
		return false
	}
	x := s.tear_values()
	mut up := []int{}
	for t, name in b.tears {
		p := x[t * n + s.nc]
		began := s.tears_from[name] or { return false }
		if !(math.abs(began.p - p) <= s.level() * p) {
			return false
		}
		up << t
	}
	streams, runs, from := s.streams.clone(), s.runs.clone(), s.tears_from.clone()
	easy := s.easy
	for up.len > 0 {
		by := pressure_probe * s.lowest(b.tears)
		s.raise(x, up, by) or { break }
		s.pass(b) or {
			if s.stopped {
				return err
			}
			break // a unit won't take it, so what's there stands
		}
		mut rose := map[string]bool{}
		for name, stream in s.streams {
			rose[name] = stream.p - streams[name].p > 0.5 * by
		}
		s.streams, s.runs, s.tears_from = streams.clone(), runs.clone(), from.clone()
		s.easy = easy
		held := up.filter(rose[b.tears[it]])
		if held.len == up.len {
			gap := s.headroom(rose)
			if math.is_inf(gap, 1) {
				return false
			}
			// Over it by a hair: the lowest is then the other's to the last bit.
			s.raise(x, up, gap * (1.0 + 1e-9))!
			return true
		}
		up = held.clone()
	}
	s.streams, s.runs, s.tears_from = streams.clone(), runs.clone(), from.clone()
	s.easy = easy
	return false
}

// pressure_probe is how far the tears are raised to see what follows them, as a
// fraction of the lowest of them.
const pressure_probe = 1e-6

// level is how near two pressures are the same, as a fraction of them: what the
// tears may be left open by.
fn (s Solver) level() f64 {
	return math.max(s.params.tol, 1e-12)
}

fn (s Solver) lowest(names []string) f64 {
	mut least := math.inf(1)
	for name in names {
		least = math.min(least, s.streams[name].p)
	}
	return least
}

// raise puts the tears at these variables, some of them this much higher.
fn (mut s Solver) raise(x []f64, up []int, by f64) ! {
	mut to := x.clone()
	for t in up {
		to[t * (s.nc + 2) + s.nc] += by
	}
	s.set_tears(to)!
}

// led_from_within is whether a unit of the block has a stream the block makes
// as the lowest of its inlets, below all the others. Nothing else holds a
// recycle's pressure down, and it takes no pass to see.
fn (s Solver) led_from_within() bool {
	fed := s.fed(s.block)
	for i in s.block.units {
		names := s.sheet.units[i].inlets.filter(s.streams[it].total() > 0.0)
		if names.len < 2 {
			continue
		}
		least := s.lowest(names)
		if names.any(s.streams[it].p <= least * (1.0 + s.level()) && it in fed) {
			continue
		}
		if names.any(s.streams[it].p > least * (1.0 + s.level())) {
			return true
		}
	}
	return false
}

// headroom is how far the streams that rise together can before one of them is
// level with an inlet beside it that doesn't, at a unit whose outlet follows it.
fn (s Solver) headroom(rose map[string]bool) f64 {
	mut least := math.inf(1)
	for i in s.block.units {
		u := s.sheet.units[i]
		names := u.inlets.filter(s.streams[it].total() > 0.0)
		if !u.outlets.any(rose[it]) || !names.any(rose[it]) {
			continue
		}
		p := s.lowest(names)
		for name in names {
			if !rose[name] {
				least = math.min(least, s.streams[name].p - p)
			}
		}
	}
	return least
}

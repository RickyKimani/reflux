module flowsheet

// What stands in for a unit on the way to a recycle's answer (M16 step 2).
//
// A recycle's first passes have in them what its answer hasn't. A feed warmed by its
// own product meets nothing on the exchanger's hot side, since the recycle begins
// empty, and then something not yet hot enough. The exchanger is right to refuse
// either, and the loop would never get to where it can do as it's asked. So while a
// block's tears are still moving, a unit may name another to be calculated in its
// place. An answer has none: tears that close with one still in place are refused, in
// the unit's own words.

// StandsIn is a unit that has one: what to calculate instead on inlets it refused, or
// none where nothing would do.
pub interface StandsIn {
	stand_in(inlets []Stream) ?Unit
}

// stand_in is a refused unit's, if the pass in hand may have one.
fn (s Solver) stand_in(u Unit, inlets []Stream) ?Unit {
	if !s.easy {
		return none
	}
	if u is StandsIn {
		return u.stand_in(inlets)
	}
	return none
}

// begun_empty is a unit's refusal on a pass that a recycle began with nothing in it,
// with what may get past it: a column asked for more than its fresh feed alone brings,
// say, which nothing stands in for. A python unit's own failure stays in its own words.
fn (s Solver) begun_empty(b Block, refusal IError) IError {
	empty := b.tears.filter((s.tears_from[it] or { Stream{} }).total() == 0.0)
	if empty.len == 0 || refusal !is FlowsheetError {
		return refusal
	}
	e := refusal as FlowsheetError
	if e.kind == .unit_failed {
		return refusal
	}
	return FlowsheetError{
		...e
		reason: '${e.reason} (${empty.join(' and ')} ${if empty.len > 1 {
			'begin'
		} else {
			'begins'
		}} with no flow, on the way round a recycle: if there is an answer, an [estimate] of ${if empty.len > 1 {
			'them'
		} else {
			'it'
		}} may reach it)'
	}
}

// closed is the block in hand solved, by this method, or refused where a unit of it
// is still stood in for.
fn (mut s Solver) closed(by string) ! {
	for i in s.block.units {
		if why := s.runs[i].why {
			return why
		}
	}
	s.loops_stand()!
	s.solved_by = by
}

// still_stood is what a unit still stood in for couldn't do, for tears that never
// closed: likely why.
fn (s Solver) still_stood() string {
	for i in s.block.units {
		if why := s.runs[i].why {
			return '; at the last, ${why.msg().all_after('flowsheet: ')}'
		}
	}
	return ''
}

// stand_in is an exchanger whose streams go past each other, each as it came, where
// there's nothing to exchange: a side empty, or the hot no hotter than the cold.
// Otherwise it exchanges nearly all its inlets have, to a hundredth of the difference
// between them.
pub fn (x HeatExchanger) stand_in(inlets []Stream) ?Unit {
	hot, cold := inlets[0], inlets[1]
	least := 0.01 * (hot.t - cold.t)
	if hot.total() == 0.0 || cold.total() == 0.0 || !(least > 0.0) {
		return Unit(HeatExchanger{
			...x
			mode: .duty
			past: true
		})
	}
	return Unit(HeatExchanger{
		...x
		mode:  .min_approach
		value: least
	})
}

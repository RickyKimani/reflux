module envelope

// What `reflux envelope`'s JSON and the C API's (M12's D16) hold of an
// envelope, a composition's critical points and a binary diagram, as plain
// values: each object's keys as docs/report-format.md's envelope report
// lists them, and a subset's mole fractions as the whole fluid's.

// LinePoint is one point of an envelope's line.
pub struct LinePoint {
pub:
	t          f64   // K
	p          f64   // Pa
	liquid     []f64 // mole fractions, the whole fluid's
	vapour     []f64
	metastable bool
}

// TP is a point of the line by its T and P alone: a crossing, the
// cricondenbar, the cricondentherm.
pub struct TP {
pub:
	t f64 // K
	p f64 // Pa
}

// CriticalPoint is one of a composition's critical points.
pub struct CriticalPoint {
pub:
	t      f64 // K
	p      f64 // Pa
	v      f64 // m³/mol
	stable bool
}

// DiagramBranch is one trace of a binary diagram, from a pure compound.
pub struct DiagramBranch {
pub:
	from   string
	points []DiagramPoint
	end    string // "pure", "critical", "split" or "no_answer"
	ended  string
}

// DiagramPoint is a binary diagram's point: the first compound's liquid
// and vapour mole fractions, x and y, at T and P.
pub struct DiagramPoint {
pub:
	x f64
	y f64
	t f64 // K
	p f64 // Pa
}

// DiagramAzeotrope is a binary diagram's azeotrope.
pub struct DiagramAzeotrope {
pub:
	x               f64
	t               f64 // K
	p               f64 // Pa
	minimum_boiling bool
}

// line_points is the envelope's line, its mole fractions those of a fluid
// of nc compounds of which it kept keep (subset_of), the rest 0.
pub fn (e Envelope) line_points(keep []int, nc int) []LinePoint {
	return e.points.map(LinePoint{it.t, it.p, spread(it.liquid, keep, nc), spread(it.vapour, keep, nc), it.metastable})
}

// crossings is where the line's K pass through 1, in the trace's order.
pub fn (e Envelope) crossings() []TP {
	return e.criticals.map(TP{it.t, it.p})
}

// tp is a point of the line by its T and P, or none.
pub fn tp(p ?EnvelopePoint) ?TP {
	q := p or { return none }
	return TP{q.t, q.p}
}

// critical_points_of is critical_points' answer as plain values.
pub fn critical_points_of(cs []Critical) []CriticalPoint {
	return cs.map(CriticalPoint{it.t, it.p, it.v, it.stable})
}

// branches_of is the diagram's traces, each from its pure compound by
// names[from].
pub fn (d BinaryDiagram) branches_of(names []string) []DiagramBranch {
	return d.branches.map(DiagramBranch{
		from:   names[it.from]
		points: it.points.map(DiagramPoint{it.x[0], it.y[0], it.t, it.p})
		end:    it.end.str()
		ended:  it.ended
	})
}

// azeotropes_of is the diagram's azeotropes as plain values.
pub fn (d BinaryDiagram) azeotropes_of() []DiagramAzeotrope {
	return d.azeotropes.map(DiagramAzeotrope{it.x, it.t, it.p, it.minimum_boiling})
}

// spread is a subset's mole fractions as the whole fluid's, its absent
// compounds 0.
pub fn spread(x []f64, keep []int, nc int) []f64 {
	mut out := []f64{len: nc}
	for k, i in keep {
		out[i] = x[k]
	}
	return out
}

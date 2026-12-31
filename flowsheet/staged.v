module flowsheet

import flash
import numeric
import thermo

// What a column unit gives the flowsheet besides its streams (M7's D15): its
// stages, its specs as met, how it was solved, and what it starts from at a
// neighbouring point; and a shortcut column's design. The columns module
// fills them, since flowsheet doesn't import it (M4's D1).

// StageResult is one stage of a column's answer.
pub struct StageResult {
pub:
	t f64 // K
	p f64 // Pa
	// the vapour and liquid leaving the stage, the draws apart, mol/s
	v f64
	l f64
	// each phase's mole fractions, each of the fluid's components, and K =
	// y/x (0 for a component in no feed), or on a tray with an efficiency what they'd be
	// apart in equilibrium, φᴸ/φⱽ
	x []f64
	y []f64
	k []f64
	// each phase's molar enthalpy, J/mol; a total condenser's vapour is
	// incipient, its liquid at its subcooled T as it leaves
	h_liquid f64
	h_vapour f64
	// a tray's Murphree efficiency (M16's D12), 1 for an equilibrium stage
	efficiency f64 = 1.0
}

// ColumnSpecResult is a column's spec as met: its two sides, in SI, and how
// far apart they are over its scale.
pub struct ColumnSpecResult {
pub:
	text     string
	lhs      f64
	rhs      f64
	residual f64
}

// ColumnResult is a column's answer.
pub struct ColumnResult {
pub:
	stages []StageResult
	specs  []ColumnSpecResult
	// how it was solved: the method that finished it, its iterations, the
	// worst row's size at each, inside-out's outer and inner iterations
	// (0 if it didn't run), and why inside-out didn't give the start, if it
	// didn't
	method     string
	iterations int
	norms      []f64
	outer      int
	inner      int
	fallback   string
	// the solver's own variables and border, for a warm start (Warm)
	x []f64
	u []f64
}

// ShortcutResult is a shortcut column's design (M7's D4).
pub struct ShortcutResult {
pub:
	n_min      f64
	r_min      f64
	r          f64
	n          f64 // equilibrium stages, a partial reboiler's among them
	n_rect     f64
	n_strip    f64
	feed_stage int
	alpha      []f64 // over the heavy key, each component's
	q          f64   // the feed's liquid fraction
	t_top      f64   // K
	t_bottom   f64
}

// ExtractorStage is one stage of an extractor's answer (M16's D14), the first the one its
// feed enters: its raffinate goes on to the next stage, and its extract to the one before.
pub struct ExtractorStage {
pub:
	t         f64 // K
	p         f64 // Pa
	raffinate f64 // the flow of each liquid leaving it, mol/s
	extract   f64
	x         []f64 // the raffinate's mole fractions, each of the fluid's components
	y         []f64 // the extract's
	k         []f64 // y/x: 0 for a component in neither inlet
	duty      f64   // W, what holds it at its T: 0 where no heat is added
}

// Share is how much of a component does something, as a part of all of it that's fed.
pub struct Share {
pub:
	component int
	fraction  f64
}

// ExtractorResult is an extractor's answer.
pub struct ExtractorResult {
pub:
	stages []ExtractorStage
	// taken is how much of each component that comes mostly with the feed leaves in the
	// extract, and lost how much of each that comes mostly with the solvent leaves in the
	// raffinate.
	taken      []Share
	lost       []Share
	iterations int
	norms      []f64  // the worst row at each iteration, over the size of its terms
	start      string // what it was solved from
	// the solver's own variables, for a warm start
	x []f64
}

// phase_stream is a stream that is one phase at its state: a column's
// product, the state of its stage's phase (M7's criterion 2), not a flash's
// answer. Its flows are in mol/s, and st is the phase at the stream's
// composition, one mole in all, as a flash's phases are. Its result's
// stability is the column's to have shown (D9): its path is a single
// phase's, with no trials of its own.
pub fn phase_stream(fl thermo.Fluid, flows []f64, st thermo.State) Stream {
	label := fl.model.phase_label(st)
	total := numeric.sum(flows)
	mut z := []f64{len: flows.len}
	for i, f in flows {
		z[i] = if total > 0.0 { f / total } else { 0.0 }
	}
	pr := fl.props(st)
	vapour := label == .vapor
	return Stream{
		flows:  flows.clone()
		t:      st.t
		p:      st.p
		beta:   if vapour { 1.0 } else { 0.0 }
		h:      pr.h
		s:      pr.s
		v:      st.v
		result: flash.FlashResult{
			t:         st.t
			p:         st.p
			z:         z
			beta:      if vapour { 1.0 } else { 0.0 }
			phases:    [flash.Phase{label, st, 1.0}]
			path:      .single_phase
			stability: flash.Stability{
				stable: true
			}
		}
	}
}

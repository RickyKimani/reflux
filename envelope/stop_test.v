// M14 step 5 (D14): an envelope or a binary diagram stopped at its next
// point, refused as cancelled; never stopped, the same bits as with no
// stop at all.
import components
import envelope
import thermo

fn pr_of(names []string) !thermo.PhaseModel {
	db := components.open(components.data_root(), [])!
	mut cs := []thermo.Component{}
	for n in names {
		cs << db.find(n)!.component()!
	}
	return thermo.by_roots(thermo.new_cubic(.pr, cs)!)
}

// Asks counts the times it's asked, and stops from the after-th.
struct Asks {
mut:
	asked int
	after int = -1
}

fn (mut a Asks) stop() bool {
	a.asked++
	return a.after >= 0 && a.asked > a.after
}

fn test_an_envelope_stops_at_its_next_point() {
	m := pr_of(['methane', 'ethane'])!
	plain := envelope.envelope(m, [0.5, 0.5])!
	mut never := &Asks{}
	watched := envelope.envelope(m, [0.5, 0.5], stop: never)!
	assert watched.points.map(it.t) == plain.points.map(it.t)
	assert watched.points.map(it.p) == plain.points.map(it.p)
	assert never.asked == plain.points.len
	mut a := &Asks{
		after: 5
	}
	envelope.envelope(m, [0.5, 0.5], stop: a) or {
		assert envelope.is_cancelled(err), err.msg()
		assert a.asked == 6
		return
	}
	assert false, 'not stopped'
}

fn test_a_binary_diagram_stops() {
	m := pr_of(['methane', 'ethane'])!
	plain := envelope.pxy(m, 200.0)!
	mut never := &Asks{}
	watched := envelope.pxy(m, 200.0, stop: never)!
	assert watched.branches.map(it.points.map(it.p)) == plain.branches.map(it.points.map(it.p))
	mut a := &Asks{
		after: 3
	}
	envelope.pxy(m, 200.0, stop: a) or {
		assert envelope.is_cancelled(err), err.msg()
		return
	}
	assert false, 'not stopped'
}

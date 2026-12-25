// The splitter by an outlet's flow (M7 step 11, D18): DWSIM's flow spec,
// as CAT 1 recycles 3 mol/s of its water.
import flowsheet
import math

const split = 'format = 6

[components]
names = ["methane", "ethane"]

[model]
equation = "PR"

[feed.feed]
T = "300 K"
P = "10 bar"
flow = "10 mol/s"
mole_fractions = { methane = 0.6, ethane = 0.4 }

[unit.split]
type = "splitter"
in = "feed"
out = ["back", "rest"]
flows = { back = "3 mol/s" }
'

fn refused(t string) string {
	flowsheet.load_text(t) or { return err.msg() }
	return 'loaded'
}

// The outlet given its flow takes it, exactly, at the inlet's composition,
// and the other the rest; either outlet may be the one; the flow can be
// varied; and a flow above the inlet's is refused, saying so.
fn test_an_outlet_by_its_flow() {
	l := flowsheet.load_text(split)!
	sol := l.solve()!
	back := sol.streams['back']
	rest := sol.streams['rest']
	assert math.abs(back.total() - 3.0) <= 1e-15 && math.abs(rest.total() - 7.0) <= 1e-15
	assert math.abs(back.flows[0] / back.total() - 0.6) <= 1e-15
	assert back.t == 300.0 && rest.p == 10e5
	other := flowsheet.load_text(split.replace('flows = { back = "3 mol/s" }', 'flows = { rest = "3 mol/s" }'))!.solve()!
	assert math.abs(other.streams['rest'].total() - 3.0) <= 1e-15
	input := l.input('unit.split.flows.back')!
	assert input.value == 3.0
	moved := l.with([input], [4.5])!.solve()!
	assert math.abs(moved.streams['back'].total() - 4.5) <= 1e-15
	big := flowsheet.load_text(split.replace('"3 mol/s"', '"12 mol/s"'))!
	big.solve() or {
		assert err.msg().contains('more than the 10.0 mol/s coming in'), err.msg()
		return
	}
	assert false, 'a flow above the inlet was taken'
}

// What the file refuses: an outlet it hasn't, both kinds of spec, a flow
// spec in a file of an earlier format.
fn test_refused() {
	assert refused(split) == 'loaded'
	assert refused(split.replace('flows = { back = "3 mol/s" }', 'flows = { front = "3 mol/s" }')).contains('unit.split.flows.front: no outlet front: its outlets are back and rest')
	assert refused(split.replace('flows = { back = "3 mol/s" }', 'flows = { back = "3 mol/s" }\nfractions = [0.5, 0.5]')).contains('unit.split')
	assert refused(split.replace('format = 6', 'format = 5')).contains("a splitter by an outlet's flow needs format 6 (M7)")
}

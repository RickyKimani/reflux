module dynamics

import flowsheet
import os
import reactors

// What sets each flow, as the application lists it (M13 step 17): each answer is the
// network's own, which the runs are made of.

fn flows_file(name string) !string {
	return os.read_file('${@VMODROOT}/testdata/m13_dynamic/${name}.toml')!
}

fn flows_in(text string) !Flows {
	return flows(flowsheet.load_text(text, makers: reactors.makers())!)
}

fn test_what_sets_each_flow() {
	f := flows_in(flows_file('separator')!)!
	assert f.why == '' && f.unit == ''
	assert f.flows.map(it.stream) == ['feed', 'gas', 'oil']
	assert f.flows.map(it.setter) == ['feed', 'valve', 'valve']
	assert f.flows.map(it.key) == ['feed.feed.flow', 'unit.gas_valve.opening', 'unit.oil_valve.opening']
	assert f.flows.map(it.from) == ['feed', 'drum', 'drum'] && f.flows.map(it.is_feed) == [
		true,
		false,
		false,
	]
	assert f.flows.map(it.into) == ['drum', '', '']
	assert f.flows.map(it.along) == [['feed'], ['gas', 'fuel'], ['oil', 'product']]
	assert f.flows.map(it.gives) == [[]string{}, ['vapour_flow', 'pressure'], ['liquid_flow']]
	// A vessel with one outlet names its flow for it.
	r := flows_in(flows_file('reactor')!)!
	assert r.flows.map(it.gives) == [[]string{}, ['outlet_flow']], r.flows.str()
	// A path goes no further than where it divides.
	split := flows_in(flows_file('separator')!.replace('[controller.pressure]', '[unit.share]\ntype = "splitter"\nin = "fuel"\nout = ["one", "two"]\nfractions = [0.5, 0.5]\n\n[controller.pressure]'))!
	assert split.flows.map(it.along) == [['feed'], ['gas', 'fuel'], ['oil', 'product']]
	assert split.flows[1].into == '' && split.why == '', split.why
}

// Each way it can fall short is said of its own path, the others as they were.
fn test_a_flow_nothing_sets() {
	text := flows_file('separator')!.all_before('[controller.pressure]')
	bare := text.replace('opening = 0.4\n', '')
	f := flows_in(bare)!
	assert f.why == '' && f.flows.map(it.setter) == ['feed', '', 'valve']
	assert f.flows[1].why.contains('nothing sets the flow of gas'), f.flows[1].why
	assert f.flows[1].key == '' && f.flows[0].why == '' && f.flows[2].why == ''
	given := flows_in(bare.replace('level = 0.5\n', 'level = 0.5\nvapour_flow = "5 mol/s"\n'))!
	assert given.flows[1].setter == 'given' && given.flows[1].key == 'unit.drum.vapour_flow'
	held := flows_in(bare.replace('level = 0.5\n', 'level = 0.5\npressure = "held"\n'))!
	assert held.flows[1].setter == 'pressure' && held.flows[1].key == '' && held.why == ''
	both := flows_in(text.replace('level = 0.5\n', 'level = 0.5\nvapour_flow = "5 mol/s"\n'))!
	assert both.flows[1].setter == '' && both.flows[1].why != ''
	liquid := flows_in(text.replace('level = 0.5\n', 'level = 0.5\nliquid_flow = "5 mol/s"\n').replace('opening = 0.5\n', ''))!
	assert liquid.flows[2].setter == 'given' && liquid.flows[2].key == 'unit.drum.liquid_flow'
}

// A flowsheet where nothing holds anything has no flows to set, and one with a fault of
// another kind says it once each flow is set, naming the unit where it's one's.
fn test_a_flowsheet_no_run_could_take() {
	none_ := flows_in(flows_file('separator')!.all_before('[controller.pressure]').replace('volume = "0.5 m3"\nlevel = 0.5\n', '').replace('opening = 0.4\n', '').replace('opening = 0.5\n', ''))!
	assert none_.flows.len == 0 && none_.why.starts_with('nothing here holds anything')
	// A column's trays hold minutes of liquid, so it's never taken as settled.
	mut l := flowsheet.load_text(flows_file('separator')!, makers: reactors.makers())!
	mut types := l.types.clone()
	types[1] = 'column'
	l = flowsheet.Loaded{
		...l
		types: types
	}
	trays := flows(l)
	assert trays.unit == 'gas_valve' && trays.why.contains("a column's trays"), trays.why
	assert trays.flows.all(it.why == '' && it.setter != '')
}

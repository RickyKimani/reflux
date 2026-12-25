// Loaded.inputs (M10b step 4): every number the file's feeds and units read,
// as input gives each, the feeds' first then the units', each in its
// maker's order; what a study or Loaded.with may vary, and nothing else.
import flowsheet
import os

fn test_inputs_are_every_number_the_makers_read() {
	l := flowsheet.load(os.join_path(@VMODROOT, 'testdata', 'flowsheets', 'reference.toml'))!
	got := l.inputs()
	assert got.map(it.key) == ['feed.feed.mole_fractions.methane', 'feed.feed.mole_fractions.ethane',
		'feed.feed.mole_fractions.propane', 'feed.feed.mole_fractions.n-butane',
		'feed.feed.mole_fractions.n-pentane', 'feed.feed.flow', 'feed.feed.T', 'feed.feed.P',
		'unit.cooler.outlet_T', 'unit.drum.duty', 'unit.split.fractions[0]', 'unit.split.fractions[1]',
		'unit.pump.outlet_P', 'unit.pump.efficiency', 'unit.valve.outlet_P', 'unit.second.duty']
	for i in got {
		again := l.input(i.key)!
		assert again.value == i.value && again.text == i.text && again.line == i.line
	}
	assert got[8].value == 230.0 && got[8].text == '230 K' && got[7].value == 30e5
	// A unit with no numbers, the mixer, has none; and a value set is the one
	// listed.
	changed := l.with([l.input('unit.cooler.outlet_T')!], [225.0])!
	assert changed.inputs()[8].value == 225.0 && changed.inputs().len == got.len
}

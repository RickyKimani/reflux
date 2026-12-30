module main

// The command line (D11, exit criterion 8): `reflux solve` writes its reports
// and exits 0, a failure exits 1 with its report, and a wrong command exits 2.
// tools/check.vsh runs the built program on the reference flowsheet too.
import cmdline
import envelope
import flowsheet
import json2
import math
import os

const reference = os.join_path(@VMODROOT, 'testdata', 'flowsheets', 'reference.toml')
const scratch_dir = os.join_path(os.temp_dir(), 'reflux_main_test_${os.getpid()}')

fn testsuite_end() {
	os.rmdir_all(scratch_dir) or {}
}

fn scratch(name string) string {
	os.mkdir_all(scratch_dir) or { panic(err) }
	return os.join_path(scratch_dir, name)
}

// quiet runs a command, and returns its exit status and what it printed.
fn quiet(args []string) (int, string, string) {
	mut c := Console{}
	code := run(args, mut c)
	return code, c.out.str(), c.err.str()
}

fn decode(path string) !flowsheet.Report {
	return json2.decode[flowsheet.Report](os.read_file(path)!)!
}

fn test_solve_prints_the_table_and_writes_its_reports() {
	json_path, csv_path := scratch('results.json'), scratch('streams.csv')
	code, out, err := quiet(['solve', reference, '--json', json_path, '--csv=${csv_path}'])
	assert code == 0 && err == '', err
	r := decode(json_path)!
	assert r.status == 'solved' && r.file == reference && r.streams.len == 11
	assert out == r.table() + '\n'
	assert os.read_file(csv_path)! == r.csv()
}

// A flowsheet with a reactor (M9, format 2): `reflux solve` reads its
// reactions and its PFR, and the report gives the PFR's profile, from the
// feed's state to the product's. The product, hydrogen-rich at 1000 K, is
// vapour (M3's D6, as amended in M9 step 9).
fn test_solve_a_reactor() {
	file := os.join_path(@VMODROOT, 'testdata', 'flowsheets', 'reformer.toml')
	json_path := scratch('reformer.json')
	code, _, err := quiet(['solve', file, '--json', json_path])
	assert code == 0 && err == '', err
	r := decode(json_path)!
	assert r.format == flowsheet.report_format && r.units.len == 1 && r.units[0].kind == 'pfr'
	profile := r.units[0].profile or { panic('no profile') }
	product := r.streams.filter(it.name == 'product')[0]
	assert profile[0].volume == 0 && profile.last().volume == 1 && profile.last().length == 1
	assert profile.last().p == product.p && profile.last().molar_flows == product.molar_flows
	assert product.vapour_fraction == 1 && product.phases[0].phase == 'vapour'
}

// A spec (M8 step 4, format 3): `reflux solve` meets it, prints its value
// and writes it in the report; one out of reach exits 1, at its line.
fn test_solve_meets_a_spec() {
	spec := '
[spec.vapour]
vary = "unit.cooler.outlet_T"
between = ["200 K", "260 K"]
until = "gas.F = 60 mol/s"
'
	file := scratch('spec.toml')
	os.write_file(file, os.read_file(reference)!.replace('format = 1', 'format = 3') + spec)!
	json_path := scratch('spec.json')
	code, out, err := quiet(['solve', file, '--json', json_path, '--trace'])
	assert code == 0 && err == '', err
	assert out.contains('  Spec vapour: unit.cooler.outlet_T = 219.76 K, where gas.F = 60 mol/s, to '), out
	// The spec and the recycle's tear in one block, a column each, as it
	// happens (M14 step 5).
	assert out.contains('The loop of mixer, cooler, drum, split, pump, torn at recycle, with the specs vapour:
    pass     recycle      vapour
'), out
	r := decode(json_path)!
	assert r.specs.len == 1 && r.specs[0].vary == 'unit.cooler.outlet_T' && r.specs[0].unit == 'K'
	os.write_file(file, os.read_file(reference)!.replace('format = 1', 'format = 3') +
		spec.replace('60 mol/s', '200 mol/s'))!
	code2, _, err2 := quiet(['solve', file])
	assert code2 == 1
	assert err2.contains('spec.toml:64: spec.vapour: its target is out of reach'), err2
}

// A study (M8 step 6): `reflux study` prints its points and why an output
// has no value, writes its JSON and CSV, and exits 0 though an output had
// none; a wrong study name or option exits 2, and a file with none 1.
fn test_study_prints_its_points_and_writes_its_reports() {
	file := os.join_path(@VMODROOT, 'testdata', 'flowsheets', 'methanol_study.toml')
	json_path, csv_path := scratch('study.json'), scratch('study.csv')
	code, out, err := quiet(['study', file, '--json', json_path, '--csv', csv_path])
	assert code == 0 && err == '', err
	assert out.contains('study temperature: 4 points, 0 solved, 4 with an output that has no value, 0 failed; in chunks of 8, 3 from a neighbour and 1 cold.'), out
	assert out.contains('methanol_conversion, at every point: it divides by syngas.n[CH4O], which is zero here'), out
	j := os.read_file(json_path)!
	assert j.contains('"format": 2') && j.contains('"value": null')
	assert os.read_file(csv_path)!.split_into_lines().len == 5
	named, _, _ := quiet(['study', file, 'temperature'])
	assert named == 0
	two, said, _ := quiet(['study', file, '--workers', '2'])
	assert two == 0 && said.contains(', on 2 workers.'), said
	for args, want in {
		'temprature':     'has no study temprature (did you mean temperature?)'
		'--trace':        "--trace is solve's"
		'a b':            'one study at a time'
		'--workerz 2':    'no option --workerz'
		'--workers 0':    '--workers needs a whole number from 1 to 1024, not "0"'
		'--workers=two':  'not "two"'
		'--workers=':     'not ""'
		'--workers 1025': 'not "1025"'
		'--workers 2x':   'not "2x"'
	} {
		mut full := ['study', file]
		full << args.split(' ')
		wrong, _, why := quiet(full)
		assert wrong == 2 && why.contains(want), '${args}: ${why}'
	}
	none_, _, why := quiet(['study', reference])
	assert none_ == 1 && why.contains('has no studies'), why
}

// An optimisation (M8 step 10): `reflux optimize` prints the optimum, its
// active bound and constraint and its iterations, writes its JSON and CSV,
// and exits 0; one with no feasible point exits 1, still writing its
// report; a wrong name or a second one exits 2, and a file with none 1.
fn test_optimize_prints_the_optimum_and_writes_its_reports() {
	file := os.join_path(@VMODROOT, 'testdata', 'flowsheets', 'series.toml')
	json_path, csv_path := scratch('optimum.json'), scratch('iterations.csv')
	code, out, err := quiet(['optimize', file, 'best', '--json', json_path, '--csv', csv_path,
		'--workers', '2'])
	assert code == 0 && err == '', err
	assert out.contains('optimisation best: an optimum in '), out
	assert out.contains('maximize product.n[isopentane] = 0.54141 mol/s'), out
	assert out.contains('feed.f.T [K]   380.00  420.00  400.00   420.00  upper'), out
	assert out.contains('product.n[neopentane] <= 0.2 mol/s  0.20000  0.20000     yes'), out
	assert out.contains(', on 2 workers.'), out
	j := json2.decode[json2.Any](os.read_file(json_path)!)!.as_map()
	assert j['format']!.int() == 1 && j['status']!.str() == 'optimal' && j['goal']!.str() == 'maximize'
	iterations := j['iterations']!.as_array().len
	lines := os.read_file(csv_path)!.split_into_lines()
	assert lines.len == iterations + 1
	assert lines[0] == 'iteration,unit.tube.volume [m^3],feed.f.T [K],maximize [mol/s],violation,stationarity,step'
	none_json := scratch('none.json')
	no, _, said := quiet(['optimize', file, 'impossible', '--json', none_json])
	assert no == 1 && said == '', said
	failed := json2.decode[json2.Any](os.read_file(none_json)!)!.as_map()
	assert failed['status']!.str() == 'failed' && failed['reason']!.str().contains('no feasible point')
	for args, want in {
		'':         'has optimisations best, impossible: name one'
		'bset':     'has no optimisation bset (did you mean best?)'
		'best two': 'one optimisation at a time'
		'--trace':  "--trace is solve's"
	} {
		mut full := ['optimize', file]
		if args != '' {
			full << args.split(' ')
		}
		wrong, _, why := quiet(full)
		assert wrong == 2 && why.contains(want), '${args}: ${why}'
	}
	none_, _, why := quiet(['optimize', reference])
	assert none_ == 1 && why.contains('has no optimisations: add a [optimize.NAME]'), why
}

// A reconciliation (M13 step 10): `reflux reconcile` prints what the tests say, each
// reading and each input, writes its JSON and CSV, and exits 0 whether or not the
// readings agree; one with no answer exits 1, still writing its report; a wrong name or a
// second one exits 2, and a file with none 1.
fn test_reconcile_prints_the_readings_and_writes_its_reports() {
	file := os.join_path(@VMODROOT, 'testdata', 'm13_reconcile', 'bypass.toml')
	json_path, csv_path := scratch('reconciled.json'), scratch('readings.csv')
	code, out, err := quiet(['reconcile', file, 'wrong', '--json', json_path, '--csv', csv_path])
	assert code == 0 && err == '', err
	assert out.contains('reconciliation wrong, in 4 iterations and 5 solves.'), out
	assert out.contains('f3.F disagrees most: 6.8 standard errors, where 2.6 is the most chance explains.'), out
	assert out.contains('The sum of squares is 48.572: chance alone keeps it under 9.4877, 95 times in 100.'), out
	assert out.contains(' suspect'), out
	j := json2.decode[json2.Any](os.read_file(json_path)!)!.as_map()
	assert j['format']!.int() == 1 && j['status']!.str() == 'disagree' && j['reconcile']!.str() == 'wrong'
	assert j['readings']!.as_array().map(it.as_map()['suspect']!.bool()) == [false, false, true,
		false, false, false]
	lines := os.read_file(csv_path)!.split_into_lines()
	assert lines.len == 7 && lines[3].starts_with('f3.F,mol/s,true,43.8495,0.5,'), '${lines}'
	assert lines[0] == 'reading,unit,used,read,error,reconciled,its standard error,check,standard errors off,suspect'
	left, said_left, _ := quiet(['reconcile', file, 'left_out'])
	assert left == 0 && said_left.contains('The readings agree with the flowsheet and with each other.')
	assert said_left.contains(' -6.8  left out'), said_left
	held, said_held, _ := quiet(['reconcile', file, 'at_a_limit'])
	assert held == 0 && said_held.contains('at its most: the readings would take it further'), said_held
	// What nothing checks says so, and its change is 0, not the solve's rounding.
	exact, said_exact, _ := quiet(['reconcile', file, 'just_enough', '--json', json_path])
	assert exact == 0 && said_exact.contains('so nothing checks them.'), said_exact
	assert said_exact.contains('99.694       0                —  nothing else checks this reading'), said_exact
	unchecked := os.read_file(json_path)!
	assert unchecked.contains('"status": "unchecked"') && unchecked.contains('"limit": null'), unchecked
	none_json := scratch('no_say.json')
	no, told, said := quiet(['reconcile', file, 'no_say', '--json', none_json])
	assert no == 1 && said == '', said
	assert told.contains('no answer, after 5 solves: no reading in use depends on unit.exchanger.outlet_T'), told
	failed := json2.decode[json2.Any](os.read_file(none_json)!)!.as_map()
	assert failed['status']!.str() == 'failed' && failed['reason']!.str().contains('no reading in use')
	assert failed['readings']!.as_array().len == 3 && failed['inputs']!.as_array().len == 3
	for args, want in {
		'':            'has reconciliations all, wrong, left_out,'
		'wrng':        'has no reconciliation wrng (did you mean wrong?)'
		'all wrong':   'one reconciliation at a time'
		'--workers 2': "--workers is study's and optimize's"
	} {
		mut full := ['reconcile', file]
		if args != '' {
			full << args.split(' ')
		}
		wrong, _, why := quiet(full)
		assert wrong == 2 && why.contains(want), '${args}: ${why}'
	}
	none_, _, why := quiet(['reconcile', reference])
	assert none_ == 1 && why.contains('has no reconciliations: add a [reconcile.NAME]'), why
	broken, broken_json := scratch('broken.toml'), scratch('broken.json')
	os.write_file(broken, os.read_file(file)!.replace('of = "f1.F"', 'of = "f9.F"'))!
	bad, _, where := quiet(['reconcile', broken, 'all', '--json', broken_json])
	assert bad == 1 && where.contains('reconcile.all.readings[0].of: column 1: '), where
	assert os.read_file(broken_json)!.contains('"status": "failed"')
}

// A run through time (M13 step 15): `reflux dynamic` prints a row for each time, writes
// its JSON and CSV, and exits 0 at its end; one that stops on the way or can't start exits
// 1, still writing its report; a wrong name or a second one exits 2, and a file with
// none 1.
fn test_dynamic_prints_the_run_and_writes_its_reports() {
	text := os.read_file(os.join_path(@VMODROOT, 'testdata', 'm13_dynamic', 'separator.toml'))!
	file := scratch('separator.toml')
	os.write_file(file, text.replace('lasts = "30 min"', 'lasts = "8 min"'))!
	json_path, csv_path := scratch('run.json'), scratch('run.csv')
	code, out, err := quiet(['dynamic', file, 'step', '--json', json_path, '--csv', csv_path])
	assert code == 1 && err.contains('dynamic.step.changes[1].at'), err
	assert out == ''
	os.write_file(file, text.replace('lasts = "30 min"', 'lasts = "8 min"').replace('at = "15 min"',
		'at = "6 min"'))!
	ran, told, said := quiet(['dynamic', file, 'step', '--json', json_path, '--csv', csv_path])
	assert ran == 0 && said == '', said
	assert told.starts_with('${file}, run step: 480.00 s from the steady answer, in '), told
	assert told.contains('drum.P [bar]') && told.contains(' of its material and ')
	j := json2.decode[json2.Any](os.read_file(json_path)!)!.as_map()
	assert j['format']!.int() == 1 && j['status']!.str() == 'finished' && j['dynamic']!.str() == 'step'
	// The step at five minutes is there twice, as it was and as it became; the one at six
	// is a rise, and there once.
	assert j['times']!.as_array().map(it.f64() / 60.0) == [0.0, 1, 2, 3, 4, 5, 5, 6, 7, 8]
	lines := os.read_file(csv_path)!.split_into_lines()
	assert lines.len == 11 && lines[0].starts_with('time [s],gas [mol/s],split,drum.T [K],drum.P [Pa],')
	for args, want in {
		'':            'has runs quiet, step: name one'
		'stp':         'has no run stp (did you mean step?)'
		'quiet step':  'one run at a time'
		'--workers 2': "--workers is study's and optimize's"
	} {
		mut full := ['dynamic', file]
		if args != '' {
			full << args.split(' ')
		}
		wrong, _, why := quiet(full)
		assert wrong == 2 && why.contains(want), '${args}: ${why}'
	}
	none_, _, why := quiet(['dynamic', reference])
	assert none_ == 1 && why.contains('has no runs: add a [dynamic.NAME]'), why

	// One vessel, whose liquid can't leave: it fills, and the run stops there.
	bare := text.all_before('[controller.pressure]').replace('opening = 0.5', 'opening = 0\nKv = "1 m3/h"') +
		'[dynamic.fills]\nlasts = "2 h"\nevery = "10 min"\n'
	os.write_file(file, bare)!
	stopped, had, _ := quiet(['dynamic', file, 'fills', '--json', json_path])
	assert stopped == 1 && had.contains("It couldn't go on after "), had
	assert os.read_file(json_path)!.contains('"status": "stopped"')
	// And one with a unit that a run can't take never starts.
	os.write_file(file, bare.replace('volume = "0.5 m3"\nlevel = 0.5\n', ''))!
	never, no_answer, _ := quiet(['dynamic', file, 'fills', '--json', json_path])
	assert never == 1 && no_answer.contains('no answer: '), no_answer
	assert os.read_file(json_path)!.contains('"status": "failed"')
}

// A fit (M8 steps 11 and 12): `reflux fit` prints each parameter in the
// file's unit with its interval and the fitted constants, writes its JSON
// and CSV, and exits 0; a fit that fails exits 1, still writing its report;
// a wrong name or --workers exits 2, and a file with no fits 1.
fn test_fit_prints_the_constants_and_writes_its_reports() {
	file := os.join_path(@VMODROOT, 'testdata', 'm8_fit', 'ethylene.toml')
	json_path, csv_path := scratch('fit.json'), scratch('residuals.csv')
	code, out, err := quiet(['fit', file, '--json', json_path, '--csv', csv_path])
	assert code == 0 && err == '', err
	assert out.contains('fit rates: 7 parameters to 80 measurements in ethylene.csv'), out
	assert out.contains('k1.Ea      56374       2838.8          50716 to 62031            J/mol'), out
	assert out.contains('K_E.A      4.7050e-05  1.8222e-05      1.0735e-05 to 8.3366e-05  bar^-1'), out
	assert out.contains('{ A = "45480.71'), out
	j := json2.decode[json2.Any](os.read_file(json_path)!)!.as_map()
	assert j['status']!.str() == 'fitted' && j['kind']!.str() == 'rates'
	assert os.read_file(csv_path)!.split_into_lines().len == 81
	vle, said, _ := quiet(['fit', os.join_path(@VMODROOT, 'testdata', 'm8_fit', 'ethane_propane.toml')])
	assert vle == 0 && said.contains('kij[ethane, propane] = 0.0115408'), said
	// A fit whose data aren't there fails, and says why.
	broken := scratch('broken.toml')
	os.write_file(broken, os.read_file(file)!.replace('data = "ethylene.csv"', 'data = "none.csv"'))!
	failed_json := scratch('failed.json')
	no, told, _ := quiet(['fit', broken, '--json', failed_json])
	assert no == 1 && told.contains('no fit: ') && told.contains("can't be read"), told
	assert os.read_file(failed_json)!.contains('"status": "failed"')
	for args, want in {
		'rats':        'has no fit rats (did you mean rates?)'
		'--workers 2': "--workers is study's and optimize's"
		'rates other': 'one fit at a time'
	} {
		mut full := ['fit', file]
		full << args.split(' ')
		wrong, _, why := quiet(full)
		assert wrong == 2 && why.contains(want), '${args}: ${why}'
	}
	none_, _, why := quiet(['fit', os.join_path(@VMODROOT, 'testdata', 'flowsheets', 'series.toml')])
	assert none_ == 1 && why.contains('has no fits: add a [fit.NAME]'), why
}

// The workers by default are the processors (M8's D8).
fn test_the_processors() {
	n := workers(cmdline.Invocation{}) or { panic('refused') }
	assert n >= 1
	$if windows {
		assert n == os.getenv('NUMBER_OF_PROCESSORS').int()
	}
	one := workers(cmdline.Invocation{
		values: {
			'workers': ['1']
		}
	}) or { panic('refused') }
	assert one == 1
}

// --trace prints each pass as it's made (M14's D14), so before the table:
// the report's trace, line for line.
fn test_trace_prints_every_pass_as_it_happens() {
	code, out, _ := quiet(['solve', reference, '--trace'])
	assert code == 0
	lines := out.all_after('The loop of mixer, cooler, drum, split, pump, torn at recycle:\n').split_into_lines()
	assert lines[0].trim_space().starts_with('pass')
	assert lines[1..5].map(it.trim_space().all_before(' ')) == ['1', '2', '3', '4']
	assert out.index('torn at recycle:\n') or { -1 } < out.index('Unit  ') or { -1 }
	json_path := scratch('traced.json')
	quiet(['solve', reference, '--json', json_path])
	r := decode(json_path)!
	assert out.starts_with(r.trace())
}

fn test_a_file_that_does_not_load_exits_1_with_its_report() {
	// Its line on stderr, as a compiler gives one, its JSON written, and the CSV
	// of an earlier run gone.
	bad := scratch('typo.toml')
	os.write_file(bad, os.read_file(reference)!.replace('type = "heater"', 'type = "heatr"'))!
	json_path, csv_path := scratch('failed.json'), scratch('stale.csv')
	os.write_file(csv_path, 'from an earlier run')!
	code, out, err := quiet(['solve', bad, '--json', json_path, '--csv', csv_path])
	assert code == 1 && out == ''
	assert err == 'reflux: ${bad}:26: unit.cooler.type: no unit type heatr (did you mean heater?)\n'
	assert !os.exists(csv_path)
	r := decode(json_path)!
	e := r.error or { panic('no error') }
	assert r.status == 'failed' && r.file == bad && e.line == 26 && e.key == 'unit.cooler.type'

	missing := scratch('missing.toml')
	code2, _, err2 := quiet(['solve', missing])
	assert code2 == 1
	assert err2.starts_with("reflux: ${missing}: it can't be read: "), err2
}

fn test_a_python_unit_is_refused_saying_why() {
	// Its class is Python's, which only the package registers (M10b's D8).
	path := scratch('python.toml')
	os.write_file(path, os.read_file(reference)!.replace('format = 1', 'format = 7').replace('type = "heater"\nin = "mixed"\nout = "cold"\noutlet_T = "230 K"',
		'type = "python"\nclass = "Cooler"\nin = "mixed"\nout = "cold"\nparameters = { T = "230 K" }'))!
	for command in ['solve', 'study', 'optimize'] {
		code, out, err := quiet([command, path])
		assert code == 1 && out == '', command
		assert err == "reflux: ${path}:26: unit.cooler.type: a python unit's class is Python's: reflux's Python package loads such a file, with the class registered, and the command line can't\n", err
	}
}

fn test_a_flowsheet_that_does_not_solve_exits_1_with_its_passes() {
	slow := scratch('slow.toml')
	os.write_file(slow, os.read_file(reference)!.replace('method = "wegstein"', 'method = "direct"\nmax_iterations = 3'))!
	json_path := scratch('slow.json')
	code, out, err := quiet(['solve', slow, '--json', json_path])
	assert code == 1 && out == ''
	assert err.starts_with('reflux: ${slow}: tears recycle: the tears are still moving after 3 passes'), err
	assert err.ends_with('\n(--trace shows every pass)\n'), err
	r := decode(json_path)!
	assert r.status == 'failed' && r.blocks[0].residuals.len == 3
	// With --trace, the passes are on stdout and there's no hint.
	code2, out2, err2 := quiet(['solve', slow, '--trace'])
	assert code2 == 1 && !err2.contains('--trace')
	assert out2 == r.trace()
}

fn test_a_failing_unit_is_named() {
	// A valve can't raise P.
	path := scratch('valve.toml')
	os.write_file(path, os.read_file(reference)!.replace('outlet_P = "5 bar"', 'outlet_P = "40 bar"'))!
	code, _, err := quiet(['solve', path])
	assert code == 1 && err.starts_with('reflux: ${path}: valve: '), err
}

fn test_a_report_that_cannot_be_written_exits_1() {
	// A directory where the file should go: the table is printed first.
	dir := scratch('a directory')
	os.mkdir_all(dir)!
	for flag in ['--json', '--csv'] {
		code, out, err := quiet(['solve', reference, flag, dir])
		assert code == 1 && out.contains('Stream  '), flag
		assert err.starts_with('reflux: ${dir}: '), err
	}
}

fn test_a_demo_that_fails_exits_1() {
	// No component data where it's looked for.
	old := os.getenv('REFLUX_DATA')
	os.setenv('REFLUX_DATA', scratch('no data'), true)
	code, _, err := quiet(['demo'])
	if old == '' {
		os.unsetenv('REFLUX_DATA')
	} else {
		os.setenv('REFLUX_DATA', old, true)
	}
	assert code == 1 && err.starts_with('reflux demo: '), err
}

fn test_a_wrong_command_exits_2() {
	for args, want in {
		'solv':                           'reflux: no command solv (did you mean solve?)'
		'solve':                          'reflux solve: it needs a flowsheet file'
		'solve a.toml b.toml':            'reflux solve: one flowsheet at a time, not a.toml and b.toml'
		'solve a.toml --json':            'reflux solve: --json needs a file name'
		'solve a.toml --csv --trace':     'reflux solve: --csv needs a file name'
		'solve a.toml --json=':           'reflux solve: --json needs a file name'
		'solve a.toml --jsn x':           'reflux solve: no option --jsn (did you mean --json, --csv?)'
		'solve a.toml --trace=yes':       'reflux solve: --trace does not take a value'
		'solve a.toml --json x --json y': 'reflux solve: --json is given twice'
		'solve a.toml --csv x --csv=y':   'reflux solve: --csv is given twice'
		'solve a.toml --json x --csv x':  'reflux solve: --json and --csv name the same file, x'
		'solve a.toml --json -':          'reflux solve: --json needs a file name, not -'
		'solve a.toml --workers 2':       "reflux solve: --workers is study's and optimize's"
		'serve --lps':                    'reflux serve: no option --lps (did you mean --lsp?)'
		'version x':                      'reflux version: it takes no arguments, not x'
		'demo abc':                       'reflux demo: argument 1 (abc): '
		'demo 300 -1':                    'reflux demo: argument 2 (-1): T and P must be above zero'
		'demo 300 nan':                   'reflux demo: argument 2 (nan): T and P must be above zero'
		'demo inf':                       'reflux demo: argument 1 (inf): T and P must be above zero'
		'demo 300 2 1':                   'reflux demo: it takes T and P, not 300 2 1'
	} {
		code, out, err := quiet(args.split(' '))
		assert code == 2 && out == '', args
		assert err.starts_with(want), '${args}: ${err}'
		// Then where the command's help is, and its own usage, not reflux's.
		name := if args == 'solv' { 'reflux' } else { 'reflux ${args.all_before(' ')}' }
		assert err.contains('\nHint: ${name} --help says more\nUsage: ${name} ')
			|| err.ends_with('\nUsage: ${name}\n'), err
	}
	// A variable that wasn't set is a file left out, not a file called ''.
	empty, _, said := quiet(['solve', ''])
	assert empty == 2 && said.starts_with('reflux solve: it needs a flowsheet file'), said
	// reflux alone is a wrong command too, whose help says what there is.
	alone, out, help := quiet([])
	assert alone == 2 && out == '' && help == '${plain_help([]string{})}\n'
	// Two names for one file that doesn't exist yet: on Windows its case is
	// the user's, and os.real_path doesn't change it.
	$if windows {
		_, _, same := quiet(['solve', 'a.toml', '--json', 'out.json', '--csv', 'OUT.json'])
		assert same.starts_with('reflux solve: --json and --csv name the same file, out.json'), same
	}
	// Nothing near enough to suggest.
	_, _, err := quiet(['solve', 'a.toml', '-q'])
	assert err == 'reflux solve: no option -q\nHint: reflux solve --help says more\nUsage: reflux solve FILE [--json OUT] [--csv OUT] [--trace]\n'
	_, _, err2 := quiet(['zzz'])
	assert err2 == 'reflux: no command zzz\nHint: reflux --help says more\nUsage: reflux <command> [arguments] [options]\n'
}

// plain_help is a command's help as a test's console shows it.
fn plain_help(path []string) string {
	return help_text(path, cmdline.Style{})
}

// A terminal's errors have their label and colours, on stderr's own say, and
// what a report or a pipe gets has none.
fn test_errors_are_coloured_on_a_terminal_alone() {
	shows := cmdline.Style{
		terminal: cmdline.Terminal{
			color: true
		}
	}
	for args in [['solve'], ['solve', scratch('none.toml')], ['water', 'T=240K', 'P=1bar']] {
		mut c := Console{
			err_style: shows
		}
		code := run(args, mut c)
		_, _, plain := quiet(args)
		err := c.err.str()
		assert code > 0 && err.starts_with('\x1b[') && err.contains(' ERROR \x1b[0m reflux'), err
		assert err.contains(plain.all_before('\n')), err
		assert c.out.str() == '' && !plain.contains('\x1b')
	}
	mut c := Console{
		style: shows
	}
	assert run(['help', 'solve'], mut c) == 0
	assert c.out.str().contains('\x1b[') && c.err.str() == ''
}

fn test_a_report_never_overwrites_the_flowsheet() {
	path := scratch('plant.toml')
	text := os.read_file(reference)!
	os.write_file(path, text)!
	mut same := [path, os.join_path(scratch_dir, '.', 'plant.toml')]
	$if windows {
		same << path.to_upper()
	}
	for flag in ['--json', '--csv'] {
		for other in same {
			code, _, err := quiet(['solve', path, flag, other])
			assert code == 2 && err.contains('would overwrite the flowsheet'), '${flag} ${other}: ${err}'
		}
	}
	assert os.read_file(path)! == text
}

// Every command that reads a file and writes a report refuses to write it
// over the file: kinetics and envelope did, until they took solve's options.
fn test_no_command_overwrites_its_file() {
	path := scratch('mine.toml')
	os.write_file(path, 'mine')!
	for command in ['study', 'optimize', 'reconcile', 'dynamic', 'fit', 'kinetics check',
		'kinetics explain', 'envelope'] {
		mut args := command.split(' ')
		args << [path, '--json', path]
		code, _, err := quiet(args)
		assert code == 2 && err.starts_with('reflux ${command}: --json ${path} would overwrite the flowsheet'), err
		assert os.read_file(path)! == 'mine', command
	}
}

fn test_the_demo_runs() {
	code, out, err := quiet(['demo', '300', '2.5'])
	assert code == 0 && err == ''
	assert out.starts_with('N-butane (106-97-8) at T = 300.0 K, P = 2.5 bar'), out
	assert out.contains("PH from the split's H")
}

fn test_help_and_version() {
	for h in ['help', '--help', '-h'] {
		code, out, err := quiet([h])
		assert code == 0 && out == '${plain_help([]string{})}\n' && err == ''
	}
	code, out, _ := quiet(['version'])
	assert code == 0 && out == 'reflux ${flowsheet.version()}\n'
	code2, out2, _ := quiet(['--version'])
	assert code2 == 0 && out2 == out
}

// leaves is every command that runs, by its path in the tree.
fn leaves(command cmdline.Command, path []string) [][]string {
	if command.commands.len == 0 {
		return [path]
	}
	mut found := [][]string{}
	for child in command.commands {
		mut below := path.clone()
		below << child.name
		found << leaves(child, below)
	}
	return found
}

// Every command has its help, from `help` or from --help or -h after it, and
// a command's help doesn't mind its arguments. A test's console is plain, so
// none of it is coloured.
fn test_help_for_every_command() {
	mut paths := leaves(reflux_commands(), []string{})
	assert paths.len == 14, paths.str()
	paths << ['kinetics']
	for path in paths {
		mut asked := ['help']
		asked << path
		code, out, err := quiet(asked)
		assert code == 0 && err == '', asked.str()
		// `reflux help help` is help's own; help alone is reflux's.
		own := plain_help(if path == ['help'] { ['help', 'help'] } else { path })
		assert out == '${own}\n' && out.contains('USAGE\n\n  reflux ${path.join(' ')}'), out
		assert !out.contains('\x1b'), asked.str()
		if path == ['help'] {
			continue // `reflux help --help` is reflux's own
		}
		for flag in ['--help', '-h'] {
			mut flagged := path.clone()
			flagged << flag
			c, o, _ := quiet(flagged)
			assert c == 0 && o == out, flagged.str()
		}
	}
	code, out, _ := quiet(['solve', 'plant.toml', '--json', 'out.json', '--help'])
	assert code == 0 && out.starts_with('Solve a flowsheet file'), out
	// After `--`, --help is an argument: a file, which isn't there.
	code2, _, err2 := quiet(['solve', '--', '--help'])
	assert code2 == 1 && err2.starts_with("reflux: --help: it can't be read"), err2
	code3, _, err3 := quiet(['help', 'solv'])
	assert code3 == 2 && err3.starts_with('reflux: no command solv (did you mean solve?)\n'), err3
	// `reflux water help` is its help too, where a SPEC would be; no file is
	// kept from being called help.
	for name in ['water', 'envelope'] {
		code4, out4, _ := quiet([name, 'help'])
		assert code4 == 0 && out4 == '${plain_help([name])}\n', out4
	}
	code5, _, err5 := quiet(['solve', 'help'])
	assert code5 == 1 && err5.starts_with("reflux: help: it can't be read"), err5
}

// Help fits an 80-column terminal as it's written, but for usage lines and
// examples, which are to copy.
fn test_help_fits_80_columns() {
	wide := cmdline.Style{
		terminal: cmdline.Terminal{
			width: 80
		}
	}
	mut paths := leaves(reflux_commands(), []string{})
	paths << [[]string{}, ['kinetics']]
	for path in paths {
		assert help_text(path, wide) == plain_help(path), path.str()
	}
}

// The tree and the handlers are one list: every command that runs has a
// function, but version and help, which cmdline answers, and no function is
// for a command the tree lacks. The options a command's usage shows are the
// ones it has.
fn test_every_command_in_the_tree_runs() ! {
	mut c := Console{}
	reflux_app(mut c).validate()!
	paths := leaves(reflux_commands(), []string{}).map(it.join(' '))
	assert paths.filter(it !in handlers) == ['version', 'help']
	assert handlers.keys().all(it in paths)
	mut commands := reflux_commands().commands.clone()
	for commands.len > 0 {
		command := commands.pop()
		commands << command.commands
		shown := command.usage.replace_each(['[', ' ', ']', ' ', '\n', ' ']).split(' ').filter(it.starts_with('--'))
		if command.commands.len == 0 {
			for flag in command.flags {
				assert '--${flag.name}' in shown, '${command.name}: ${flag.name}'
			}
			for flag in shown {
				assert command.flags.any('--${it.name}' == flag), '${command.name}: ${flag}'
			}
		}
	}
	_, _, err := quiet(['watr'])
	assert err.starts_with('reflux: no command watr (did you mean water?)'), err
}

const kinetics_dir = os.join_path(@VMODROOT, 'testdata', 'kinetics')

// `reflux kinetics check` prints a file's findings and exits 0; given a
// state, a fitted K is judged at its T, each typed constant says how far it
// moves the rates, and each reversible rate is held to the equilibrium the
// reactions reach from it.
fn test_kinetics_check() {
	file := os.join_path(kinetics_dir, 'xu_froment.toml')
	code, out, err := quiet(['kinetics', 'check', file])
	assert code == 0 && err == '', err
	lines := out.trim_space().split_into_lines()
	assert lines[0] == '${file}: 3 reactions, 3 rates, 2 findings'
	assert lines[1].starts_with('note: overall = reforming + shift')
	assert lines[2].starts_with('warning: K_H2O rises with T')
	state := ['900 K', '15 bar', 'CH4=0.2', 'H2O=0.45', 'H2=0.2', 'CO=0.1', 'CO2=0.05']
	mut with_state := ['kinetics', 'check', file]
	with_state << state
	code1, out1, _ := quiet(with_state)
	assert code1 == 0
	lines1 := out1.trim_space().split_into_lines()
	assert lines1[0] == '${file}: 3 reactions, 3 rates, 3 findings'
	assert lines1[3] == "note: reforming's, shift's and overall's rates are zero at the equilibrium this state reaches, over reforming and shift, and run towards it at the state"
	dwsim := os.join_path(kinetics_dir, 'dwsim_reforming.toml')
	mut dwsim_state := ['kinetics', 'check', dwsim]
	dwsim_state << state
	code2, out2, _ := quiet(dwsim_state)
	assert code2 == 0
	assert out2.contains("warning: k1 has 8.314 J/(mol*K), 5.564e-5 below R, the molar gas constant, N_A·k_B: write R unless the paper fitted with this number; at 900 K it moves reforming's rate by -0.17838% from what R gives")
	assert out2.contains("warning: overall's rate isn't zero at the equilibrium this state reaches: on its fitted K it stops where Q/K is 0.20173 (ΔG/RT -1.6008), so a reactor on it heads for a different equilibrium")
	// --json (M14 step 6, the service's twin): what it printed, as JSON.
	path := scratch('kinetics.json')
	for args in [with_state, dwsim_state] {
		mut j_args := args.clone()
		j_args << ['--json', path]
		os.rm(path) or {}
		c, printed, _ := quiet(j_args)
		assert c == 0
		j := json2.decode[json2.Any](os.read_file(path)!)!.as_map()
		head := printed.trim_space().split_into_lines()
		assert j['format']!.int() == 1 && j['file']!.str() == args[2]
		found := j['findings']!.as_array()
		assert head[0] == '${args[2]}: ${j['reactions']!.int()} reactions, ${j['rates']!.int()} rates, ${found.len} findings'
		for k, f in found {
			m := f.as_map()
			assert head[k + 1] == '${m['severity']!.str()}: ${m['message']!.str()}', head[k + 1]
		}
	}
	// The json file may be given as --json=FILE; without a file it's refused.
	os.rm(path) or {}
	c3, _, _ := quiet(['kinetics', 'check', file, '--json=${path}'])
	assert c3 == 0 && os.exists(path)
	c4, _, e4 := quiet(['kinetics', 'check', file, '--json'])
	assert c4 == 2 && e4.contains('--json needs a file')
}

// Both read what the application writes, the newest format, and a flowsheet's own
// reactions: until 0.14.0 any format past 3 was refused.
fn test_kinetics_of_a_flowsheet() {
	example := os.join_path(@VMODROOT, 'examples', 'hydrogen.toml')
	code, out, err := quiet(['kinetics', 'check', example])
	assert code == 0 && err == '', err
	assert out.starts_with('${example}: 1 reaction, 0 rates, 0 findings'), out
	old := os.join_path(kinetics_dir, 'xu_froment.toml')
	text := os.read_file(old)!
	assert text.contains('format = 2')
	newest := scratch('newest_kinetics.toml')
	os.write_file(newest, text.replace_once('format = 2', 'format = 11') + '\n[diagram]\ncells = 16\n')!
	for command in ['check', 'explain'] {
		mut said := []string{}
		for file in [old, newest] {
			c, o, e := quiet(['kinetics', command, file, '900 K', '15 bar', 'CH4=0.2', 'H2O=0.45',
				'H2=0.2', 'CO=0.1', 'CO2=0.05'])
			assert c == 0 && e == '', e
			said << o.replace(file, 'FILE')
		}
		assert said[0] == said[1], said[1]
	}
}

// `reflux kinetics explain` prints each rate and its factor table.
fn test_kinetics_explain() {
	file := os.join_path(kinetics_dir, 'vanden_bussche_froment.toml')
	code, out, err := quiet(['kinetics', 'explain', file, '513.15 K', '50 bar', 'CO2=0.08',
		'hydrogen=0.65', 'CH3OH=0.04', 'H2O=0.03', 'CO=0.08', '124-38-9=0'])
	assert code == 1, out
	assert err.contains('Carbon dioxide is given twice')
	code2, out2, err2 := quiet(['kinetics', 'explain', file, '513.15 K', '50 bar', 'CO2=0.2',
		'hydrogen=0.65', 'CH3OH=0.04', 'H2O=0.03', 'CO=0.08'])
	assert code2 == 0 && err2 == '', err2
	assert out2.starts_with("methanol: CO2 + 3 H2 = CH3OH + H2O\n  LHHW over site Cu's adsorption term cubed on partial pressures, per mass of catalyst, reversible, K fitted\n  r = k₁·p_CO₂·p_H₂·(1 − p_CH₃OH·p_H₂O/(p_CO₂·p_H₂³)/K₁)/θ_Cu³")
	assert out2.contains('\n\nRWGS: CO2 + H2 = CO + H2O\n')
	// With no state, each rate as read (M14 step 8), and --json the rates
	// report: the state null, each value null.
	json_path := scratch('rates.json')
	code3, out3, err3 := quiet(['kinetics', 'explain', file, '--json', json_path])
	assert code3 == 0 && err3 == '', err3
	assert out3.starts_with("methanol: CO2 + 3 H2 = CH3OH + H2O\n  LHHW over site Cu's adsorption term cubed")
	assert !out3.contains('nan') && out3.contains('\n  in mol/(kg·s)')
	report := json2.decode[json2.Any](os.read_file(json_path)!)!.as_map()
	assert (report['format'] or { panic('') }).int() == 1
	assert report['state'] or { panic('') } is json2.Null
	rates := (report['rates'] or { panic('') }).as_array()
	assert rates.len == 2
	first := rates[0].as_map()
	assert first['rate'] or { panic('') } is json2.Null
	assert (first['latex'] or { panic('') }).str().starts_with('\\frac{')
	// The rate's plain text is as typed, ASCII operators, not its Unicode.
	plain := (first['plain'] or { panic('') }).str()
	assert plain != '' && plain != (first['unicode'] or { panic('') }).str() && !plain.contains('·'), plain
	// Each part with its plain text (an expression as typed) and no value.
	for r in rates {
		for p in (r.as_map()['parts'] or { panic('') }).as_array().map(it.as_map()) {
			assert (p['plain'] or { panic('') }).str() != '', '${p}'
			assert p['value'] or { panic('') } is json2.Null
		}
	}
	// At a state, its values and the state, T and P in SI.
	code4, _, err4 := quiet(['kinetics', 'explain', file, '513.15 K', '50 bar', 'CO2=0.2',
		'hydrogen=0.65', 'CH3OH=0.04', 'H2O=0.03', 'CO=0.08', '--json', json_path])
	assert code4 == 0 && err4 == '', err4
	at := json2.decode[json2.Any](os.read_file(json_path)!)!.as_map()
	st := (at['state'] or { panic('') }).as_map()
	assert (st['T'] or { panic('') }).f64() == 513.15 && (st['P'] or { panic('') }).f64() == 50e5
	ys := (st['y'] or { panic('') }).as_array().map(it.as_map())
	// Each species' own y, as given (they sum to 1), by its compound's name.
	mut y_of := map[string]f64{}
	for y in ys {
		y_of[(y['species'] or { panic('') }).str()] = (y['y'] or { panic('') }).f64()
	}
	assert ys.len == 5 && y_of.len == 5, '${y_of}'
	for name, want in {
		'Carbon dioxide':  0.2
		'Hydrogen':        0.65
		'Methanol':        0.04
		'Water':           0.03
		'Carbon monoxide': 0.08
	} {
		assert math.abs((y_of[name] or { -1.0 }) - want) <= 1e-15, '${name}: ${y_of}'
	}
	assert (at['rates'] or { panic('') }).as_array().all(it.as_map()['rate'] or { panic('') } !is json2.Null)
}

// A file that doesn't read, or a state that's wrong, exits 1 with why; a
// wrong command exits 2.
fn test_kinetics_failures() {
	file := os.join_path(kinetics_dir, 'xu_froment.toml')
	missing := os.join_path(kinetics_dir, 'no such file.toml')
	code, _, err := quiet(['kinetics', 'check', missing])
	assert code == 1 && err.starts_with('reflux: ${missing}: '), err
	bad := scratch('bad_kinetics.toml')
	os.write_file(bad, os.read_file(file)!.replace('law = "lhhw"', 'law = "lhw"'))!
	code2, _, err2 := quiet(['kinetics', 'check', bad])
	assert code2 == 1
	assert err2.trim_space() == 'reflux: ${bad}:23: reaction.reforming.law: no law lhw: one of power_law, lhhw, eley_rideal, expression (did you mean lhhw?)'
	for args in [
		['kinetics', 'explain', file, '900 K', '15 bar', 'CH5=1'],
		['kinetics', 'explain', file, '900 K', '15 bar', 'CH4=0.5'],
		['kinetics', 'explain', file, '900 C', '15 bar', 'CH4=1'],
		['kinetics', 'explain', file, '900 K', '15 bar', 'CH4'],
		['kinetics', 'explain', file, '900 K', '15 bar', 'CH4=x'],
	] {
		c, _, e := quiet(args)
		assert c == 1 && e != '', args.str()
	}
	_, _, e1 := quiet(['kinetics', 'explain', file, '900 K', '15 bar', 'CH4=0.5'])
	assert e1.trim_space() == 'reflux kinetics explain: the mole fractions sum to 0.5, not 1'
	for args in [
		['kinetics'],
		['kinetics', 'chek', file],
		['kinetics', 'check'],
		['kinetics', 'explain', file, '900 K'],
		['kinetics', 'explain', file, '900 K', '15 bar'],
		['kinetics', 'check', file, '900 K'],
	] {
		c, _, _ := quiet(args)
		assert c == 2, args.str()
	}
	_, _, e2 := quiet(['kinetics', 'chek', file])
	assert e2.starts_with('reflux kinetics: no kinetics command chek (did you mean check?)')
	c3, out3, _ := quiet(['kinetics', 'help'])
	assert c3 == 0 && out3 == '${plain_help(['kinetics'])}\n'
	// A slip in an option is said to be one, not taken for part of a state.
	c4, _, e4 := quiet(['kinetics', 'check', file, '--jsn', 'x.json'])
	assert c4 == 2 && e4.starts_with('reflux kinetics check: no option --jsn (did you mean --json?)'), e4
}

// `reflux water` (M5a, D13, criterion 9): a state from two SPECs, by
// IAPWS-95 or IF97, as a table and as JSON, and each refusal with why.

fn spec(arg string) Spec {
	return read_spec(arg) or { panic(err) }
}

fn spec_of(g Given, value f64) Spec {
	return Spec{
		given: g
		value: value
	}
}

fn water_at(a Spec, b Spec, use_if97 bool) WaterState {
	return steam(a, b, use_if97) or { panic('${a.given}, ${b.given}: ${err.msg()}') }
}

fn fixture_rows(key string) [][]f64 {
	text := os.read_file(os.join_path(@VMODROOT, 'testdata', 'm5_transport.json')) or { panic(err) }
	m := (json2.decode[json2.Any](text) or { panic(err) }).as_map()
	rows := m[key] or { panic('no ${key}') }
	return rows.as_array().map(it.as_array().map(it.f64()))
}

fn rel(a f64, b f64) f64 {
	return math.abs(a - b) / math.abs(b)
}

fn test_water_prints_a_state_and_writes_its_report() {
	path := scratch('water.json')
	code, out, err := quiet(['water', 'T=450degC', 'P = 40 bar', '--json', path])
	assert code == 0 && err == '', err
	st := water_at(spec('T=450degC'), spec('P = 40 bar'), false)
	assert out == st.table() + '\n'
	text := os.read_file(path)!
	assert text == st.json()
	j := json2.decode[json2.Any](text)!.as_map()
	assert j['formulation']!.str() == 'IAPWS-95' && j['phase']!.str() == 'vapour'
	assert j['T']!.f64() == 723.15 && j['P']!.f64() == 4e6 && 'x' !in j
	per_kg := j['per_kg']!.as_map()
	per_mole := j['per_mole']!.as_map()
	assert per_kg['h']!.f64() == st.whole.h && per_kg['mu']!.f64() == st.whole.mu
	assert per_mole['h']!.f64() == st.whole.h * 0.018015268 && 'mu' !in per_mole
	// Per mole: a density divided by the molar mass, everything else times it.
	assert per_mole['rho']!.f64() == st.whole.rho / 0.018015268
	assert per_mole['v']!.f64() == st.whole.v * 0.018015268
	given := j['given']!.as_array()
	assert given.len == 2 && given[1].as_map()['text']!.str() == '40 bar'
	// A wet state has both phases and the mixture, its x and σ; IF97 its
	// region, 4.
	wet := scratch('wet.json')
	code2, out2, err2 := quiet(['water', 'P=10kPa', 'x=0.9', '--if97', '--json=${wet}'])
	assert code2 == 0 && err2 == '', err2
	assert out2.contains('liquid and vapour, x = 0.9') && out2.contains('region 4')
	w := json2.decode[json2.Any](os.read_file(wet)!)!.as_map()
	assert w['x']!.f64() == 0.9 && w['region']!.int() == 4 && w['sigma']!.f64() > 0.0
	assert w['liquid']!.as_map()['cp']!.f64() > 0.0 && 'cp' !in w['per_kg']!.as_map()
	// Every key is one docs/report-format.md lists for the water report.
	doc := os.read_file(os.join_path(@VMODROOT, 'docs', 'report-format.md'))!.all_after('## The water report').all_before('\n## ')
	mut keys := []string{}
	for line in doc.split_into_lines().filter(it.starts_with('| `')) {
		for i, part in line.all_after('| ').all_before(' |').split('`') {
			if i % 2 == 1 {
				keys << part
			}
		}
	}
	for m in [j, w, w['per_kg']!.as_map(), w['per_mole']!.as_map(), w['liquid']!.as_map()] {
		for k in m.keys() {
			assert k in keys, 'the water report has ${k}, which report-format.md lacks'
		}
	}
	// help
	code3, out3, _ := quiet(['water', 'help'])
	assert code3 == 0 && out3.contains('T=450degC')
}

// Every single-phase state of the iapws package's grid (tools/
// gen_m5_transport.py), from its T and P: the density, viscosity and
// thermal conductivity, by IAPWS-95 and IF97. The package's T and P are
// exact, so this holds the PT flash's root and IF97's region choice.
//
// Measured: IAPWS-95's ρ within 1.9e-12, μ 1.3e-12 and λ 7.0e-12, the
// worst at 647 K and 22 MPa, where the package's density solve is loosest
// (ρ is 1/κ-sensitive there); IF97's ρ within 5.4e-13, μ 4.9e-13 and λ
// 2.9e-11 (region 5, as water/transport_test.v finds on the package's own
// ρ).
fn test_water_against_the_iapws_package() {
	for key, bounds in {
		'iapws95': [1e-11, 1e-11, 5e-11]
		'if97':    [5e-12, 5e-12, 1e-10]
	} {
		mut n := 0
		for r in fixture_rows(key) {
			st := water_at(spec_of(.t, r[0]), spec_of(.p, r[1] * 1e6), key == 'if97')
			for k, d in [rel(st.whole.rho, r[2]), rel(st.whole.mu, r[3]), rel(st.whole.lambda, r[4])] {
				assert d <= bounds[k], '${key} at ${r[0]} K and ${r[1]} MPa: ${['rho', 'mu', 'lambda'][k]} off by ${d}'
			}
			n++
		}
		assert n == if key == 'iapws95' { 791 } else { 775 }
	}
}

// Each pair that fixes a state gives back the state it came from: from a
// grid's (T, P), its (P, h), (P, s) and (T, ρ); from a wet state's (T, x),
// its (P, x), (P, h), (P, s) and (T, ρ). IF97 the same, but (T, ρ).
//
// Measured: T back within 4.3e-9 K by IAPWS-95's (P, h) and (P, s), whose
// flashes stop at 1e-10·RT of their balances, T·R/cp·1e-10 in T, under
// 2.5e-11·T for steam's cp of at least 4R; IF97's within 5.5e-12 K, its
// backward equations finished by Newton. P by (T, ρ) within 3.9% of a
// bound of ρ's rounding through the bulk modulus; a wet state's T within
// 6.4e-11 K and x within 3.9e-12, the balance's 1e-10·RT over h_vap.
fn test_water_pairs_give_back_their_state() {
	mut worst_t := [0.0, 0.0]
	mut worst_p := 0.0
	mut worst_wet := [0.0, 0.0]
	for use_if97 in [false, true] {
		for t in [300.0, 450.0, 640.0, 700.0, 1000.0] {
			for p in [1e4, 1e6, 3e7] {
				st := water_at(spec_of(.t, t), spec_of(.p, p), use_if97)
				ph := water_at(spec_of(.p, p), spec_of(.h, st.whole.h), use_if97)
				ps := water_at(spec_of(.p, p), spec_of(.s, st.whole.s), use_if97)
				for back in [ph, ps] {
					worst_t[int(use_if97)] = math.max(worst_t[int(use_if97)], math.abs(back.t - t))
					assert math.abs(back.t - t) <= 3e-11 * t, '${t} K, ${p} Pa: back at ${back.t} K'
					assert back.phase == st.phase
				}
				if !use_if97 {
					// A liquid's P moves by its bulk modulus, under 3 GPa
					// here, times ρ's rounding.
					tr := water_at(spec_of(.t, t), spec_of(.rho, st.whole.rho), false)
					worst_p = math.max(worst_p, math.abs(tr.p - p) / (1e-12 * p + 3e9 * 1e-13))
					assert math.abs(tr.p - p) <= 1e-12 * p + 3e9 * 1e-13, '${t} K, ${p} Pa: back at ${tr.p} Pa'
					assert tr.phase == st.phase
				}
			}
		}
		for t in [300.0, 450.0, 640.0] {
			for x in [0.0, 0.3, 1.0] {
				st := water_at(spec_of(.t, t), spec_of(.x, x), use_if97)
				assert st.x == x && st.sigma > 0.0
				assert st.phase == match x {
					0.0 { 'saturated liquid' }
					1.0 { 'saturated vapour' }
					else { 'liquid and vapour' }
				}
				px := water_at(spec_of(.p, st.p), spec_of(.x, x), use_if97)
				worst_t[int(use_if97)] = math.max(worst_t[int(use_if97)], math.abs(px.t - t))
				assert math.abs(px.t - t) <= 1e-9, '${t} K, x = ${x}: (P, x) at ${px.t} K'
				if x == 0.3 {
					mut backs := [
						water_at(spec_of(.p, st.p), spec_of(.h, st.whole.h), use_if97),
						water_at(spec_of(.p, st.p), spec_of(.s, st.whole.s), use_if97),
					]
					if !use_if97 {
						backs << water_at(spec_of(.t, t), spec_of(.rho, st.whole.rho), false)
					}
					for back in backs {
						worst_wet[0] = math.max(worst_wet[0], math.abs(back.t - t))
						worst_wet[1] = math.max(worst_wet[1], math.abs(back.x - x))
						assert math.abs(back.t - t) <= 1e-9 && math.abs(back.x - x) <= 1e-10, '${t} K: back at ${back.t} K, x = ${back.x}'
						l, v := back.liquid or { panic('no liquid') }, back.vapour or { panic('no vapour') }
						assert l.rho > v.rho && math.is_nan(back.whole.cp)
					}
				}
			}
		}
	}
	println('T back: IAPWS-95 ${worst_t[0]:.2e} K, IF97 ${worst_t[1]:.2e} K; P by (T, rho) ${worst_p:.2e} of its bound; wet T ${worst_wet[0]:.2e} K, x ${worst_wet[1]:.2e}')
}

// A SPEC's units: offsets, gauge pressures, molar values and percentages
// read as the file's numbers do.
fn test_water_reads_specs_in_any_unit() {
	assert spec('T=450degC').value == 723.15
	assert spec('T = 450 degC').value == 723.15
	assert spec('P=40bar').value == 4e6
	assert spec('p=1atm').value == 101325.0
	assert spec('x=50%').value == 0.5
	assert rel(spec('rho=1g/cm3').value, 1000.0) <= 1e-15
	assert math.abs(spec('h=54.0412kJ/mol').value - 54.0412e3 / 0.018015268) <= 1e-9
	assert math.abs(spec('s=6.5kJ/(kg*K)').value - 6500.0) <= 1e-12
	assert math.abs(spec('s=117.1J/(mol*K)').value - 117.1 / 0.018015268) <= 1e-9
	assert spec('rho=2e5mol/m3').value == 2e5 * 0.018015268
	assert spec('h=3e3kJ/kg').value == 3e6
}

// Each refusal says why: a wrong SPEC or pair is a wrong command (2), a
// state water or the formulation lacks is 1.
fn test_water_refusals() {
	for args, want in {
		'T=300K':                     'it needs two SPECs'
		'T=300K P=1bar h=1kJ/kg':     'it needs two SPECs, not 3'
		'T=300K T=310K':              'T is given twice'
		'T=300 P=1bar':               'it needs a unit'
		'T=300K P=1kg':               'P=1kg'
		'T=300K q=1':                 'no property q'
		'T=300K x=2':                 'x is from 0 to 1'
		'P=1bar h=3000kJ/K':          'not of kJ/kg or kJ/mol'
		'T=300K rho=-1kg/m3':         'a density is above zero'
		'T=300K P=1bar --json':       '--json needs a file name'
		'T=300K P=1bar --json=':      '--json needs a file name'
		'T=300K P=1bar --json -':     '--json needs a file name, not -'
		'T=300K P=1bar --jsn x':      'no option --jsn'
		'T=300K h=100kJ/kg':          'T and h fix no state'
		'T=275K s=0.1kJ/(kg*K)':      'T and s can fix two states'
		'P=1bar rho=1000kg/m3':       'P and rho can fix two states'
		'h=2000kJ/kg x=0.5':          'h and x can fix two states'
		'h=2000kJ/kg s=6kJ/(kg*K)':   "doesn't solve for T and P from h and s"
		'T=500K rho=800kg/m3 --if97': 'IF97 has no state from T and rho'
	} {
		code, out, err := quiet(['water', ...args.split(' ')])
		assert code == 2 && out == '', args
		assert err.contains(want), '${args}: ${err}'
	}
	for args, want in {
		'T=240K P=1bar':         'no state below 251.165 K'
		'T=1300K P=1bar':        'IAPWS-95 holds to 1273.15 K (R6-95): not 1300 K'
		'T=500K P=1100MPa':      'IAPWS-95 holds to 1000 MPa (R6-95): not 1100 MPa'
		'P=1100MPa h=1000kJ/kg': 'IAPWS-95 holds to 1000 MPa'
		'T=650K x=0.5':          'no saturated states at or above its critical point'
		'P=23MPa x=0.5':         'no saturated states at or above its critical point'
		'T=260K P=500MPa':       'ice V at 260 K and 500 MPa'
		'T=300K P=1000MPa':      'ice VI'
		'T=500K rho=1300kg/m3':  'denser than 4 ρc'
		'T=2300K P=1bar --if97': 'no state by IF97'
		'T=270K P=1bar --if97':  'no state by IF97'
	} {
		code, out, err := quiet(['water', ...args.split(' ')])
		assert code == 1 && out == '', args
		assert err.contains(want), '${args}: ${err}'
	}
	// Ice Ih makes a liquid below 273.16 K and its melting pressure
	// metastable: the state stands, with a note.
	cold := water_at(spec('T=265K'), spec('P=1bar'), false)
	assert cold.phase == 'liquid' && cold.notes.any(it.contains('ice Ih is the stable phase'))
	assert water_at(spec('T=265K'), spec('P=200MPa'), false).notes.len == 0
	// A vapour below its sublimation pressure is stable.
	assert water_at(spec('T=265K'), spec('P=100Pa'), false).notes.len == 0
}

// R14-08's melting and sublimation pressures against its Table 3, to the
// printed digits.
fn test_ice_curves_against_r14_08() {
	assert math.abs(ih_melting_pressure(260.0) - 138.268e6) <= 500.0
	for t, want in {
		254.0: [268.685e6, 500.0]
		265.0: [479.640e6, 500.0]
		320.0: [1356.76e6, 5000.0]
	} {
		top, _ := melting_top(t) or { panic('none at ${t}') }
		assert math.abs(top - want[0]) <= want[1], '${t} K: ${top}'
	}
	assert math.abs(sublimation_pressure(230.0) - 8.94735) <= 0.000005
}

fn test_water_numbers_are_shown_to_seven_figures() {
	for x, want in {
		723.15:          '723.15'
		4e6:             '4000000'
		1.23456789e7:    '1.234568e7'
		0.00012345678:   '0.0001234568'
		1.5e-5:          '1.5e-5'
		-0.5:            '-0.5'
		9999999.6:       '1e7'
		0.99999996:      '1'
		318.95632892394: '318.9563'
	} {
		assert shown(x) == want, '${x}: ${shown(x)}'
	}
}

const m12_dir = os.join_path(@VMODROOT, 'testdata', 'flowsheets')

// `reflux envelope` (M12 step 13): a feed's envelope on the file's model,
// the module's own answer point for point, its critical point placed on
// the line, and LKP's critical point its envelope's (no F(T, V)).
fn test_envelope_prints_a_stream_and_writes_its_json() {
	file := os.join_path(m12_dir, 'lkp_gas.toml')
	path := scratch('envelope.json')
	code, out, err := quiet(['envelope', file, '--json', path])
	assert code == 0 && err == '', err
	j := json2.decode[json2.Any](os.read_file(path)!)!.as_map()
	assert j['format']!.int() == 1 && j['stream']!.str() == 'gas' && j['model']!.str() == 'LKP'
	l := flowsheet.load(file)!
	z := [0.80, 0.08, 0.06, 0.04, 0.02]
	env := envelope.envelope(l.fluid.model, z)!
	points := j['points']!.as_array()
	assert points.len == env.points.len && env.points.len > 50
	for k, p in points {
		q := p.as_map()
		assert q['t']!.f64() == env.points[k].t && q['p']!.f64() == env.points[k].p
	}
	crit := j['criticals']!.as_array()
	assert crit.len == 1 && env.criticals.len == 1
	assert crit[0].as_map()['t']!.f64() == env.criticals[0].t
	assert j['complete']!.bool() && j['critical_points']!.as_array().len == 0
	assert j['critical_note']!.str().contains('LKP has no F(T, V)')
	assert out.contains('critical point') && out.contains('cricondenbar: ')
	// The critical point is placed between the two points that bracket it.
	lines := out.split('\n')
	at := lines.index(lines.filter(it.ends_with('critical point'))[0])
	before, after := lines[at - 1].fields(), lines[at + 1].fields()
	ct := env.criticals[0].t
	assert (before[0].f64() - ct) * (after[0].f64() - ct) <= 0.0
}

// A stream that lacks one of the file's compounds is traced on the rest,
// its absent compound 0 in every point.
fn test_envelope_of_a_stream_lacking_a_compound() {
	path := scratch('gas.json')
	code, out, err := quiet(['envelope', os.join_path(m12_dir, 'psrk_absorber.toml'), '--stream',
		'gas', '--json', path])
	assert code == 0 && err == '', err
	j := json2.decode[json2.Any](os.read_file(path)!)!.as_map()
	for p in j['points']!.as_array() {
		q := p.as_map()
		assert q['liquid']!.as_array()[2].f64() == 0.0 && q['vapour']!.as_array()[2].f64() == 0.0
	}
	assert j['critical_note']!.str().contains('gas has none of methanol')
	assert out.contains("the line's critical point: ")
	// A stream of the solved flowsheet, by name.
	code2, _, err2 := quiet(['envelope', os.join_path(m12_dir, 'psrk_absorber.toml'), '--stream',
		'clean_gas'])
	assert code2 == 0 && err2 == '', err2
}

// --binary: the module's diagram of two of the file's compounds, on the
// file's own model with the third absent; acetone–methanol's
// minimum-boiling azeotrope at 1 atm (measured near x 0.80, 328.4 K).
fn test_envelope_binary_diagram() {
	file := os.join_path(m12_dir, 'mhv2_nrtl.toml')
	path := scratch('binary.json')
	code, out, err := quiet(['envelope', file, '--binary', 'acetone', 'methanol', '--at', '1 atm',
		'--json', path])
	assert code == 0 && err == '', err
	j := json2.decode[json2.Any](os.read_file(path)!)!.as_map()
	assert j['kind']!.str() == 'txy' && j['at']!.f64() == 101325.0
	l := flowsheet.load(file)!
	d := envelope.txy(envelope.binary_of(l.fluid.model, 0, 1)!, 101325.0)!
	az := j['azeotropes']!.as_array()
	assert az.len == 1 && d.azeotropes.len == 1
	a := az[0].as_map()
	assert a['x']!.f64() == d.azeotropes[0].x && a['minimum_boiling']!.bool()
	assert a['x']!.f64() > 0.75 && a['x']!.f64() < 0.85, '${a}'
	assert out.contains('minimum-boiling azeotrope: x acetone 0.81')
	code2, out2, err2 := quiet(['envelope', file, '--binary', 'acetone', 'water', '--at', '330 K'])
	assert code2 == 0 && err2 == '', err2
	assert out2.starts_with('acetone–water on SRK with MHV2: P–x–y at 330 K')
}

fn test_envelope_refusals() {
	file := os.join_path(m12_dir, 'mhv2_nrtl.toml')
	for args, want in {
		'--binary acetone':                               '--binary needs two compounds'
		'--binary acetone methanol':                      '--binary needs --at'
		'--binary acetone acetone --at 1atm':             'not acetone twice'
		'--binary acetone ethanol --at 1atm':             'ethanol is not one of the components'
		'--binary acetone water --at 5kg':                '--at is a temperature or a pressure'
		'--binary acetone water --at 1atm --stream feed': "--stream is an envelope's"
		'--at 1atm':                                      "--at is --binary's"
		'--stream nope':                                  'no stream nope'
		'--jsn x':                                        'no option --jsn'
		'--json':                                         '--json needs a file name'
		'--json --stream feed':                           '--json needs a file name'
		'--stream=':                                      '--stream needs a value'
		'--binary acetone water --at=':                   '--at needs a value'
	} {
		code, out, err := quiet(['envelope', file, ...args.split(' ')])
		assert code == 2 && out == '', args
		assert err.contains(want), '${args}: ${err}'
	}
	code, _, err := quiet(['envelope'])
	assert code == 2 && err.contains('it needs a flowsheet file')
	code1, _, err1 := quiet(['envelope', scratch('missing.toml')])
	assert code1 == 1 && err1.contains("it can't be read"), err1
	code3, out3, _ := quiet(['envelope', 'help'])
	assert code3 == 0 && out3.contains('reflux envelope FILE --binary A B')
}

// reflux serve's tools (M14 step 5) answer each command's own JSON: the
// steam table's and the envelope's byte for byte; the kinetics check's
// findings as the command prints them.
// StopNow stops at once.
struct StopNow {}

fn (mut s StopNow) stop() bool {
	return true
}

fn test_the_services_tools_are_the_commands() {
	tools := ServeTools{}
	water_json := scratch('water.json')
	quiet(['water', 'T=450degC', 'P=40bar', '--json', water_json])
	assert tools.water('T=450degC', 'P=40bar', false)! == os.read_file(water_json)!
	quiet(['water', 'T=450degC', 'P=40bar', '--if97', '--json', water_json])
	assert tools.water('T=450degC', 'P=40bar', true)! == os.read_file(water_json)!
	tools.water('T=450degC', 'T=400degC', false) or {
		assert err.msg().contains('T'), err.msg()
	}
	gas := os.join_path(m12_dir, 'lkp_gas.toml')
	env_json := scratch('envelope.json')
	quiet(['envelope', gas, '--json', env_json])
	loaded := flowsheet.load(gas, makers: unit_makers())!
	assert tools.envelope(loaded, gas, '', envelope.Unstopped{})! == os.read_file(env_json)!
	// The service's cancel reaches the trace.
	if _ := tools.envelope(loaded, gas, '', StopNow{}) {
		assert false, 'not stopped'
	} else {
		assert envelope.is_cancelled(err), err.msg()
	}
	file := os.join_path(kinetics_dir, 'xu_froment.toml')
	state := ['900 K', '15 bar', 'CH4=0.2', 'H2O=0.45', 'H2=0.2', 'CO=0.1', 'CO2=0.05']
	mut args := ['kinetics', 'check', file]
	args << state
	_, out, _ := quiet(args)
	k := json2.decode[json2.Any](tools.kinetics(os.read_file(file)!, file, state)!)!.as_map()
	findings := k['findings']!.as_array().map(it.as_map())
	assert k['reactions']!.int() == 3 && k['rates']!.int() == 3
	assert findings.map('${it['severity']!.str()}: ${it['message']!.str()}') == out.trim_space().split_into_lines()[1..]
}

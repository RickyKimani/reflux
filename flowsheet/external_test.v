module flowsheet

// The python unit (M10b step 7, D8 as amended), with classes written in V
// standing in for Python's: a heater's work is the heater's flowsheet bit
// for bit inside a recycle, and as an input varied; a unit that
// reacts is checked on its elements, and one that doesn't on its
// components; and whatever a class gives that reflux can't use is refused,
// saying what, as is a file that can't have one.
import math
import os

const reference_text = os.read_file(os.join_path(@VMODROOT, 'testdata', 'flowsheets',
	'reference.toml')) or { panic(err) }

// Classes in V: each by its name, as the Python package registers them.
struct VClasses {
	known []string = ['heater', 'burn', 'wrong']
	// what the class `wrong` does wrong, for the refusals
	mistake string
}

fn (c VClasses) names() []string {
	return c.known
}

fn param(call ExternalCall, name string) f64 {
	return call.values[call.names.index(name)]
}

fn (c VClasses) run(class string, call ExternalCall) !ExternalAnswer {
	inlet := call.inlets[0]
	match class {
		'heater' {
			// The heater's outlet_T: its inlet's flows at T and its P.
			return ExternalAnswer{
				outlets: [
					ExternalOutlet{
						flows: inlet.flows.clone()
						spec:  .pt
						a:     param(call, 'T')
						b:     inlet.p
					},
				]
			}
		}
		'burn' {
			// CH4 + 2 O2 = CO2 + 2 H2O, every CH4 burnt: methane, oxygen,
			// carbon dioxide, water, nitrogen. extra makes CO2 from nothing.
			ch4 := inlet.flows[0]
			extra := if call.names.contains('extra') { param(call, 'extra') } else { 0.0 }
			return ExternalAnswer{
				outlets: [
					ExternalOutlet{
						flows: [0.0, inlet.flows[1] - 2 * ch4, inlet.flows[2] + ch4 + extra,
							inlet.flows[3] + 2 * ch4, inlet.flows[4]]
						spec:  .pt
						a:     param(call, 'T')
						b:     inlet.p
					},
				]
			}
		}
		else {
			f := inlet.flows.clone()
			ok := ExternalOutlet{
				flows: f
				spec:  .pt
				a:     300
				b:     inlet.p
			}
			return match c.mistake {
				'raises' {
					error('Traceback (most recent call last):\n  ValueError: no')
				}
				'two' {
					ExternalAnswer{
						outlets: [ok, ok]
					}
				}
				'short' {
					ExternalAnswer{
						outlets: [ExternalOutlet{
							...ok
							flows: f[1..]
						}]
					}
				}
				'nan flow', 'negative flow' {
					mut g := f.clone()
					g[2] = if c.mistake == 'nan flow' { math.nan() } else { -1e-3 }
					ExternalAnswer{
						outlets: [ExternalOutlet{
							...ok
							flows: g
						}]
					}
				}
				'cold' {
					ExternalAnswer{
						outlets: [ExternalOutlet{
							...ok
							a: 0
						}]
					}
				}
				'no P', 'zero P' {
					ExternalAnswer{
						outlets: [ExternalOutlet{
							...ok
							b: if c.mistake == 'no P' { math.nan() } else { 0.0 }
						}]
					}
				}
				'empty' {
					// Its second outlet empty: flashed on the inlet's
					// composition, as a splitter's empty outlet keeps it.
					ExternalAnswer{
						outlets: [ok, ExternalOutlet{
							...ok
							flows: []f64{len: f.len}
						}]
					}
				}
				'infinite H' {
					ExternalAnswer{
						outlets: [ExternalOutlet{
							...ok
							spec: .ph
							a:    inlet.p
							b:    math.inf(1)
						}]
					}
				}
				'infinite duty' {
					ExternalAnswer{
						outlets: [ok]
						duty:    math.inf(-1)
					}
				}
				'wrong duty' {
					// 1 kW, where its outlet at its inlet's T needs none.
					ExternalAnswer{
						outlets: [ok]
						duty:    1.0e3
					}
				}
				'warns' {
					ExternalAnswer{
						outlets:  [ok]
						warnings: ['one', 'two']
					}
				}
				else {
					error('no mistake ${c.mistake}')
				}
			}
		}
	}
}

// python_reference is the reference flowsheet at format 7, its cooler the
// heater class or the heater itself.
fn python_reference(python bool) string {
	text := reference_text.replace('format = 1', 'format = 7')
	if !python {
		return text
	}
	return text.replace('type = "heater"\nin = "mixed"\nout = "cold"\noutlet_T = "230 K"',
		'type = "python"\nclass = "heater"\nin = "mixed"\nout = "cold"\nparameters = { T = "230 K" }')
}

fn solved_report(l Loaded) !string {
	sol := l.solve()!
	return l.report(sol).json()
}

fn test_a_python_heater_is_the_heaters_flowsheet() {
	heater := load_text(python_reference(false))!
	py := load_text(python_reference(true), classes: VClasses{})!
	want := solved_report(heater)!
	got := solved_report(py)!
	// Every number, the tear's passes among them, the heater's: the unit's
	// type alone differs.
	assert got == want.replace('"name": "cooler",\n      "type": "heater"', '"name": "cooler",\n      "type": "python"')
	assert got != want
	// Its parameter is an input, varied as the heater's outlet_T is.
	inputs := py.inputs()
	k := inputs.map(it.key).index('unit.cooler.parameters.T')
	assert k >= 0 && inputs[k].value == 230.0, inputs.map(it.key).str()
	h := heater.inputs()
	j := h.map(it.key).index('unit.cooler.outlet_T')
	assert solved_report(py.with([inputs[k]], [240.0])!)! == solved_report(heater.with([h[j]],
		[240.0])!)!.replace('"type": "heater"', '"type": "python"')
}

// On a recycle that begins empty its failure is its own words, a traceback's last line
// last, with nothing of reflux's after it.
fn test_a_failure_on_a_recycle_is_its_own_words() {
	text := python_reference(true).replace('class = "heater"', 'class = "wrong"')
	l := load_text(text, classes: VClasses{ mistake: 'raises' })!
	l.solve() or {
		assert err.msg().ends_with('Traceback (most recent call last):\n  ValueError: no'), err.msg()
		return
	}
	assert false
}

const burner = 'format = 7

[components]
names = ["methane", "oxygen", "carbon dioxide", "water", "nitrogen"]

[model]
equation = "PR"

[feed.air]
T = "300 K"
P = "1 bar"
molar_flows = { methane = "1 mol/s", oxygen = "3 mol/s", nitrogen = "10 mol/s" }

[unit.burner]
type = "python"
class = "burn"
in = "air"
out = "flue"
reacts = true
parameters = { T = "1500 K" }
'

fn test_a_unit_that_reacts_is_checked_on_its_elements() {
	l := load_text(burner, classes: VClasses{})!
	sol := l.solve()!
	r := l.report(sol)
	u := r.units[0]
	assert u.balance.component <= 1e-15, '${u.balance}'
	flue := r.streams.filter(it.name == 'flue')[0]
	assert flue.t == 1500.0
	// The heat it gives off is the balance's, H out less H in, which closes
	// to rounding: a mole of methane's 802 kJ, less 13 mol of flue heated
	// to 1500 K.
	assert u.balance.energy <= 1e-15, '${u.balance}'
	assert u.energy[0].rate > -2.3e5 && u.energy[0].rate < -2.1e5, '${u.energy}'
	// Said not to react, its components don't balance.
	plain := load_text(burner.replace('reacts = true\n', ''), classes: VClasses{})!
	mut why := ''
	plain.solve() or {
		e := err as FlowsheetError
		assert e.kind == .unbalanced && e.unit == 'burner'
		why = e.reason
	}
	assert why == 'it closes to 0.14285714285714285 of its flow and 0.0 of F·RT', why
	// Said to react, its elements must balance: CO2 from nothing doesn't.
	made := load_text(burner.replace('{ T = "1500 K" }', '{ T = "1500 K", extra = 0.01 }'),
		classes: VClasses{}
	)!
	why = ''
	made.solve() or {
		e := err as FlowsheetError
		assert e.kind == .unbalanced && e.unit == 'burner'
		why = e.reason
	}
	// Oxygen's row is the worst: 0.02 mol/s of atoms in 14 mol/s.
	assert why.starts_with('it closes to 0.00142857'), why
}

fn wrong(mistake string) string {
	text := burner.replace('class = "burn"', 'class = "wrong"').replace('reacts = true\n',
		'')
	l := load_text(text, classes: VClasses{ mistake: mistake }) or { return 'load: ${err}' }
	l.solve() or {
		e := err as FlowsheetError
		return '${e.kind} ${e.unit}: ${e.reason}'
	}
	return 'solved'
}

fn test_what_a_class_gives_that_reflux_cant_use_is_refused() {
	for mistake, want in {
		'raises':        'unit_failed burner: Traceback (most recent call last):\n  ValueError: no'
		'two':           'unit_failed burner: its calculate gave 2 outlets, for 1'
		'short':         'unit_failed burner: outlet out has 4 flows, for 5 components'
		'nan flow':      "unit_failed burner: outlet out's flow of Carbon dioxide is nan mol/s"
		'negative flow': "unit_failed burner: outlet out's flow of Carbon dioxide is -0.001 mol/s"
		'cold':          "unit_failed burner: outlet out's T is 0 K"
		'no P':          "unit_failed burner: outlet out's P is nan Pa"
		'zero P':        "unit_failed burner: outlet out's P is 0 Pa"
		'infinite H':    "unit_failed burner: outlet out's H is +inf J/mol"
		'infinite duty': 'unit_failed burner: its duty is -inf W'
	} {
		assert wrong(mistake) == want, mistake
	}
	// A duty it gives is checked against its balance, as any unit's.
	assert wrong('wrong duty').starts_with('unbalanced burner: it closes to 0.0 of its flow and 0.0286')
	// Warnings are its unit's.
	l := load_text(burner.replace('class = "burn"', 'class = "wrong"').replace('reacts = true\n',
		''), classes: VClasses{ mistake: 'warns' })!
	sol := l.solve()!
	assert l.report(sol).units[0].warnings == ['one', 'two']
	// An empty outlet has the inlet's composition, and a state.
	e := load_text(burner.replace('class = "burn"', 'class = "wrong"').replace('reacts = true\n',
		'').replace('out = "flue"', 'out = ["flue", "none"]'),
		classes: VClasses{ mistake: 'empty' }
	)!
	got := e.solve()!
	none_ := got.streams['none'] or { panic('no stream none') }
	assert none_.total() == 0.0 && none_.t == 300.0
	assert none_.result.z == got.streams['air'] or { panic('') }.result.z
}

// load_reason is why a text doesn't load.
fn load_reason(text string, classes ?Classes) string {
	load_text(text, classes: classes) or { return err.msg() }
	return 'loaded'
}

fn test_a_file_that_cant_have_a_python_unit_is_refused() {
	// The command line has no classes, and says so.
	assert load_reason(burner, none) == "flowsheet: line 15: unit.burner.type: a python unit's class is Python's: reflux's Python package loads such a file, with the class registered, and the command line can't"
	assert load_reason(burner.replace('format = 7', 'format = 6'), VClasses{}) == 'flowsheet: line 15: unit.burner.type: a python unit needs format 7 (M10b), and this file is format 6'
	assert load_reason(burner.replace('class = "burn"', 'class = "burns"'), VClasses{}) == 'flowsheet: line 16: unit.burner.class: no class burns is registered: heater, burn, wrong are (did you mean burn?)'
	assert load_reason(burner.replace('class = "burn"', 'class = "burns"'), VClasses{
		known: []
	}) == 'flowsheet: line 16: unit.burner.class: no class burns is registered: none is'
	assert load_reason(burner.replace('reacts = true', 'reacts = 1'), VClasses{}) == 'flowsheet: line 19: unit.burner.reacts: it should be true or false'
	assert load_reason(burner.replace('{ T = "1500 K" }', '{ T = "1500 furlongs" }'),
		VClasses{}).contains('furlongs')
	assert load_reason(burner.replace('{ T = "1500 K" }', '{ T = true }'), VClasses{}) == 'flowsheet: line 20: unit.burner.parameters.T: it should be a number, or a quantity with its unit as a string'
	// Neither a number nor a quantity may be anything but finite.
	for value, why in {
		'nan':     'it is nan: a number should be finite'
		'-inf':    'it is -inf: a number should be finite'
		'"1/0 K"': '1/0 K is +inf'
	} {
		got := load_reason(burner.replace('{ T = "1500 K" }', '{ T = ${value} }'), VClasses{})
		assert got == 'flowsheet: line 20: unit.burner.parameters.T: ${why}', got
	}
	// An empty list has no line of its own: its table's.
	assert load_reason(burner.replace('out = "flue"', 'out = []'), VClasses{}) == 'flowsheet: line 14: unit.burner.out: a python unit needs an inlet and an outlet'
	// A parameter on an offset scale reads as a temperature, in SI.
	l := load_text(burner.replace('{ T = "1500 K" }', '{ T = "1226.85 degC", n = 3, V = "2 L" }'),
		classes: VClasses{}
	)!
	u := l.sheet.units[0].unit as ExternalUnit
	assert u.names == ['T', 'n', 'V'] && u.values == [1500.0, 3, 2e-3], '${u.values}'
	// H, C, N and O, by atomic number.
	assert u.reacts && u.rows == [[4.0, 0, 0, 2, 0], [1.0, 0, 1, 0, 0], [0.0, 0, 0, 0, 2],
		[0.0, 2, 2, 1, 0]], '${u.rows}'
}

fn test_a_state_with_no_finite_h_is_refused() {
	// Above about 1e10 K the ideal-gas Cp overflows, and a flash's answer
	// there has no finite H: a balance over it would be NaN, which passed
	// the solver's checks (M10b step 9's fuzzing, through a feed's T set to
	// 1e12 K). A feed so is refused at its table, an outlet so in its unit.
	hot := python_reference(false).replace('T = "300 K"', 'T = "1e12 K"')
	// Infinite as well as NaN, each of H, S and V.
	assert Stream{ t: 1, p: 2 }.unfinite() == ''
	assert Stream{ t: 1, p: 2, h: math.inf(1) }.unfinite() == 'its state at 1 K and 2 Pa has no finite H'
	assert Stream{ t: 1, p: 2, s: math.inf(-1) }.unfinite().ends_with('no finite S')
	assert Stream{ t: 1, p: 2, v: math.nan() }.unfinite().ends_with('no finite V')
	why := load_reason(hot, none)
	assert why == 'flowsheet: line 14: feed.feed: its state at 1e12 K and 3000000 Pa has no finite H', why
	for text in [
		python_reference(false).replace('outlet_T = "230 K"', 'outlet_T = "1e12 K"'),
		python_reference(true).replace('{ T = "230 K" }', '{ T = "1e12 K" }'),
	] {
		l := load_text(text, classes: VClasses{})!
		l.solve() or {
			e := err as FlowsheetError
			assert e.kind == .flash_failed && e.unit == 'cooler', '${e.kind} ${e.unit}'
			assert e.reason.starts_with('outlet cold: its state at 1e12 K'), e.reason
			continue
		}
		assert false, 'solved at 1e12 K'
	}
}

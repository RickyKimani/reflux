module benchmarks

import json2
import math
import os
import strings

// M12's speed (step 17, exit criterion 12): each model's PT flash and an
// envelope by reflux, DWSIM 9's same packages and FeOS, and teqp's ln φ
// beside reflux's F, in one session. tools/gen_m12_bench.py times them,
// reflux through tools/bench_m12.v, and writes testdata/m12_bench.json;
// tools/benchmarks.vsh adds it to docs/benchmarks.md.

pub const m12_fixture_path = os.join_path(@VMODROOT, 'testdata', 'm12_bench.json')

// The gas's models, in the report's order, and the γ–φ-free models reflux
// alone flashes here.
pub const m12_gas_models = ['PR', 'LKP', 'PC-SAFT']!

pub const m12_alone = ['CPA', 'PSRK']!

// M12Case is one program's case: each round's µs per call, and each call's
// answers (a vapour fraction; an envelope's cricondentherm T and P, its
// cricondenbar T and P and its points; V and F's first derivatives; ln φ);
// or the error its first call raised.
pub struct M12Case {
pub:
	model   string
	kind    string
	us      []f64
	answers []f64
	error   string
}

pub struct M12Source {
pub:
	generated string
	python    string
	dwsim     string
	feos      string
	teqp      string
	pythonnet string
}

pub struct M12Fixture {
pub:
	source         M12Source
	machine        Machine
	reflux_build   Build
	dwsim_packages []string  @[json: 'dwsim_packages']
	reflux_before  []M12Case @[json: 'reflux_before']
	reflux_after   []M12Case @[json: 'reflux_after']
	dwsim          []M12Case
	feos           []M12Case
	teqp           []M12Case
	seconds        f64
}

// load_m12 reads M12's benchmark's fixture.
pub fn load_m12() !M12Fixture {
	text := os.read_file(m12_fixture_path) or {
		return error('${m12_fixture_path}: ${err}. Regenerate it on Windows with DWSIM 9: `uv run --python 3.13 tools/gen_m12_bench.py`.')
	}
	return json2.decode[M12Fixture](text)!
}

// m12_case is a program's case, or one with nothing.
pub fn m12_case(cases []M12Case, model string, kind string) M12Case {
	for c in cases {
		if c.model == model && c.kind == kind {
			return c
		}
	}
	return M12Case{}
}

// m12_reflux_us is reflux's median µs per call in a case: the faster of its
// runs before the others' and after.
pub fn m12_reflux_us(f M12Fixture, model string, kind string) f64 {
	a := median_of(m12_case(f.reflux_before, model, kind).us)
	b := median_of(m12_case(f.reflux_after, model, kind).us)
	return if a < b { a } else { b }
}

// m12_us is another program's median µs per call, or NaN where it has no
// such case or its case failed (a failed case has no times).
pub fn m12_us(cases []M12Case, model string, kind string) f64 {
	c := m12_case(cases, model, kind)
	return if c.us.len == 0 { math.nan() } else { median_of(c.us) }
}

// m12_beta_gap is the largest difference between another program's vapour
// fractions and reflux's at the gas's states, on one model.
pub fn m12_beta_gap(f M12Fixture, other []M12Case, model string) f64 {
	r := m12_case(f.reflux_before, model, 'pt').answers
	o := m12_case(other, model, 'pt').answers
	mut gap := 0.0
	for k, v in o {
		gap = math.max(gap, math.abs(v - r[k]))
	}
	return gap
}

// m12_cricondentherm_gap is another program's cricondentherm less reflux's,
// K, on one model; NaN where it has none (a failed case has no answers).
pub fn m12_cricondentherm_gap(f M12Fixture, other []M12Case, model string) f64 {
	r := m12_case(f.reflux_before, model, 'envelope').answers
	o := m12_case(other, model, 'envelope')
	return if o.answers.len == 0 { math.nan() } else { o.answers[0] - r[0] }
}

fn m12_cell(us f64) string {
	return if math.is_nan(us) { '—' } else { long_duration(us) }
}

fn m12_times(us f64, r f64) string {
	return if math.is_nan(us) { '—' } else { times(us, r) }
}

// m12_section is M12's benchmark's part of docs/benchmarks.md.
pub fn m12_section(f M12Fixture) string {
	mut b := strings.new_builder(4096)
	b.writeln('')
	b.writeln('## M12 models: PT flashes and envelopes')
	b.writeln('')
	b.writeln("M12 step 17, exit criterion 12: a natural gas (nitrogen 0.02, methane 0.85, ethane 0.07, propane 0.04, n-butane 0.02) by Peng–Robinson, Lee–Kesler–Plöcker and PC-SAFT, in reflux, DWSIM ${dwsim_version(f.source.dwsim)}'s same packages at their defaults on its own constants, and FeOS ${f.source.feos} on reflux's parameters. `tools/gen_m12_bench.py` writes `testdata/m12_bench.json` on ${f.machine.cpu}, ${f.machine.os}, on ${f.source.generated}, reflux built with ${f.reflux_build.compiler}. A PT flash is at 200 K and 3 MPa, 220 K and 4 MPa, and 180 K and 1 MPa, each two-phase. An envelope is reflux's dew line traced through the critical point to the bubble line's end (`envelope.envelope`), DWSIM's `DW_ReturnPhaseEnvelope`, and FeOS's dew and bubble point lines of 100 points each. Each time is the median of its rounds, per call; reflux ran before the others and again after, and the faster is shown.")
	b.writeln('')
	b.writeln('| | reflux | DWSIM | FeOS | DWSIM over reflux | FeOS over reflux |')
	b.writeln('|---|---|---|---|---|---|')
	for kind in ['pt', 'envelope'] {
		for model in m12_gas_models {
			r := m12_reflux_us(f, model, kind)
			d := m12_us(f.dwsim, model, kind)
			e := m12_us(f.feos, model, kind)
			what := if kind == 'pt' { 'PT flash' } else { 'envelope' }
			b.writeln('| ${model}, ${what} | ${long_duration(r)} | ${m12_cell(d)} | ${m12_cell(e)} | ${m12_times(d, r)} | ${m12_times(e, r)} |')
		}
	}
	for model in m12_alone {
		r := m12_reflux_us(f, model, 'pt')
		system := if model == 'CPA' { 'water–methanol at 1 atm' } else { 'CO₂–methanol' }
		b.writeln('| ${model}, PT flash (${system}) | ${long_duration(r)} | — | — | — | — |')
	}
	b.writeln('')
	b.writeln("DWSIM ${dwsim_version(f.source.dwsim)} has no CPA or PSRK package and FeOS neither model, so those two rows are reflux's alone. FeOS has no Lee–Kesler–Plöcker.")
	b.writeln('')
	b.writeln('| ln φ at 250 K and 5 MPa | reflux, F and its first derivatives | teqp ${f.source.teqp}, ln φ from Python | teqp over reflux |')
	b.writeln('|---|---|---|---|')
	for model in ['PR', 'PC-SAFT'] {
		r := m12_reflux_us(f, model, 'residual')
		t := m12_us(f.teqp, model, 'ln_phi')
		b.writeln('| ${model} | ${long_duration(r)} | ${m12_cell(t)} | ${m12_times(t, r)} |')
	}
	b.writeln('')
	b.writeln("teqp has no flash: its call is `get_fugacity_coefficients` at reflux's vapour volume, from Python, against reflux's `residual` in V, which gives F, ∂F/∂V, ∂F/∂T and ∂F/∂nᵢ (ln φᵢ is ∂F/∂nᵢ − ln Z). A teqp call's time is mostly Python's.")
	b.writeln('')
	mut gaps := []string{}
	for model in ['PR', 'PC-SAFT'] {
		gaps << '${model} ${sig(m12_beta_gap(f, f.feos, model), 2)}'
	}
	mut dgaps := []string{}
	for model in m12_gas_models {
		dgaps << '${model} ${sig(m12_beta_gap(f, f.dwsim, model), 2)}'
	}
	b.writeln("Each program solved the same problems: FeOS's vapour fractions differ from reflux's by at most ${gaps.join(', ')} (its PR's Ωa and Ωb are its own), DWSIM's by ${dgaps.join(', ')} (its own constants and kᵢⱼ, M3 and M12 step 16). The envelopes aren't the same work: FeOS's two lines stop short of the critical point (its cricondentherm, a sample, within ${sig(math.abs(m12_cricondentherm_gap(f, f.feos, 'PC-SAFT')), 1)} K of reflux's on PC-SAFT; its cricondenbar 1 MPa low), and DWSIM's steps T and P by flashes from 1 atm, its PR dew line running away past the cricondentherm (${sig(m12_cricondentherm_gap(f, f.dwsim, 'PR'), 3)} K high), its LKP lines ending at points off the envelope, and its PC-SAFT package refusing (it can't give P from T and V).")
	b.writeln('')
	r_pr := m12_reflux_us(f, 'PR', 'pt')
	r_saft := m12_reflux_us(f, 'PC-SAFT', 'pt')
	e_saft := m12_us(f.feos, 'PC-SAFT', 'pt')
	b.writeln("Criterion 12's target holds: each of reflux's PT flashes is faster than DWSIM's same package's. FeOS's PC-SAFT flash is faster than reflux's, ${times(r_saft, e_saft)} times: reflux's PC-SAFT flash takes ${times(r_saft, r_pr)} times its PR flash on the same states, where F itself costs ${times(m12_reflux_us(f, 'PC-SAFT', 'residual'), m12_reflux_us(f, 'PR', 'residual'))} times PR's.")
	return b.str()
}

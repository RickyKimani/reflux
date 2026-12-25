// M12's benchmark (step 17, exit criterion 12): what each program solved,
// and that the committed report shows it. The timings depend on the
// machine, so they aren't asserted beyond being there; tools/benchmarks.vsh
// writes them to docs/benchmarks.md.
import benchmarks
import components
import envelope
import flash
import math
import os
import thermo

const gas = ['nitrogen', 'methane', 'ethane', 'propane', 'n-butane']

const gas_z = [0.02, 0.85, 0.07, 0.04, 0.02]

const gas_states = [[200.0, 3e6], [220.0, 4e6], [180.0, 1e6]]

fn gas_fluid(db components.Database, model string) !thermo.Fluid {
	return match model {
		'PR' { db.fluid(.pr, gas)! }
		'LKP' { db.lkp(gas)!.fluid }
		else { db.pcsaft(gas)!.fluid }
	}
}

// Each gas case's answers solved again under this build, against the
// fixture's (gcc -prod): β to 1e-9, the flashes' tolerance through two
// compilers; the envelope's cricondentherm and cricondenbar to 1e-7 of
// themselves, each located on the line by Newton; F to 1e-12 of its terms;
// and the same bits before the others' runs and after.
fn test_reflux_solved_what_it_says() {
	f := benchmarks.load_m12()!
	db := components.load_default()!
	for model in benchmarks.m12_gas_models {
		fl := gas_fluid(db, model)!
		for kind in ['pt', 'envelope', 'residual'] {
			want := benchmarks.m12_case(f.reflux_before, model, kind)
			if kind == 'residual' && model == 'LKP' {
				assert want.answers.len == 0
				continue
			}
			assert want.answers == benchmarks.m12_case(f.reflux_after, model, kind).answers, '${model} ${kind}'
			assert want.us.len == if kind == 'envelope' { 5 } else { 20 }, '${model} ${kind}'
			match kind {
				'pt' {
					for k, s in gas_states {
						got := flash.pt(fl.model, s[0], s[1], gas_z)!.beta
						assert math.abs(got - want.answers[k]) <= 1e-9, '${model} ${k}: ${got}'
					}
				}
				'envelope' {
					e := envelope.envelope(fl.model, gas_z)!
					ct := e.cricondentherm or { panic('${model}: no cricondentherm') }
					cb := e.cricondenbar or { panic('${model}: no cricondenbar') }
					for k, got in [ct.t, ct.p, cb.t, cb.p] {
						assert math.abs(got - want.answers[k]) <= 1e-7 * want.answers[k], '${model} ${k}: ${got}'
					}
				}
				else {
					m := fl.helmholtz()!
					st := thermo.solve_tp(m, 250.0, 5e6, gas_z, .vapor)!
					r := m.residual(250.0, st.v, gas_z)
					mut got := [st.v, r.f, r.f_v, r.f_t]
					got << r.f_n
					for k, g in got {
						assert math.abs(g - want.answers[k]) <= 1e-12 * math.max(math.abs(want.answers[k]),
							1.0), '${model} ${k}: ${g}'
					}
				}
			}
		}
	}
	for model in benchmarks.m12_alone {
		c := benchmarks.m12_case(f.reflux_before, model, 'pt')
		assert c.answers.len == 3 && c.us.len == 20, model
		// each state two-phase
		for b in c.answers {
			assert b > 0.0 && b < 1.0, '${model} ${b}'
		}
	}
}

// The others solved the same problems, measured:
// - FeOS's PC-SAFT on reflux's parameters, β to 2.9e-10; its PR (its own
//   Ωa and Ωb) to 2.7e-5. Its dew and bubble lines stop short of the
//   critical point, so its cricondentherm is reflux's to 1e-3 K (a sample
//   of 100 points, not located) and its cricondenbar 1 MPa low;
// - teqp's ln φ is reflux's ∂F/∂nᵢ − ln Z to 8.9e-16, on both models;
// - DWSIM on its own constants and kᵢⱼ: PR's β to 3.5e-5 (its rounded Ω),
//   LKP's to 3.4e-3, PC-SAFT's to 6.2e-3 (M12 step 16); its PC-SAFT has no
//   envelope (it can't give P from T and V).
fn test_the_others_solved_the_same_problems() {
	f := benchmarks.load_m12()!
	assert benchmarks.m12_beta_gap(f, f.feos, 'PC-SAFT') <= 1e-9
	assert benchmarks.m12_beta_gap(f, f.feos, 'PR') <= 5e-5
	for model in ['PR', 'PC-SAFT'] {
		gap := benchmarks.m12_cricondentherm_gap(f, f.feos, model)
		assert math.abs(gap) <= 0.02, '${model} ${gap}'
		r := benchmarks.m12_case(f.reflux_before, model, 'residual').answers
		z := 5e6 * r[0] / (thermo.r_gas * 250.0)
		t := benchmarks.m12_case(f.teqp, model, 'ln_phi')
		assert t.us.len == 20 && t.answers.len == gas.len
		for i, v in t.answers {
			assert math.abs(v - (r[4 + i] - math.log(z))) <= 1e-14, '${model} ${i}'
		}
	}
	assert benchmarks.m12_beta_gap(f, f.dwsim, 'PR') <= 1e-4
	assert benchmarks.m12_beta_gap(f, f.dwsim, 'LKP') <= 1e-2
	assert benchmarks.m12_beta_gap(f, f.dwsim, 'PC-SAFT') <= 1e-2
	assert benchmarks.m12_case(f.dwsim, 'PC-SAFT', 'envelope').error.contains('not implemented')
	for c in f.feos {
		assert c.error == '', '${c.model} ${c.kind}'
	}
}

// Criterion 12's target: each model's PT flash faster than DWSIM's own
// package.
fn test_each_flash_is_faster_than_dwsims() {
	f := benchmarks.load_m12()!
	for model in benchmarks.m12_gas_models {
		r := benchmarks.m12_reflux_us(f, model, 'pt')
		d := benchmarks.m12_us(f.dwsim, model, 'pt')
		assert r < d, '${model}: ${r} µs against ${d}'
	}
}

fn test_the_committed_report_has_the_m12_section() {
	f := benchmarks.load_m12()!
	text := os.read_file(benchmarks.report_path)!
	assert text.contains(benchmarks.m12_section(f))
}

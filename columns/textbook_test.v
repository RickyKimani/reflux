// The textbooks' worked columns (M7 step 13, criterion 5 as amended in step
// 0): each set up as its book does, solved on reflux's own models, its
// printed answers against reflux's, each deviation a number that can't grow.
// The books are the owner's (Seader, Henley and Roper, 3rd edition; Wankat,
// 3rd edition), kept out of the repository: only the numbers held here.
//
// The books' answers come from other programs and models (Seader's 10.2 from
// Wang and Henke's method on hydrocarbon correlations, 10.9 from CHEMCAD's
// SRK, 11.4 from CHEMCAD's UNIFAC, 11.6 from Aspen Plus; Wankat's 4-3 a
// McCabe–Thiele diagram on measured equilibrium data), so the deviations are
// those models' and data's.
import columns
import components
import flash
import math
import thermo

const lbmol_h = 0.45359237 / 3.6 // mol/s
const psia = 6894.757293168

fn deg_f(t f64) f64 {
	return (t - 32.0) / 1.8 + 273.15
}

fn feed_at(fl thermo.Fluid, stage int, t f64, p f64, flows []f64) !columns.Feed {
	mut total := 0.0
	for f in flows {
		total += f
	}
	r := flash.pt(fl.model, t, p, flows.map(it / total))!
	mut h := 0.0
	for ph in r.phases {
		h += ph.fraction * total * fl.props(ph.state).h
	}
	return columns.Feed{
		name:  'feed'
		stage: stage
		flows: flows
		h:     h
		p:     p
	}
}

fn bubble_feed(fl thermo.Fluid, stage int, p f64, flows []f64) !columns.Feed {
	mut total := 0.0
	for f in flows {
		total += f
	}
	r := flash.pvf(fl.model, p, 0.0, flows.map(it / total))!
	mut h := 0.0
	for ph in r.phases {
		h += ph.fraction * total * fl.props(ph.state).h
	}
	return columns.Feed{
		name:  'feed'
		stage: stage
		flows: flows
		h:     h
		p:     p
	}
}

fn liquid_total(col columns.Column, sol columns.Solution, j int) f64 {
	mut s := 0.0
	for k in 0 .. col.c {
		s += sol.x[col.l_at(j, k)]
	}
	return s
}

fn product(sol columns.Solution, name string) columns.Product {
	return sol.products.filter(it.name == name)[0]
}

// Seader's Example 10.9 (Figure 10.7): propane, n-butane and n-pentane, a
// total condenser, five stages at 100 psia, a saturated liquid on stage 3,
// L1/U1 = 2 and 50 lbmol/h of bottoms, on SRK (CHEMCAD's TOWR). It prints
// each stage's T and L and the bottoms.
fn test_seader_10_9() {
	db := components.load_default()!
	fl := db.fluid(.srk, ['propane', 'n-butane', 'n-pentane'])!
	p := 100.0 * psia
	f := 100.0 * lbmol_h
	col := columns.new_column(fl, columns.Config{
		stages:    5
		condenser: .total
		reboiler:  .partial
		feeds:     [bubble_feed(fl, 3, p, [0.3 * f, 0.3 * f, 0.4 * f])!]
		pressure:  columns.Pressure{
			top: p
		}
		specs:     ['reflux_ratio = 2', 'bottoms.F = ${50.0 * lbmol_h} mol/s']
	})!
	sol := col.solve()!
	t_book := [83.67, 119.54, 147.95, 172.43, 192.43]
	l_book := [100.0, 89.87, 188.96, 190.56, 50.0]
	b_book := [0.955, 12.363, 36.683]
	mut dt := 0.0
	mut dl := 0.0
	for j in 0 .. 5 {
		dt = math.max(dt, math.abs(sol.x[col.t_at(j)] - deg_f(t_book[j])))
		dl = math.max(dl, math.abs(liquid_total(col, sol, j) / lbmol_h - l_book[j]) / 100.0)
	}
	b := product(sol, 'bottoms')
	mut db_ := 0.0
	for k in 0 .. 3 {
		db_ = math.max(db_, math.abs(b.flows[k] / lbmol_h - b_book[k]) / 50.0)
	}
	println('Seader 10.9: T ${dt:.3f} K, L ${dl:.2e} of the feed, bottoms ${db_:.2e} of them')
	// Measured: the top stage 0.23 K below the book's, the middle ones up to
	// 3.01 K, the flows to 1.3e-2 of the feed, the bottoms to 5.9e-4.
	assert dt <= 3.1 && dl <= 1.4e-2 && db_ <= 6.5e-4
}

// Seader's Example 10.2 (Figure 10.9): a hydrocarbon vapour of 800 lbmol/h
// at 105 °F onto stage 7 of 13, 400 psia, a partial condenser giving 530
// lbmol/h of vapour, 1,000 lbmol/h of reflux; Wang and Henke's method on
// correlations for hydrocarbons. reflux on PR. It prints the products,
// adjusted, and the duties.
fn test_seader_10_2() {
	db := components.load_default()!
	fl := db.fluid(.pr, ['methane', 'ethane', 'propane', 'n-butane', 'n-pentane'])!
	p := 400.0 * psia
	flows := [160.0, 370.0, 240.0, 25.0, 5.0].map(it * lbmol_h)
	col := columns.new_column(fl, columns.Config{
		stages:    13
		condenser: .partial
		reboiler:  .partial
		feeds:     [feed_at(fl, 7, deg_f(105.0), p, flows)!]
		pressure:  columns.Pressure{
			top: p
		}
		specs:     ['reflux_ratio = ${1000.0 / 530.0}', 'vapour.F = ${530.0 * lbmol_h} mol/s']
	})!
	sol := col.solve()!
	v := product(sol, 'vapour')
	b := product(sol, 'bottoms')
	d_book := [160.0, 365.39, 4.61, 0.0, 0.0]
	mut dd := 0.0
	for k in 0 .. 5 {
		dd = math.max(dd, math.abs(v.flows[k] / lbmol_h - d_book[k]) / 800.0)
	}
	btu_h := 1055.05585262 / 3600.0
	dqc := math.abs(-sol.checked.condenser_duty / btu_h - 4.948e6) / 4.948e6
	dqr := math.abs(sol.checked.reboiler_duty / btu_h - 3.199e6) / 3.199e6
	println('Seader 10.2: distillate T ${v.t - deg_f(14.4):+.2f} K, bottoms T ${b.t - deg_f(161.6):+.2f} K, distillate flows ${dd:.2e} of the feed, Qc ${dqc:.3f}, Qr ${dqr:.3f}')
	// Measured: the products' T 3.14 and 1.14 K above the book's, its
	// distillate's flows 1.47e-2 of the feed, the duties 10.7% and 8.0% off:
	// PR against the book's hydrocarbon correlations.
	assert math.abs(v.t - deg_f(14.4)) <= 3.3 && math.abs(b.t - deg_f(161.6)) <= 1.3
	assert dd <= 1.6e-2 && dqc <= 0.115 && dqr <= 0.085
}

// Seader's Example 11.4, column 1 (Table 11.3): acetone 12, chloroform 12,
// benzene 76 mol/s at the bubble point onto stage 30 of 65, R = 10, 1 atm,
// UNIFAC (CHEMCAD). It prints the products and the duties.
fn test_seader_11_4() {
	db := components.load_default()!
	fl := db.gamma_phi(['acetone', 'chloroform', 'benzene'], liquid: .unifac)!.fluid
	p := 101325.0
	d_book := [11.9948, 0.1046, 0.0207]
	mut d := 0.0
	for x in d_book {
		d += x
	}
	col := columns.new_column(fl, columns.Config{
		stages:    65
		condenser: .total
		reboiler:  .partial
		feeds:     [bubble_feed(fl, 30, p, [12.0, 12.0, 76.0])!]
		pressure:  columns.Pressure{
			top: p
		}
		specs:     ['reflux_ratio = 10', 'distillate.F = ${d} mol/s']
	})!
	sol := col.solve()!
	dist := product(sol, 'distillate')
	mut dd := 0.0
	for k in 0 .. 3 {
		dd = math.max(dd, math.abs(dist.flows[k] - d_book[k]))
	}
	// Table 11.3 labels its duties kcal/h, but R = 10 on 12.12 mol/s of
	// acetone condenses about 4 MW, and 950,000 kcal/h is 1.1 MW: they're
	// cal/s (950,000 cal/s is 3.97 MW), a slip of the table's.
	cal_s := 4.184
	dqc := math.abs(-sol.checked.condenser_duty / cal_s - 950000.0) / 950000.0
	dqr := math.abs(sol.checked.reboiler_duty / cal_s - 958400.0) / 958400.0
	println('Seader 11.4: distillate flows ${dd:.2e} mol/s, purity ${dist.flows[0] / d:.5f} (0.98966), Qc ${dqc:.3f}, Qr ${dqr:.3f}')
	// Measured: the distillate's flows 2.24e-2 mol/s from the book's, its
	// purity 0.98986 against 0.98966; the duties below.
	assert dd <= 2.4e-2 && math.abs(dist.flows[0] / d - 0.98966) <= 3e-4
	assert dqc <= 0.04 && dqr <= 0.04
}

// Seader's Example 11.6, Case 3 (Table 11.4): 75 benzene and 25 cyclohexane
// with 100 kmol/h of acetone at the bubble point onto stage 19 of 38, R = 4,
// B = 75 kmol/h, 1 atm (Aspen Plus). It prints the bottoms' benzene,
// 99.781%. reflux on UNIFAC.
fn test_seader_11_6() {
	db := components.load_default()!
	fl := db.gamma_phi(['benzene', 'cyclohexane', 'acetone'], liquid: .unifac)!.fluid
	kmol_h := 1.0 / 3.6
	col := columns.new_column(fl, columns.Config{
		stages:    38
		condenser: .total
		reboiler:  .partial
		feeds:     [bubble_feed(fl, 19, 101325.0, [75.0 * kmol_h, 25.0 * kmol_h, 100.0 * kmol_h])!]
		pressure:  columns.Pressure{
			top: 101325.0
		}
		specs:     ['reflux_ratio = 4', 'bottoms.F = ${75.0 * kmol_h} mol/s']
	})!
	sol := col.solve()!
	b := product(sol, 'bottoms')
	mut bt := 0.0
	for x in b.flows {
		bt += x
	}
	println('Seader 11.6: bottoms benzene ${100.0 * b.flows[0] / bt:.3f}% (99.781%)')
	// Measured 99.668%, 0.113 points below Aspen Plus's.
	assert math.abs(100.0 * b.flows[0] / bt - 99.781) <= 0.12
}

// Wankat's Example 4-3: ethanol–water at 1 atm, 20% ethanol at 80 °F,
// x_D = 0.80, x_B = 0.02, R = 5/3; its McCabe–Thiele diagram steps off 12
// stages and a partial reboiler, the feed second above the reboiler. reflux
// on NRTL, that column with D from the balance: x_D against 0.80.
fn test_wankat_4_3() {
	db := components.load_default()!
	fl := db.gamma_phi(['ethanol', 'water'], liquid: .nrtl)!.fluid
	f := 1000.0 / 3.6
	d := f * (0.2 - 0.02) / (0.8 - 0.02)
	col := columns.new_column(fl, columns.Config{
		stages:    14
		condenser: .total
		reboiler:  .partial
		feeds:     [feed_at(fl, 12, deg_f(80.0), 101325.0, [0.2 * f, 0.8 * f])!]
		pressure:  columns.Pressure{
			top: 101325.0
		}
		specs:     ['reflux_ratio = ${5.0 / 3.0}', 'distillate.F = ${d} mol/s']
	})!
	sol := col.solve()!
	dist := product(sol, 'distillate')
	println('Wankat 4-3: x_D ${dist.flows[0] / d:.4f} (0.80)')
	// Measured 0.7954: NRTL's ethanol–water against the measured data the
	// diagram is drawn on, and its energy balances against CMO.
	assert math.abs(dist.flows[0] / d - 0.80) <= 0.005
}

module components

import math
import os
import x.json2
import activity
import eos
import flash
import mixing
import thermo

// M12 step 12: the parameter files against the fixtures of steps 1 to 7,
// whose numbers were typed or copied from the same sources independently
// (tools/gen_m12_cpa.py, gen_m12_pcsaft.py, gen_m12_lkp.py,
// gen_m12_psrk.py), and the fluids built from them.

struct PsFixComp {
	name   string
	m      f64
	sigma  f64
	eps    f64
	na     int
	nb     int
	nc     int
	eps_ab f64
	kappa  f64
}

struct PsFixPair {
	i int
	j int
	k string
}

struct PsFixState {
	t    f64 @[json: 'T']
	v    f64 @[json: 'V']
	n    []f64
	f    f64
	f_t  f64
	f_v  f64
	f_n  []f64
	f_tt f64
	f_tv f64
	f_vv f64
	f_tn []f64
	f_vn []f64
	f_nn []f64
}

struct PsFixCase {
	name   string
	comps  []PsFixComp
	kij    []PsFixPair
	states []PsFixState
}

struct PsFixture {
	cases []PsFixCase
}

struct CpFixComp {
	name string
	tc   f64
	a0   f64
	b    f64
	c1   f64
	eps  f64
	beta f64
	na   int
	nb   int
	nc   int
}

struct CpFixState {
	t    f64 @[json: 'T']
	v    f64 @[json: 'V']
	n    []f64
	f    f64
	f_t  f64
	f_v  f64
	f_n  []f64
	f_tt f64
	f_vv f64
	f_nn []f64
}

struct CpFixCase {
	name   string
	comps  []CpFixComp
	kij    []PsFixPair
	rule   string
	states []CpFixState
}

struct CpFixture {
	cases []CpFixCase
}

struct LkFixPair {
	a string
	b string
	k string
}

struct LkFixMixture {
	mixture   string
	compounds []string
	kij       []LkFixPair
}

struct LkFixture {
	mixtures []LkFixMixture
}

struct PrSub {
	id   int
	name string
	main int
	r    f64
	q    f64
}

struct PrMain {
	id   int
	name string
}

struct PrTable {
	subgroups    []PrSub
	mains        []PrMain
	interactions [][]f64
}

struct PrPure {
	name   string
	groups [][]int
}

struct PrStateComp {
	name string
}

struct PrState {
	comps    []PrStateComp
	x        []f64
	t        f64 @[json: 'T']
	ln_gamma []f64
}

struct PrFixture {
	table  PrTable
	pure   []PrPure
	states []PrState
}

fn eos_test_db() !Database {
	return open(data_root(), [])!
}

fn fixture[T](name string) !T {
	return json2.decode[T](os.read_file(os.join_path(@VMODROOT, 'testdata', name))!)!
}

// The fixtures' names that aren't reflux's names for the same compound.
fn reflux_name(name string) string {
	return match name {
		'decane' { 'n-decane' }
		'butane' { 'n-butane' }
		'MEG' { 'ethylene glycol' }
		else { name }
	}
}

// Every compound of step 4's fixture (FeOS's records, copied into it by
// tools/gen_m12_pcsaft.py) is the parameter file's to the bit, sites and
// all, and every kᵢⱼ the fixture takes from Gross and Sadowski's Table 2 is
// the file's text.
fn test_pcsaft_file_is_the_fixtures() {
	db := eos_test_db()!
	file := read_pcsaft(parameters_file(db.root, 'pcsaft.toml'))!
	f := fixture[PsFixture]('m12_pcsaft.json')!
	mut checked := 0
	for c in f.cases {
		for x in c.comps {
			r := db.find(reflux_name(x.name))!
			rec := pcsaft_record(file, r)!
			assert rec.m == x.m && rec.sigma == x.sigma && rec.epsilon_k == x.eps, '${x.name}: ${rec}'
			assert rec.epsilon_k_ab == x.eps_ab && rec.kappa_ab == x.kappa, '${x.name}: ${rec}'
			assert rec.na == f64(x.na) && rec.nb == f64(x.nb) && x.nc == 0, '${x.name}: ${rec}'
			checked++
		}
		if c.name in ['methanol-cyclohexane', 'water-1-pentanol'] {
			p := c.kij[0]
			a := db.find(reflux_name(c.comps[p.i].name))!
			b := db.find(reflux_name(c.comps[p.j].name))!
			fp := file_pair(file.pairs, a.ids.cas, b.ids.cas) or {
				assert false, '${c.name}: no pair in the file'
				return
			}
			assert fp.k == p.k && fp.source == 'Gross and Sadowski 2002, Table 2'
		}
	}
	assert checked == 26
	// D7 as amended: Gross and Sadowski's first, then Esper's without a
	// dipole; the dipolar refused (step 0's counts, step 4's 356).
	assert file.compounds.len == 356
	assert file.compounds.filter(it.source.starts_with('Gross')).len == 90
	assert file.refused.len == 143
	assert file.refused.all(it.why.contains('no polar term'))
	assert file.compounds.filter(it.fit != none).all(it.source == 'Esper et al. 2023')
}

// Step 3's fixture typed Part 1's Table 4 and A2 for itself
// (tools/gen_m12_cpa.py, β and b as the printed number times 1e-3 in
// doubles, a₀ and ε/R in mpmath at 40 digits); the file is the paper's
// printed text with its units, converted here in doubles, β read as the
// decimal 16.1e-3. c₁ and Tc are the same doubles; the rest a rounding or
// two apart, within 2 ulps (2.3e-16 relative).
fn test_cpa_file_is_the_fixtures() {
	db := eos_test_db()!
	file := read_cpa(parameters_file(db.root, 'cpa.toml'))!
	f := fixture[CpFixture]('m12_cpa.json')!
	mut checked := map[string]bool{}
	mut worst := 0.0
	for c in f.cases {
		for x in c.comps {
			if x.name.contains('3B') || x.name.contains('illustrative') || x.name in checked {
				continue
			}
			r := db.find(reflux_name(x.name))!
			rec := cpa_record(file, r)!
			assert rec.t_alpha == x.tc && rec.c1 == x.c1, '${x.name}: ${rec}'
			sites := cpa_scheme(rec.scheme)
			assert sites.na == x.na && sites.nb == x.nb && sites.nc == x.nc, '${x.name}: ${rec.scheme}'
			for pair in [[rec.a0, x.a0], [rec.b, x.b], [rec.eps, x.eps], [rec.beta, x.beta]] {
				if pair[1] == 0.0 {
					assert pair[0] == 0.0, '${x.name}: ${pair}'
					continue
				}
				d := math.abs(pair[0] - pair[1]) / math.abs(pair[1])
				assert d <= 2.3e-16, '${x.name}: ${pair}'
				worst = math.max(worst, d)
			}
			checked[x.name] = true
		}
	}
	assert checked.len == 6
	assert file.compounds.len == 35
	println('CPA file against the fixture: ${checked.len} compounds, worst ${worst}')
}

// Step 3's water–methanol case (CR-1, kᵢⱼ −0.09, Part 2's Table 2's 2B
// value) through Database.cpa with the rule given: F and its derivatives
// are mpmath's at every state, within 1e-12 of their family's size, as
// cpa_test holds the model itself (criterion 3).
fn test_cpa_from_the_database() {
	db := eos_test_db()!
	f := fixture[CpFixture]('m12_cpa.json')!
	c := f.cases.filter(it.name == 'water-methanol CR-1, kij')[0]
	s := db.cpa(['water', 'methanol'], rule: .cr1)!
	m := s.fluid.helmholtz()!
	assert s.pairs.len == 1 && s.pairs[0].k == '-0.09'
	assert s.pairs[0].source.contains('Part 2, Table 2')
	for st in c.states {
		r := m.residual2(st.t, st.v, st.n)
		for pair in [[[r.f], [st.f]], [[r.f_t], [st.f_t]], [[r.f_v], [st.f_v]], [r.f_n, st.f_n],
			[[r.f_tt], [st.f_tt]], [[r.f_vv], [st.f_vv]], [r.f_nn, st.f_nn]] {
			mut scale := 0.0
			for v in pair[1] {
				scale = math.max(scale, math.abs(v))
			}
			for k in 0 .. pair[1].len {
				assert math.abs(pair[0][k] - pair[1][k]) <= 1e-12 * scale, '${pair}'
			}
		}
	}
	// By default the rule is the pair's own, Elliott's.
	e := db.cpa(['water', 'methanol'])!
	assert e.notes.any(it.contains("Elliott's"))
	// Pairs fitted with different rules need the caller's.
	if _ := db.cpa(['water', 'methanol', '1-butanol']) {
		assert false, 'two rules taken without a word'
	} else {
		assert err.msg().contains('different combining rules')
	}
	assert db.cpa(['water', 'methanol', '1-butanol'], rule: .ecr)!.pairs.len == 2
	if _ := db.cpa(['water', 'acetone']) {
		assert false, 'acetone has no CPA parameters'
	} else {
		assert err.msg().contains('no CPA parameters for Acetone')
	}
}

// Step 1's mixtures take Plöcker's Table I: each constant kᵢⱼ is the file's
// text, the same digits (Table I's, typed twice).
fn test_lkp_file_is_the_fixtures() {
	db := eos_test_db()!
	file := read_lkp(parameters_file(db.root, 'lkp.toml'))!
	f := fixture[LkFixture]('m12_lkp.json')!
	mut n := 0
	for m in f.mixtures {
		for p in m.kij {
			if p.k.contains('T') {
				continue
			}
			a := db.find(p.a)!
			b := db.find(p.b)!
			fp := file_pair(file.pairs, a.ids.cas, b.ids.cas) or {
				assert false, '${p.a}–${p.b}: not in the file'
				return
			}
			assert fp.k == p.k, '${p.a}–${p.b}: ${fp.k} against ${p.k}'
			n++
		}
	}
	assert n == 36
	assert file.pairs.len == 142
	s := db.lkp(['methane', 'ethane', 'propane', 'n-butane'])!
	assert s.pairs.len == 6 && s.pairs.all(it.source == 'Plöcker, Knapp and Prausnitz 1978, Table I')
	g := s.fluid
	r := flash.pt(g.model, 250.0, 2e6, [0.85, 0.08, 0.05, 0.02])!
	// A dew-side split, 1% liquid: the flash verifies it itself.
	assert r.phases.len == 2 && r.phases[0].label == .vapor
	assert math.abs(r.phases[0].fraction + r.phases[1].fraction - 1.0) <= 1e-15
}

// PSRK's table in the file is step 7's fixture's, entry for entry, and each
// compound of Holderbaum and Gmehling's Table 1 gets the fixture's groups
// (thermo's numbers) from its component file's (ChemSep's), mapped.
fn test_psrk_file_is_the_fixtures() {
	db := eos_test_db()!
	file := read_psrk(parameters_file(db.root, 'psrk.toml'))!
	f := fixture[PrFixture]('m12_psrk_table.json')!
	t := file.table
	assert t.variant == .psrk
	assert t.subgroups.len == f.table.subgroups.len && t.mains.len == f.table.mains.len
	for s in f.table.subgroups {
		g := t.subgroups[s.id] or {
			assert false, 'subgroup ${s.id}'
			return
		}
		assert g.name == s.name && g.main == s.main && g.r == s.r && g.q == s.q
	}
	for m in f.table.mains {
		assert t.mains[m.id] == m.name
	}
	assert t.interactions.len == f.table.interactions.len
	for row in f.table.interactions {
		ia := t.interactions[activity.interaction_key(int(row[0]), int(row[1]))] or {
			assert false, 'interaction ${row}'
			return
		}
		assert ia.a == row[2] && ia.b == row[3] && ia.c == row[4]
	}
	for p in f.pure {
		r := db.find(p.name)!
		got := file.psrk_groups(r)!
		mut want := map[int]int{}
		for g in p.groups {
			want[g[0]] = g[1]
		}
		assert got == want, '${p.name}: ${got} against ${want}'
	}
	// ChemSep's own numbers are its: its 9, C=C, is PSRK's 70; its 19,
	// CH3CO, PSRK's 18; its extension's 121, CH2OCH2, PSRK's 139.
	assert file.from_unifac[9] == 70 && file.from_unifac[19] == 18 && file.from_unifac[121] == 139
	assert 120 !in file.from_unifac && 120 in file.no_psrk
}

// The fluids from the database flash; and what they can't have is refused
// with why.
fn test_database_models() {
	db := eos_test_db()!
	s := db.pcsaft(['methanol', 'cyclohexane'])!
	assert s.pairs.len == 1 && s.pairs[0].k == '0.051'
	assert s.sources == ['Gross and Sadowski 2002, Table 1', 'Gross and Sadowski 2001, Table 2']
	r := flash.pt(s.fluid.model, 330.0, 1e5, [0.5, 0.5])!
	assert r.phases.len >= 1
	file := read_pcsaft(parameters_file(db.root, 'pcsaft.toml'))!
	if _ := db.pcsaft(['methane', file.refused[0].cas]) {
		assert false, 'a dipolar compound taken'
	} else {
		assert err.msg().contains('no polar term')
	}
	// Esper's acceptor-only sites bond only through a given pair (D7).
	o := db.pcsaft(['methanol', 'octanal'],
		pairs: [
			EosPair{
				a:    'methanol'
				b:    'octanal'
				eps:  '1500 K'
				beta: '0.01'
			},
		]
	)!
	assert o.parameters[1].contains('acceptor sites (bonding only by a pair)')
	assert o.pairs[0].source == 'given'
	p := db.psrk(['carbon dioxide', 'n-hexane'])!
	assert p.parameters[0].starts_with('Mathias–Copeman')
	pr := flash.pt(p.fluid.model, 313.0, 1e6, [0.5, 0.5])!
	assert pr.phases.len == 2
	h := db.ge_cubic(.srk, .mhv2, ['acetone', 'water'], liquid: .nrtl)!
	assert h.equation == 'SRK with MHV2'
	hr := flash.pt(h.fluid.model, 340.0, 101325.0, [0.5, 0.5])!
	assert hr.phases.len >= 1
	if _ := db.ge_cubic(.srk, .psrk, ['acetone', 'water']) {
		assert false
	} else {
		assert err.msg().contains('Database.psrk')
	}
	if _ := db.ge_cubic(.pr, .mhv1, ['acetone', 'water'],
		ws: [EosPair{
			a: 'acetone'
			b: 'water'
			k: '0.1'
		}]
	) {
		assert false
	} else {
		assert err.msg().contains("Wong–Sandler's")
	}
}

fn worst_of(ours []f64, theirs []f64) f64 {
	mut scale := 0.0
	for v in theirs {
		scale = math.max(scale, math.abs(v))
	}
	mut w := 0.0
	for k in 0 .. theirs.len {
		w = math.max(w, math.abs(ours[k] - theirs[k]) / scale)
	}
	return w
}

// Database.pcsaft's models are step 4's: F and every derivative at the
// fixture's states of methanol–cyclohexane and water–1-pentanol, each pair's
// kᵢⱼ from the file (Gross and Sadowski's Table 2), within 1e-12 of each
// family's size, as eos/pcsaft_test.v holds the model to mpmath (measured
// 6.0e-14 there).
fn test_pcsaft_model_is_the_fixtures() {
	db := eos_test_db()!
	f := fixture[PsFixture]('m12_pcsaft.json')!
	mut worst := 0.0
	mut n := 0
	for c in f.cases {
		if c.name !in ['methanol-cyclohexane', 'water-1-pentanol'] {
			continue
		}
		s := db.pcsaft(c.comps.map(reflux_name(it.name)))!
		m := s.fluid.helmholtz()!
		for st in c.states {
			r := m.residual2(st.t, st.v, st.n)
			for pair in [[[r.f], [st.f]], [[r.f_t], [st.f_t]], [[r.f_v], [st.f_v]], [r.f_n, st.f_n],
				[[r.f_tt], [st.f_tt]], [[r.f_tv], [st.f_tv]], [[r.f_vv], [st.f_vv]], [r.f_tn, st.f_tn],
				[r.f_vn, st.f_vn], [r.f_nn, st.f_nn]] {
				d := worst_of(pair[0], pair[1])
				assert d <= 1e-12, '${c.name} at ${st.t} K: ${pair}'
				worst = math.max(worst, d)
			}
			n++
		}
	}
	assert n == 4
	println('PC-SAFT from the database against the fixture: ${n} states, worst ${worst}')
}

// Database.lkp puts each of the file's kᵢⱼ on its pair: its fluid is the
// one built here from the same component records with step 1's kᵢⱼ, by
// name, to the bit, at the fixture's natural-gas state.
fn test_lkp_pairs_by_name() {
	db := eos_test_db()!
	f := fixture[LkFixture]('m12_lkp.json')!
	m := f.mixtures.filter(it.mixture == 'natural gas')[0]
	names := ['methane', 'ethane', 'propane', 'n-butane']
	mut comps := []thermo.Component{}
	for name in names {
		comps << db.find(name)!.component()!
	}
	mut pairs := []eos.LkpPair{}
	for p in m.kij {
		pairs << eos.LkpPair{names.index(p.a), names.index(p.b), eos.constant(p.k.f64())}
	}
	want := &eos.Lkp{
		...eos.lkp(comps, pairs)!
	}
	got := db.lkp(names)!.fluid.model
	z := [0.85, 0.08, 0.05, 0.02]
	for t in [200.0, 250.0, 300.0] {
		a := got.phase(t, 2e6, z, .stable)!
		b := want.phase(t, 2e6, z, .stable)!
		assert a.v == b.v && a.ln_phi == b.ln_phi, 'at ${t} K'
	}
}

// Database.psrk is D11's model: SRK, each compound's Mathias–Copeman
// constants from its file, MHV1 with q₁ = −0.64663, and UNIFAC on PSRK's
// table whose ln γ and its T-derivative are thermo's at each of step 7's
// states (to 1e-10, as mixing's test holds the table itself).
fn test_psrk_model() {
	db := eos_test_db()!
	f := fixture[PrFixture]('m12_psrk_table.json')!
	for st in f.states {
		names := st.comps.map(it.name)
		s := db.psrk(names)!
		m := s.fluid.helmholtz()!
		if m is mixing.GeCubic {
			assert m.rule == .psrk && m.kind == .srk && m.q1 == mixing.psrk_a1
			for i, name in names {
				r := db.find(name)!
				if c1 := r.parameters.mathias_copeman_c1 {
					a := m.alphas[i]
					assert a is thermo.MathiasCopeman, name
					mc := a as thermo.MathiasCopeman
					assert mc.c1 == c1 && mc.c2 == r.parameters.mathias_copeman_c2 or { 0 }
						&& mc.c3 == r.parameters.mathias_copeman_c3 or { 0 }, name
				}
			}
			mut w := m.ge.work()
			activity.eval(m.ge, st.t, st.x, .t, mut w)!
			assert worst_of(w.ln_gamma, st.ln_gamma) <= 1e-10, '${names}: ${w.ln_gamma} against ${st.ln_gamma}'
		} else {
			assert false, '${names}: not a GeCubic'
		}
	}
}

// A parameter file written for one refusal (step 12's planted mistakes:
// each check a real file never trips), in its own folder of the temp dir.
fn bad_parameter_file(name string, text string) string {
	dir := os.join_path(os.temp_dir(), 'reflux_eos_test_${os.getpid()}')
	os.mkdir_all(dir) or { panic(err) }
	path := os.join_path(dir, name)
	os.write_file(path, text) or { panic(err) }
	return path
}

fn cpa_compound(tc string, scheme string) string {
	return 'format = 1
[[compounds]]
cas = "64-17-5"
name = "Ethanol"
source = "s"
source_name = "s"
scheme = "${scheme}"
tc = "${tc}"
b = "0.0491 L/mol"
a0 = "8.68 bar*L^2/mol^2"
c1 = 0.7369
epsilon = "21336 J/mol"
beta = "0.008"
'
}

fn test_cpa_file_refusals() {
	good := read_cpa(bad_parameter_file('cpa_good.toml', cpa_compound('513.92 K', '2B'))) or {
		panic(err)
	}
	assert good.compounds.len == 1
	assert good.compounds[0].tc == 513.92
	for tc, why in {
		'240.77 degC': 'is not a unit of'
		'1e999 K':     'not'
		'inf K':       'not'
		'513.92':      'has no unit'
		'513.92 bar':  'is not a unit of'
	} {
		read_cpa(bad_parameter_file('cpa_tc.toml', cpa_compound(tc, '2B'))) or {
			assert err.msg().contains(why), '${tc}: ${err.msg()}'
			continue
		}
		assert false, 'Tc ${tc} read'
	}
	read_cpa(bad_parameter_file('cpa_scheme.toml', cpa_compound('513.92 K', '5X'))) or {
		assert err.msg().contains('scheme `5X`')
		return
	}
	assert false, 'scheme 5X read'
}

const psrk_head = 'format = 1
summary = "s"
[[subgroups]]
id = 1
name = "CH3"
main = 1
r = 0.9011
q = 0.848
[[subgroups]]
id = 2
name = "CH2"
main = 1
r = 0.6744
q = 0.54
[[mains]]
id = 1
name = "CH2"
'

fn test_psrk_file_refusals() {
	ia := '[[interactions]]\nm = 1\nn = 1\na = 0.0\nb = 0.0\nc = 0.0\n'
	read_psrk(bad_parameter_file('psrk_good.toml', psrk_head + ia)) or { panic(err) }
	read_psrk(bad_parameter_file('psrk_twice.toml', psrk_head + ia + ia)) or {
		assert err.msg().contains('listed twice')
		return
	}
	assert false, 'an interaction listed twice read'
}

fn test_psrk_file_refuses_a_missing_main() {
	text := psrk_head.replace('main = 1\nr = 0.6744', 'main = 9\nr = 0.6744')
	read_psrk(bad_parameter_file('psrk_main.toml', text)) or {
		assert err.msg().contains('main group 9')
		return
	}
	assert false, 'a subgroup of a missing main group read'
}

// Two UNIFAC subgroups that are one PSRK subgroup are counted together: no
// pair in psrk.toml does it, so the file is made by hand.
fn test_psrk_groups_add_up() {
	f := PsrkFile{
		file:        'by hand'
		from_unifac: {
			1: 5
			2: 5
			3: 6
		}
	}
	r := Record{
		name:   'by hand'
		groups: Groups{
			unifac_vle: {
				1: 2
				2: 3
				3: 1
			}
		}
	}
	g := f.psrk_groups(r) or { panic(err) }
	assert g == {
		5: 5
		6: 1
	}
}

fn test_eos_pairs_refused() {
	db := eos_test_db() or { panic(err) }
	names := ['methane', 'ethane']
	for why, pairs in {
		'self':  [EosPair{
			a: 'methane'
			b: 'methane'
			k: '1'
		}]
		'twice': [EosPair{
			a: 'methane'
			b: 'ethane'
			k: '1'
		}, EosPair{
			a: 'ethane'
			b: 'methane'
			k: '1.1'
		}]
		'assoc': [EosPair{
			a:   'methane'
			b:   'ethane'
			eps: '100 K'
		}]
	} {
		db.lkp(names, pairs: pairs) or {
			assert err.msg().contains(match why {
				'self' { 'with itself' }
				'twice' { 'given twice' }
				else { 'LKP has no association' }
			}), err.msg()
			continue
		}
		assert false, '${why} pair taken'
	}
}

// Plöcker's pair is the same pair whichever compound the file names first.
fn test_lkp_pair_either_way() {
	db := eos_test_db() or { panic(err) }
	ab := db.lkp(['methane', 'ethane']) or { panic(err) }
	ba := db.lkp(['ethane', 'methane']) or { panic(err) }
	assert ab.pairs.len == 1 && ba.pairs.len == 1
	assert ab.pairs[0].k == ba.pairs[0].k && ba.pairs[0].source == ab.pairs[0].source
	assert ab.pairs[0].source != 'given'
}

fn test_pcsaft_refusal_names_the_model() {
	db := eos_test_db() or { panic(err) }
	db.pcsaft(['benzaldehyde', 'n-hexane']) or {
		assert err.msg().starts_with('PC-SAFT refuses Benzaldehyde: '), err.msg()
		assert err.msg().contains('dipole')
		return
	}
	assert false, 'benzaldehyde taken'
}

fn test_cross_association_needs_both() {
	db := eos_test_db() or { panic(err) }
	for p in [EosPair{
		a:   'water'
		b:   'methanol'
		eps: '2500 K'
	}, EosPair{
		a:    'water'
		b:    'methanol'
		beta: '0.03'
	}] {
		db.cpa(['water', 'methanol'], pairs: [p]) or {
			assert err.msg().contains('needs both'), err.msg()
			continue
		}
		assert false, 'a cross association of ε or β alone taken'
	}
}

// A compound with no Mathias–Copeman constants takes SRK's own α, Soave's.
fn test_psrk_without_mathias_copeman() {
	db := eos_test_db() or { panic(err) }
	mut keys := db.entries.keys()
	keys.sort()
	for cas in keys {
		r := db.find(cas) or { continue }
		if _ := r.parameters.mathias_copeman_c1 {
			continue
		}
		s := db.psrk([r.name]) or { continue }
		m := s.fluid.helmholtz() or { panic(err) }
		if m is mixing.GeCubic {
			a := m.alphas[0]
			want := thermo.CubicKind.srk.default_alpha(r.constants.omega or { panic('no ω') })
			assert a is thermo.Soave && want is thermo.Soave, r.name
			assert (a as thermo.Soave).m == (want as thermo.Soave).m, r.name
			assert s.notes.any(it.contains(r.name) && it.contains('Soave')), '${s.notes}'
			return
		}
		assert false, 'not a GeCubic'
	}
	assert false, 'every compound with PSRK groups has Mathias–Copeman constants'
}

fn test_ge_cubic_refuses_unifac_pairs() {
	db := eos_test_db() or { panic(err) }
	db.ge_cubic(.srk, .mhv1, ['acetone', 'water'],
		liquid: .unifac
		pairs:  [PairOverride{
			a:     'acetone'
			b:     'water'
			texts: ['1', '1']
		}]
	) or {
		assert err.msg().contains("UNIFAC's parameters are its groups'"), err.msg()
		return
	}
	assert false, "UNIFAC's pairs taken"
}

fn test_parameter_file_format_and_keys() {
	read_lkp(bad_parameter_file('lkp_good.toml', 'format = 1\n')) or { panic(err) }
	read_lkp(bad_parameter_file('lkp_format.toml', 'format = 2\n')) or {
		assert err.msg().contains('format 2; this reflux reads format 1'), err.msg()
		read_lkp(bad_parameter_file('lkp_key.toml', 'format = 1\nkij = 1\n')) or {
			assert err.msg().contains('unknown key `kij`'), err.msg()
			return
		}
		assert false, 'an unknown key read'
		return
	}
	assert false, 'format 2 read'
}

fn test_chemsep_unifac_loader_refuses_psrk() {
	load_unifac(os.join_path(data_root(), 'vendor', 'chemsep'), .psrk) or {
		assert err.msg().contains('data/parameters/psrk.toml'), err.msg()
		return
	}
	assert false, "PSRK read from ChemSep's tables"
}

fn test_parameter_pair_rule_refused() {
	text := cpa_compound('513.92 K', '2B') +
		'[[pairs]]\na = "64-17-5"\nb = "7732-18-5"\na_name = "Ethanol"\nb_name = "Water"\nk = "0"\nrule = "CR-2"\nsource = "s"\n'
	read_cpa(bad_parameter_file('cpa_rule.toml', text)) or {
		assert err.msg().contains('rule `CR-2`'), err.msg()
		return
	}
	assert false, 'rule CR-2 read'
}

fn test_pcsaft_sites_whole() {
	c := 'format = 1\nsummary = "s"\n[[compounds]]\ncas = "67-56-1"\nname = "Methanol"\nsource = "s"\nsource_name = "s"\nmolarweight = 32.04\nm = 1.5255\nsigma = 3.23\nepsilon_k = 188.9\nkappa_ab = 0.035176\nepsilon_k_ab = 2899.5\n'
	read_pcsaft(bad_parameter_file('pcsaft_good.toml', c + 'na = 1\nnb = 1\n')) or { panic(err) }
	for sites in ['na = 1.5\nnb = 1\n', 'na = 1\nnb = -1\n'] {
		read_pcsaft(bad_parameter_file('pcsaft_sites.toml', c + sites)) or {
			assert err.msg().contains('not whole numbers'), err.msg()
			continue
		}
		assert false, '${sites} read'
	}
}

// LKP labels a phase with one root by its density, whichever side of an
// ulp of T it's asked at: a drum's PH flash on this gas lands one ulp
// below the heater's 240 K, where its two solves of the vapour's one root
// differ by 5e-14, and an exact comparison called it liquid (step 13).
fn test_lkp_label_of_one_root_is_steady() {
	db := eos_test_db() or { panic(err) }
	s := db.lkp(['methane', 'ethane', 'propane', 'n-butane', 'n-pentane']) or { panic(err) }
	r := flash.pt(s.fluid.model, 240.0, 6e6, [0.80, 0.08, 0.06, 0.04, 0.02]) or { panic(err) }
	assert r.phases.map(it.label) == [thermo.PhaseLabel.vapor, .liquid]
	for ph in r.phases {
		for t in [math.nextafter(240.0, 0.0), 240.0, math.nextafter(240.0, 300.0)] {
			st := thermo.State{
				...ph.state
				t: t
			}
			assert s.fluid.model.phase_label(st) == ph.label, '${ph.label} at ${t} K'
		}
	}
	mut h := 0.0
	for ph in r.phases {
		h += ph.fraction * s.fluid.props(ph.state).h
	}
	res := flash.ph(s.fluid, 6e6, h, r.z, estimate: 240.0) or { panic(err) }
	assert res.phases.map(it.label) == [thermo.PhaseLabel.vapor, .liquid]
}

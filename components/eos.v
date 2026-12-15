module components

import math
import os
import strconv
import toml
import activity
import eos
import expr
import mixing
import quantity
import thermo

// M12's models from the database (step 12): LKP, CPA and PC-SAFT from
// data/parameters/, and a cubic with an EoS/Gᴱ mixing rule (HV, MHV1, MHV2,
// Wong–Sandler) or PSRK. Each parameter file is written by
// tools/gen_m12_parameters.py, each value with its source; see
// data/parameters/NOTICE.md.

// parameters_file is a parameter file in a data root.
pub fn parameters_file(root string, name string) string {
	return os.join_path(root, 'parameters', name)
}

// SourceDifference is where a parameter file's source and its second copy
// differ, and how it was settled.
pub struct SourceDifference {
pub:
	source  string
	item    string
	ours    string
	theirs  string
	settled string
}

// ParamPair is a pair as a parameter file lists it: by CAS number, its
// value as an expression in T, the combining rule its source used (CPA's
// cross-associating pairs), and its source.
pub struct ParamPair {
pub:
	a      string
	b      string
	a_name string
	b_name string
	k      string
	rule   string
	source string
}

// Refusal is a compound a file has, and refuses, with why.
pub struct Refusal {
pub:
	cas    string
	name   string
	source string
	why    string
}

// EsperFit is the supporting information's record of an Esper et al. 2023
// fit: its family, the T range (K), points and mean absolute relative
// deviation (%) of its vapour pressures and liquid densities, and the bound
// of the regression it stopped on ('OK' for none). A number the supporting
// information doesn't give is NaN, a count 0.
pub struct EsperFit {
pub:
	family         string
	psat_t_min     f64
	psat_t_max     f64
	psat_mard      f64
	psat_points    int
	density_t_min  f64
	density_t_max  f64
	density_mard   f64
	density_points int
	bound          string
}

// PcSaftRecord is one compound's PC-SAFT parameters (D7): m, σ (Å), ε/k
// (K), and its sites, εᴬᴮ/k (K) and κᴬᴮ. A record with sites and no κᴬᴮ
// has acceptors alone (FeOS's, for induced association), used only where a
// pair gives its cross ε and β.
pub struct PcSaftRecord {
pub:
	cas          string
	name         string
	source       string
	source_name  string
	molarweight  f64 // g/mol, the source's
	m            f64
	sigma        f64
	epsilon_k    f64
	na           f64
	nb           f64
	kappa_ab     f64
	epsilon_k_ab f64
	fit          ?EsperFit
}

pub struct PcSaftFile {
pub:
	file        string
	summary     string
	compounds   []PcSaftRecord
	refused     []Refusal
	pairs       []ParamPair
	differences []SourceDifference
}

// CpaRecord is one compound's CPA parameters (D8) in SI: a₀ (Pa·m⁶/mol²),
// b (m³/mol), c₁, ε/R (K) and β, the T α's Tr is taken at (its
// experimental Tc, or Tcm for an inert compound given by its conventional
// parameters), its experimental Tc, and its scheme.
pub struct CpaRecord {
pub:
	cas         string
	name        string
	source      string
	source_name string
	scheme      string // '1A', '2B', '3B', '4C' or 'inert'
	a0          f64
	b           f64
	c1          f64
	eps         f64
	beta        f64
	t_alpha     f64
	tc          f64
	// as printed, with their units
	printed []string
}

pub struct CpaFile {
pub:
	file      string
	compounds []CpaRecord
	pairs     []ParamPair
}

pub struct LkpFile {
pub:
	file  string
	pairs []ParamPair
}

// PsrkFile is PSRK's UNIFAC table, its molecule groups by CAS number, and
// ChemSep's UNIFAC subgroups mapped to its own.
pub struct PsrkFile {
pub:
	file        string
	summary     string
	table       activity.Table
	molecules   map[string]int
	from_unifac map[int]int
	no_psrk     map[int]string
	differences []SourceDifference
}

// read_pcsaft reads a PC-SAFT parameter file.
pub fn read_pcsaft(path string) !PcSaftFile {
	top := read_parameters(path)!
	only(top, ['format', 'summary', 'compounds', 'refused', 'pairs', 'differences'], path)!
	mut comps := []PcSaftRecord{}
	for k, t in tables(top, 'compounds', path)! {
		what := '${path}: compounds[${k}]'
		only(t, ['cas', 'name', 'source', 'source_name', 'molarweight', 'm', 'sigma', 'epsilon_k',
			'na', 'nb', 'kappa_ab', 'epsilon_k_ab', 'family', 'psat_t_min', 'psat_t_max', 'psat_mard',
			'psat_points', 'density_t_min', 'density_t_max', 'density_mard', 'density_points',
			'bound'],
			what)!
		mut fit := ?EsperFit(none)
		if 'bound' in t {
			fit = EsperFit{
				family:         get_string(t, 'family', what)!
				psat_t_min:     get_number_or(t, 'psat_t_min', what, math.nan())!
				psat_t_max:     get_number_or(t, 'psat_t_max', what, math.nan())!
				psat_mard:      get_number_or(t, 'psat_mard', what, math.nan())!
				psat_points:    get_int_or(t, 'psat_points', what, 0)!
				density_t_min:  get_number_or(t, 'density_t_min', what, math.nan())!
				density_t_max:  get_number_or(t, 'density_t_max', what, math.nan())!
				density_mard:   get_number_or(t, 'density_mard', what, math.nan())!
				density_points: get_int_or(t, 'density_points', what, 0)!
				bound:          get_string(t, 'bound', what)!
			}
		}
		na := get_number_or(t, 'na', what, 0.0)!
		nb := get_number_or(t, 'nb', what, 0.0)!
		if na != math.round(na) || nb != math.round(nb) || na < 0 || nb < 0 {
			return error('${what}: ${na} and ${nb} sites, not whole numbers')
		}
		comps << PcSaftRecord{
			cas:          get_string(t, 'cas', what)!
			name:         get_string(t, 'name', what)!
			source:       get_string(t, 'source', what)!
			source_name:  get_string(t, 'source_name', what)!
			molarweight:  get_number(t, 'molarweight', what)!
			m:            get_number(t, 'm', what)!
			sigma:        get_number(t, 'sigma', what)!
			epsilon_k:    get_number(t, 'epsilon_k', what)!
			na:           na
			nb:           nb
			kappa_ab:     get_number_or(t, 'kappa_ab', what, 0.0)!
			epsilon_k_ab: get_number_or(t, 'epsilon_k_ab', what, 0.0)!
			fit:          fit
		}
	}
	mut refused := []Refusal{}
	for k, t in tables(top, 'refused', path)! {
		what := '${path}: refused[${k}]'
		only(t, ['cas', 'name', 'source', 'mu', 'why'], what)!
		refused << Refusal{get_string(t, 'cas', what)!, get_string(t, 'name', what)!, get_string(t,
			'source', what)!, get_string(t, 'why', what)!}
	}
	return PcSaftFile{
		file:        path
		summary:     get_string(top, 'summary', path)!
		compounds:   comps
		refused:     refused
		pairs:       read_pairs(top, path)!
		differences: read_differences(top, path)!
	}
}

// read_cpa reads a CPA parameter file. Its values are in the paper's units,
// each with its unit, and are converted here; an inert compound's a₀ and b
// follow from Tcm and Pcm (Part 1's eqs A.2 and A.3).
pub fn read_cpa(path string) !CpaFile {
	top := read_parameters(path)!
	only(top, ['format', 'compounds', 'pairs'], path)!
	r := quantity.molar_gas_constant
	kelvin := quantity.dim(0, 0, 0, 1, 0, 0)
	mut comps := []CpaRecord{}
	for k, t in tables(top, 'compounds', path)! {
		what := '${path}: compounds[${k}]'
		only(t, ['cas', 'name', 'source', 'source_name', 'scheme', 'b', 'a0', 'c1', 'epsilon',
			'beta', 'tc', 'tcm', 'pcm', 'm'], what)!
		scheme := get_string(t, 'scheme', what)!
		tc := amount(get_string(t, 'tc', what)!, kelvin, '${what}.tc')!
		base := CpaRecord{
			cas:         get_string(t, 'cas', what)!
			name:        get_string(t, 'name', what)!
			source:      get_string(t, 'source', what)!
			source_name: get_string(t, 'source_name', what)!
			scheme:      scheme
			tc:          tc
		}
		if scheme == 'inert' {
			tcm_text := get_string(t, 'tcm', what)!
			pcm_text := get_string(t, 'pcm', what)!
			tcm := amount(tcm_text, kelvin, '${what}.tcm')!
			pcm := amount(pcm_text, quantity.dim(1, -1, -2, 0, 0, 0), '${what}.pcm')!
			m := get_number(t, 'm', what)!
			comps << CpaRecord{
				...base
				a0:      0.42748 * r * r * tcm * tcm / pcm
				b:       0.08664 * r * tcm / pcm
				c1:      m
				t_alpha: tcm
				printed: ['Tcm ${tcm_text}', 'Pcm ${pcm_text}', 'm ${m}']
			}
			continue
		}
		if scheme !in ['1A', '2B', '3B', '4C'] {
			return error('${what}: scheme `${scheme}`, not 1A, 2B, 3B, 4C or inert')
		}
		b_text := get_string(t, 'b', what)!
		a0_text := get_string(t, 'a0', what)!
		eps_text := get_string(t, 'epsilon', what)!
		beta_text := get_string(t, 'beta', what)!
		c1 := get_number(t, 'c1', what)!
		beta := plain_number(beta_text) or { return error('${what}.beta: ${err}') }
		comps << CpaRecord{
			...base
			b:       amount(b_text, quantity.dim(0, 3, 0, 0, -1, 0), '${what}.b')!
			a0:      amount(a0_text, quantity.dim(1, 5, -2, 0, -2, 0), '${what}.a0')!
			c1:      c1
			eps:     amount(eps_text, quantity.dim(1, 2, -2, 0, -1, 0), '${what}.epsilon')! / r
			beta:    beta
			t_alpha: tc
			printed: ['b ${b_text}', 'a0 ${a0_text}', 'c1 ${c1}', 'ε ${eps_text}', 'β ${beta_text}']
		}
	}
	return CpaFile{
		file:      path
		compounds: comps
		pairs:     read_pairs(top, path)!
	}
}

// read_lkp reads Plöcker's kᵢⱼ.
pub fn read_lkp(path string) !LkpFile {
	top := read_parameters(path)!
	only(top, ['format', 'pairs'], path)!
	return LkpFile{
		file:  path
		pairs: read_pairs(top, path)!
	}
}

// read_psrk reads PSRK's table, as activity.Variant.psrk's.
pub fn read_psrk(path string) !PsrkFile {
	top := read_parameters(path)!
	only(top, ['format', 'summary', 'subgroups', 'mains', 'interactions', 'corrections', 'molecules',
		'from_unifac', 'no_psrk', 'differences'], path)!
	mut subs := map[int]activity.Subgroup{}
	for k, t in tables(top, 'subgroups', path)! {
		what := '${path}: subgroups[${k}]'
		id := get_int(t, 'id', what)!
		subs[id] = activity.Subgroup{
			id:   id
			name: get_string(t, 'name', what)!
			main: get_int(t, 'main', what)!
			r:    get_number(t, 'r', what)!
			q:    get_number(t, 'q', what)!
		}
	}
	mut mains := map[int]string{}
	for k, t in tables(top, 'mains', path)! {
		what := '${path}: mains[${k}]'
		mains[get_int(t, 'id', what)!] = get_string(t, 'name', what)!
	}
	mut ia := map[int]activity.Interaction{}
	for k, t in tables(top, 'interactions', path)! {
		what := '${path}: interactions[${k}]'
		only(t, ['m', 'n', 'a', 'b', 'c'], what)!
		key := activity.interaction_key(get_int(t, 'm', what)!, get_int(t, 'n', what)!)
		if key in ia {
			return error('${what}: listed twice')
		}
		ia[key] = activity.Interaction{get_number(t, 'a', what)!, get_number(t, 'b', what)!, get_number(t,
			'c', what)!}
	}
	mut molecules := map[string]int{}
	for k, t in tables(top, 'molecules', path)! {
		what := '${path}: molecules[${k}]'
		molecules[get_string(t, 'cas', what)!] = get_int(t, 'subgroup', what)!
	}
	mut from := map[int]int{}
	for k, t in tables(top, 'from_unifac', path)! {
		what := '${path}: from_unifac[${k}]'
		from[get_int(t, 'unifac', what)!] = get_int(t, 'psrk', what)!
	}
	mut none_ := map[int]string{}
	for k, t in tables(top, 'no_psrk', path)! {
		what := '${path}: no_psrk[${k}]'
		none_[get_int(t, 'unifac', what)!] = get_string(t, 'why', what)!
	}
	for _, s in subs {
		if s.main !in mains {
			return error('${path}: subgroup ${s.id} is in main group ${s.main}, which mains lacks')
		}
	}
	for id in molecules.values() {
		if id !in subs {
			return error('${path}: a molecule group ${id} that subgroups lacks')
		}
	}
	for _, id in from {
		if id !in subs {
			return error('${path}: from_unifac names subgroup ${id}, which subgroups lacks')
		}
	}
	return PsrkFile{
		file:        path
		summary:     get_string(top, 'summary', path)!
		table:       activity.Table{
			variant:      .psrk
			subgroups:    subs
			mains:        mains
			interactions: ia
		}
		molecules:   molecules
		from_unifac: from
		no_psrk:     none_
		differences: read_differences(top, path)!
	}
}

// psrk_groups is a compound's PSRK groups: its molecule group, else its
// component file's UNIFAC (VLE) groups, ChemSep's numbers, mapped.
pub fn (f &PsrkFile) psrk_groups(r Record) !map[int]int {
	if id := f.molecules[r.ids.cas] {
		return {
			id: 1
		}
	}
	if r.groups.unifac_vle.len == 0 {
		return error('${r.name} (${r.ids.cas}) has no UNIFAC groups, and no PSRK molecule group')
	}
	mut out := map[int]int{}
	for k, n in r.groups.unifac_vle {
		id := f.from_unifac[k] or {
			why := f.no_psrk[k] or { 'it is not in ${f.file}' }
			return error("${r.name}'s UNIFAC subgroup ${k} has no PSRK subgroup: ${why}")
		}
		out[id] = out[id] + n
	}
	return out
}

// EosPair is a pair given by the caller, a file's [[model.eos_pairs]]
// (D16), in place of the parameter file's: two compounds by name or CAS
// number, and a kᵢⱼ, or a cross εᵢⱼ/R and βᵢⱼ (association), each an
// expression in T (D9). An empty text isn't given.
pub struct EosPair {
pub:
	a    string
	b    string
	k    string
	eps  string
	beta string
}

@[params]
pub struct EosOptions {
pub:
	pairs []EosPair
	// rule is CPA's combining rule for two self-associating compounds; by
	// default the one the file's pairs present were fitted with.
	rule ?eos.Rule
	// defs are the definitions the pairs' expressions may use.
	defs expr.Definitions
}

// PairParam is how one pair i < j got its parameter: its expression, and
// where it came from.
pub struct PairParam {
pub:
	i      int
	j      int
	k      string
	eps    string
	beta   string
	source string
}

// EosSetup is a fluid of M12's models built from the database, with a
// record of how: the equation, the records, each component's parameters and
// their source, each pair's, and notes.
pub struct EosSetup {
pub:
	equation   string
	fluid      thermo.Fluid
	records    []Record
	parameters []string
	sources    []string
	pairs      []PairParam
	notes      []string
	// a cubic's EoS/Gᴱ rule as a file names it, "HV", "MHV1", "MHV2" or
	// "WS", else ''; CPA's combining rule, "CR-1" or "ECR", else ''
	mixing string
	rule   string
	// a cubic with a rule: its liquid's model, and its pairs, as a γ–φ
	// fluid's (M6's D13)
	liquid   ?LiquidModel
	ge_pairs []PairUse
}

// to_toml is how the fluid was built, as TOML (the C API's
// reflux_fluid_setup): the equation, a cubic's rule and its liquid, CPA's
// combining rule, the notes; each compound's CAS number, name, Tc, Pc, ω,
// molar mass, ΔHf and S° where it has them, its parameters as text and
// their source; each pair's parameters as expressions, and their source;
// and a cubic with a rule's liquid pairs, as a γ–φ fluid's. Floats read
// back exactly.
pub fn (s EosSetup) to_toml() !string {
	mut out := ['equation = ${quote(s.equation)!}']
	if s.mixing != '' {
		out << 'mixing = ${quote(s.mixing)!}'
	}
	if l := s.liquid {
		out << 'liquid = ${quote(liquid_name(l))!}'
	}
	if s.rule != '' {
		out << 'rule = ${quote(s.rule)!}'
	}
	if s.notes.len > 0 {
		mut notes := []string{}
		for n in s.notes {
			notes << quote(n)!
		}
		out << 'notes = [${notes.join(', ')}]'
	}
	comps := s.fluid.model.components()
	for i, r in s.records {
		c := comps[i]
		out << ''
		out << '[[components]]'
		out << 'cas = ${quote(r.ids.cas)!}'
		out << 'name = ${quote(r.name)!}'
		out << 'tc = ${float(c.tc)!}'
		out << 'pc = ${float(c.pc)!}'
		out << 'omega = ${float(c.omega)!}'
		out << 'mw = ${float(c.mw)!}'
		ig := s.fluid.ideal[i]
		if dhf := ig.dhf {
			out << 'dhf = ${float(dhf)!}'
		}
		if s0 := ig.s0 {
			out << 's0 = ${float(s0)!}'
		}
		out << 'parameters = ${quote(s.parameters[i] or { '' })!}'
		out << 'source = ${quote(s.sources[i] or { '' })!}'
	}
	for p in s.pairs {
		out << ''
		out << '[[pairs]]'
		out << 'i = ${p.i}'
		out << 'j = ${p.j}'
		for key, text in {
			'k':       p.k
			'epsilon': p.eps
			'beta':    p.beta
		} {
			if text != '' {
				out << '${key} = ${quote(text)!}'
			}
		}
		out << 'source = ${quote(p.source)!}'
	}
	if l := s.liquid {
		keys := pair_parameters(l)
		for u in s.ge_pairs {
			out << ''
			out << '[[liquid_pairs]]'
			out << 'i = ${u.i}'
			out << 'j = ${u.j}'
			for k, key in keys {
				if k < u.texts.len {
					out << '${key} = ${quote(u.texts[k])!}'
				}
			}
			out << 'source = ${quote(u.source.str())!}'
			if lst := u.listing {
				out << 'line = ${lst.line}'
				out << 'comment = ${quote(lst.comment)!}'
			}
		}
	}
	return out.join('\n') + '\n'
}

fn (db Database) eos_records(names []string) !([]Record, []thermo.Component, []thermo.IdealGas) {
	if names.len == 0 {
		return error('a fluid needs at least one compound')
	}
	mut records := []Record{}
	mut comps := []thermo.Component{}
	mut ideal := []thermo.IdealGas{}
	for name in names {
		r := db.find(name)!
		if records.any(it.ids.cas == r.ids.cas) {
			return error('${r.name} (${r.ids.cas}) is in the component list twice')
		}
		comps << r.component()!
		ideal << r.ideal_gas()!
		records << r
	}
	return records, comps, ideal
}

// overrides resolves the caller's pairs to component indices.
fn (db Database) overrides(pairs []EosPair, cas []string) !map[string]EosPair {
	mut out := map[string]EosPair{}
	for p in pairs {
		ra := db.find(p.a)!
		rb := db.find(p.b)!
		i, j := cas.index(ra.ids.cas), cas.index(rb.ids.cas)
		if i < 0 || j < 0 {
			return error("a pair names ${if i < 0 { ra.name } else { rb.name }}, which isn't one of the compounds")
		}
		if i == j {
			return error('a pair names ${ra.name} with itself')
		}
		key := pair_key(i, j)
		if key in out {
			return error('the pair ${ra.name}–${rb.name} is given twice')
		}
		out[key] = p
	}
	return out
}

fn file_pair(pairs []ParamPair, a string, b string) ?ParamPair {
	for p in pairs {
		if (p.a == a && p.b == b) || (p.a == b && p.b == a) {
			return p
		}
	}
	return none
}

// lkp is Lee–Kesler–Plöcker (D5) of the compounds named: each compound's
// Tc, Pc and ω from its file, Plöcker's kᵢⱼ (1 where Table I has none), or
// the caller's.
pub fn (db Database) lkp(names []string, opts EosOptions) !EosSetup {
	records, comps, ideal := db.eos_records(names)!
	file := read_lkp(parameters_file(db.root, 'lkp.toml'))!
	cas := records.map(it.ids.cas)
	given := db.overrides(opts.pairs, cas)!
	mut pairs := []eos.LkpPair{}
	mut used := []PairParam{}
	for i in 0 .. cas.len {
		for j in i + 1 .. cas.len {
			mut text, mut source := '', ''
			if o := given[pair_key(i, j)] {
				if o.eps != '' || o.beta != '' {
					return error('LKP has no association: the pair ${records[i].name}–${records[j].name} gives ε or β')
				}
				text, source = o.k, 'given'
			} else if p := file_pair(file.pairs, cas[i], cas[j]) {
				text, source = p.k, p.source
			} else {
				continue
			}
			pairs << eos.LkpPair{i, j, eos.param(text, opts.defs, quantity.Dim{}, 'kᵢⱼ')!}
			used << PairParam{
				i:      i
				j:      j
				k:      text
				source: source
			}
		}
	}
	model := &eos.Lkp{
		...eos.lkp(comps, pairs)!
	}
	return EosSetup{
		equation:   'LKP'
		fluid:      thermo.new_phase_fluid(model, ideal)!
		records:    records
		parameters: comps.map('Tc ${it.tc} K, Pc ${it.pc} Pa, ω ${it.omega}')
		sources:    records.map('the component file')
		pairs:      used
		notes:      ['a pair not listed has kᵢⱼ = 1 (Plöcker et al. 1978)']
	}
}

// pcsaft is PC-SAFT (D7) of the compounds named, by data/parameters/
// pcsaft.toml: Gross and Sadowski's, else Esper et al.'s. A compound the
// file refuses, or lacks, is refused with why.
pub fn (db Database) pcsaft(names []string, opts EosOptions) !EosSetup {
	records, comps, ideal := db.eos_records(names)!
	file := read_pcsaft(parameters_file(db.root, 'pcsaft.toml'))!
	cas := records.map(it.ids.cas)
	mut pc := []eos.PcSaftComponent{}
	mut params := []string{}
	mut sources := []string{}
	mut notes := []string{}
	for i, r in records {
		rec := pcsaft_record(file, r)!
		sites := eos.Sites{int(rec.na), int(rec.nb), 0} // whole: read_pcsaft
		pc << eos.PcSaftComponent{
			comp:  comps[i]
			m:     rec.m
			sigma: rec.sigma
			eps:   rec.epsilon_k
			assoc: eos.AssocComponent{
				sites: sites
				eps:   rec.epsilon_k_ab
				beta:  rec.kappa_ab
			}
		}
		mut p := 'm ${rec.m}, σ ${rec.sigma} Å, ε/k ${rec.epsilon_k} K'
		if rec.kappa_ab > 0 {
			p += ', ${sites.na} donor and ${sites.nb} acceptor sites, εᴬᴮ/k ${rec.epsilon_k_ab} K, κᴬᴮ ${rec.kappa_ab}'
		} else if sites.nb > 0 {
			p += ', ${sites.nb} acceptor sites (bonding only by a pair)'
		}
		params << p
		sources << rec.source
		if fit := rec.fit {
			if fit.bound != 'OK' {
				notes << '${r.name}: Esper et al.’s fit stopped on a bound (${fit.bound})'
			}
		}
	}
	given := db.overrides(opts.pairs, cas)!
	mut pairs := []eos.PcSaftPair{}
	mut cross := []eos.CrossPair{}
	mut used := []PairParam{}
	for i in 0 .. cas.len {
		for j in i + 1 .. cas.len {
			if o := given[pair_key(i, j)] {
				if o.k != '' {
					pairs << eos.PcSaftPair{i, j, eos.param(o.k, opts.defs, quantity.Dim{}, 'kᵢⱼ')!}
				}
				cross << cross_of(i, j, o, opts.defs)!
				used << PairParam{i, j, o.k, o.eps, o.beta, 'given'}
			} else if p := file_pair(file.pairs, cas[i], cas[j]) {
				pairs << eos.PcSaftPair{i, j, eos.param(p.k, opts.defs, quantity.Dim{}, 'kᵢⱼ')!}
				used << PairParam{
					i:      i
					j:      j
					k:      p.k
					source: p.source
				}
			}
		}
	}
	model := &eos.PcSaft{
		...eos.pcsaft(pc, pairs, cross)!
	}
	return EosSetup{
		equation:   'PC-SAFT'
		fluid:      thermo.new_fluid(model, ideal)!
		records:    records
		parameters: params
		sources:    sources
		pairs:      used
		notes:      notes
	}
}

fn pcsaft_record(file PcSaftFile, r Record) !PcSaftRecord {
	for c in file.compounds {
		if c.cas == r.ids.cas {
			return c
		}
	}
	for c in file.refused {
		if c.cas == r.ids.cas {
			return error('PC-SAFT refuses ${r.name}: ${c.why}')
		}
	}
	return error('${file.file} has no PC-SAFT parameters for ${r.name} (${r.ids.cas})')
}

// cross_of is a pair's own cross association, where it gives one.
fn cross_of(i int, j int, o EosPair, defs expr.Definitions) ![]eos.CrossPair {
	if o.eps == '' && o.beta == '' {
		return []
	}
	if o.eps == '' || o.beta == '' {
		return error('a cross association needs both ε and β')
	}
	return [
		eos.CrossPair{
			i:    i
			j:    j
			eps:  eos.param(o.eps, defs, quantity.Dimension.temperature.dim(), 'εᵢⱼ/R')!
			beta: eos.param(o.beta, defs, quantity.Dim{}, 'βᵢⱼ')!
		},
	]
}

fn cpa_scheme(s string) eos.Sites {
	return match s {
		'1A' { eos.scheme(.s1a) }
		'2B' { eos.scheme(.s2b) }
		'3B' { eos.scheme(.s3b) }
		'4C' { eos.scheme(.s4c) }
		else { eos.Sites{} }
	}
}

// cpa is CPA (D8) of the compounds named, by data/parameters/cpa.toml. The
// combining rule is the caller's, else the one the file's pairs present
// were fitted with (Part 2's Table 1), else CR-1; pairs whose rules differ
// need the caller's.
pub fn (db Database) cpa(names []string, opts EosOptions) !EosSetup {
	records, comps, ideal := db.eos_records(names)!
	file := read_cpa(parameters_file(db.root, 'cpa.toml'))!
	cas := records.map(it.ids.cas)
	mut cc := []eos.CpaComponent{}
	mut params := []string{}
	mut sources := []string{}
	for i, r in records {
		rec := cpa_record(file, r)!
		cc << eos.CpaComponent{
			comp:  thermo.Component{
				...comps[i]
				tc: rec.t_alpha
			}
			a0:    rec.a0
			b:     rec.b
			c1:    rec.c1
			assoc: eos.AssocComponent{
				sites: cpa_scheme(rec.scheme)
				eps:   rec.eps
				beta:  rec.beta
			}
		}
		params << '${rec.scheme}: ${rec.printed.join(', ')}'
		sources << rec.source
	}
	given := db.overrides(opts.pairs, cas)!
	mut pairs := []eos.CpaPair{}
	mut cross := []eos.CrossPair{}
	mut used := []PairParam{}
	mut rules := map[string]string{}
	for i in 0 .. cas.len {
		for j in i + 1 .. cas.len {
			if o := given[pair_key(i, j)] {
				if o.k != '' {
					pairs << eos.CpaPair{i, j, eos.param(o.k, opts.defs, quantity.Dim{}, 'kᵢⱼ')!}
				}
				cross << cross_of(i, j, o, opts.defs)!
				used << PairParam{i, j, o.k, o.eps, o.beta, 'given'}
			} else if p := file_pair(file.pairs, cas[i], cas[j]) {
				pairs << eos.CpaPair{i, j, eos.param(p.k, opts.defs, quantity.Dim{}, 'kᵢⱼ')!}
				used << PairParam{
					i:      i
					j:      j
					k:      p.k
					source: p.source
				}
				if p.rule != '' {
					rules[p.rule] = '${records[i].name}–${records[j].name}'
				}
			}
		}
	}
	mut notes := []string{}
	rule := if chosen := opts.rule {
		chosen
	} else if rules.len > 1 {
		return error("the file's pairs were fitted with different combining rules (${rules.keys().map('${it} for ${rules[it]}').join(', ')}): give one")
	} else if 'ECR' in rules {
		notes << "Elliott's combining rule, as ${rules['ECR']}'s kᵢⱼ was fitted"
		eos.Rule.ecr
	} else {
		if 'CR-1' in rules {
			notes << "CR-1, as ${rules['CR-1']}'s kᵢⱼ was fitted"
		}
		eos.Rule.cr1
	}
	model := &eos.Cpa{
		...eos.cpa(cc, pairs, rule, cross)!
	}
	return EosSetup{
		equation:   'CPA'
		fluid:      thermo.new_fluid(model, ideal)!
		records:    records
		parameters: params
		sources:    sources
		pairs:      used
		notes:      notes
		rule:       if rule == .ecr { 'ECR' } else { 'CR-1' }
	}
}

fn cpa_record(file CpaFile, r Record) !CpaRecord {
	for c in file.compounds {
		if c.cas == r.ids.cas {
			return c
		}
	}
	return error('${file.file} has no CPA parameters for ${r.name} (${r.ids.cas}): Kontogeorgis et al. 2006 give none')
}

// GeCubicOptions say how a cubic with an EoS/Gᴱ mixing rule is built.
@[params]
pub struct GeCubicOptions {
pub:
	// liquid is the Gᴱ model, as a γ–φ fluid's (format 4's liquid).
	liquid LiquidModel = .nrtl
	alpha  AlphaChoice
	// pairs are the Gᴱ model's pairs, a file's [[model.pairs]], in place of
	// the bank's; ideal lets a pair the bank lacks have no interaction.
	pairs []PairOverride
	ideal bool
	// ws are Wong–Sandler's kᵢⱼ, by name or CAS number (EosPair's k).
	ws   []EosPair
	defs expr.Definitions
}

// ge_cubic is a cubic with an EoS/Gᴱ mixing rule (D10): HV, MHV1, MHV2 or
// Wong–Sandler, over the cubic's own pure aᵢ and bᵢ and an activity model.
pub fn (db Database) ge_cubic(kind thermo.CubicKind, rule mixing.Rule, names []string, opts GeCubicOptions) !EosSetup {
	if rule == .psrk {
		return error('PSRK is its own model: Database.psrk')
	}
	s := db.setup(kind, names, kij: false, alpha: opts.alpha)!
	cubic := s.fluid.helmholtz()!
	if cubic !is thermo.Cubic {
		return error('a ${kind} fluid without its cubic')
	}
	cas := s.records.map(it.ids.cas)
	mut pairs := []PairUse{}
	ge := match opts.liquid {
		.nrtl {
			b := db.nrtl(cas, ideal: opts.ideal, overrides: opts.pairs)!
			pairs = b.pairs.clone()
			activity.Model(b.model)
		}
		.uniquac {
			b := db.uniquac(cas, ideal: opts.ideal, overrides: opts.pairs)!
			pairs = b.pairs.clone()
			activity.Model(b.model)
		}
		.wilson {
			b := db.wilson(cas, ideal: opts.ideal, overrides: opts.pairs)!
			pairs = b.pairs.clone()
			activity.Model(b.model)
		}
		.unifac {
			activity.Model(db.unifac(.original, cas)!)
		}
		.unifac_lle {
			activity.Model(db.unifac(.lle, cas)!)
		}
		.unifac_dortmund {
			activity.Model(db.unifac(.dortmund, cas)!)
		}
	}
	if opts.pairs.len > 0 && opts.liquid in [.unifac, .unifac_lle, .unifac_dortmund] {
		return error("UNIFAC's parameters are its groups', from its table: pairs are NRTL's, UNIQUAC's and Wilson's")
	}
	given := db.overrides(opts.ws, cas)!
	if given.len > 0 && rule != .ws {
		return error("kᵢⱼ pairs are Wong–Sandler's, not ${rule.name()}'s")
	}
	mut ws := []mixing.WsPair{}
	mut used := []PairParam{}
	for i in 0 .. cas.len {
		for j in i + 1 .. cas.len {
			o := given[pair_key(i, j)] or { continue }
			if o.eps != '' || o.beta != '' || o.k == '' {
				return error('a Wong–Sandler pair is a kᵢⱼ alone')
			}
			ws << mixing.WsPair{i, j, activity.plain(o.k, 'kᵢⱼ')!}
			used << PairParam{
				i:      i
				j:      j
				k:      o.k
				source: 'given'
			}
		}
	}
	model := &mixing.GeCubic{
		...mixing.ge_cubic(cubic as thermo.Cubic, ge, rule, pairs: ws)!
	}
	return EosSetup{
		equation:   '${equation_name(kind)} with ${rule.name()}'
		fluid:      thermo.new_fluid(model, s.fluid.ideal)!
		records:    s.records
		parameters: s.alphas.map('α: ${it}')
		sources:    s.records.map('the component file')
		pairs:      used
		mixing:     match rule {
			.hv { 'HV' }
			.mhv1 { 'MHV1' }
			.mhv2 { 'MHV2' }
			.ws { 'WS' }
			.psrk { 'PSRK' }
		}
		liquid:     opts.liquid
		ge_pairs:   pairs
	}
}

// psrk is PSRK (D11): SRK with each compound's Mathias–Copeman constants
// from its component file (Soave's α where it lacks them, noted), MHV1 with
// q₁ = −0.64663 and UNIFAC on PSRK's table (activity.Variant.psrk).
pub fn (db Database) psrk(names []string) !EosSetup {
	records, comps, ideal := db.eos_records(names)!
	mut alphas := []thermo.Alpha{}
	mut params := []string{}
	mut notes := []string{}
	for i, r in records {
		p := r.parameters
		if c1 := p.mathias_copeman_c1 {
			if c2 := p.mathias_copeman_c2 {
				if c3 := p.mathias_copeman_c3 {
					alphas << thermo.MathiasCopeman{
						c1: c1
						c2: c2
						c3: c3
					}
					params << 'Mathias–Copeman c₁ ${c1}, c₂ ${c2}, c₃ ${c3}'
					continue
				}
			}
		}
		alphas << thermo.CubicKind.srk.default_alpha(comps[i].omega)
		params << "Soave's α"
		notes << "${r.name}: Soave's α, its component file lacking Mathias–Copeman constants"
	}
	cubic := thermo.new_cubic(.srk, comps, alphas: alphas)!
	ge := db.unifac(.psrk, records.map(it.ids.cas))!
	model := &mixing.GeCubic{
		...mixing.ge_cubic(cubic, ge, .psrk)!
	}
	return EosSetup{
		equation:   'PSRK'
		fluid:      thermo.new_fluid(model, ideal)!
		records:    records
		parameters: params
		sources:    records.map("the component file; PSRK's table, data/parameters/psrk.toml")
		notes:      notes
	}
}

// The parameter files' readers.

fn read_parameters(path string) !map[string]toml.Any {
	text := os.read_file(path) or { return error('cannot read ${path}: ${err}') }
	doc := toml.parse_text(text) or { return error('${path}: ${err}') }
	top := doc.to_any().as_map()
	format := want_int(top['format'] or { return error('${path}: no `format` key') }, 'format')!
	if format != 1 {
		return error('${path}: format ${format}; this reflux reads format 1')
	}
	return top
}

fn only(t map[string]toml.Any, allowed []string, what string) ! {
	for k, _ in t {
		if k !in allowed {
			return error('${what}: unknown key `${k}`')
		}
	}
}

fn tables(top map[string]toml.Any, key string, what string) ![]map[string]toml.Any {
	v := top[key] or { return []map[string]toml.Any{} }
	mut out := []map[string]toml.Any{}
	for k, t in want_array(v, '${what}: ${key}')! {
		out << want_table(t, '${what}: ${key}[${k}]')!
	}
	return out
}

fn get_string(t map[string]toml.Any, key string, what string) !string {
	return want_string(t[key] or { return error('${what}: no `${key}`') }, '${what}.${key}')!
}

fn get_number(t map[string]toml.Any, key string, what string) !f64 {
	return want_number(t[key] or { return error('${what}: no `${key}`') }, '${what}.${key}')!
}

fn get_int(t map[string]toml.Any, key string, what string) !int {
	return want_int(t[key] or { return error('${what}: no `${key}`') }, '${what}.${key}')!
}

fn get_number_or(t map[string]toml.Any, key string, what string, absent f64) !f64 {
	v := t[key] or { return absent }
	return want_number(v, '${what}.${key}')!
}

fn get_int_or(t map[string]toml.Any, key string, what string, absent int) !int {
	v := t[key] or { return absent }
	return want_int(v, '${what}.${key}')!
}

fn read_pairs(top map[string]toml.Any, path string) ![]ParamPair {
	mut out := []ParamPair{}
	for k, t in tables(top, 'pairs', path)! {
		what := '${path}: pairs[${k}]'
		only(t, ['a', 'b', 'a_name', 'b_name', 'k', 'rule', 'source'], what)!
		rule := if v := t['rule'] { want_string(v, '${what}.rule')! } else { '' }
		if rule !in ['', 'ECR', 'CR-1'] {
			return error('${what}: rule `${rule}`, not ECR or CR-1')
		}
		out << ParamPair{
			a:      get_string(t, 'a', what)!
			b:      get_string(t, 'b', what)!
			a_name: get_string(t, 'a_name', what)!
			b_name: get_string(t, 'b_name', what)!
			k:      get_string(t, 'k', what)!
			rule:   rule
			source: get_string(t, 'source', what)!
		}
	}
	return out
}

fn read_differences(top map[string]toml.Any, path string) ![]SourceDifference {
	mut out := []SourceDifference{}
	for k, t in tables(top, 'differences', path)! {
		what := '${path}: differences[${k}]'
		out << SourceDifference{get_string(t, 'source', what)!, get_string(t, 'item', what)!, get_string(t,
			'ours', what)!, get_string(t, 'theirs', what)!, get_string(t, 'settled', what)!}
	}
	return out
}

// amount reads "number unit" in SI, its unit of the dimension asked for.
fn amount(text string, want quantity.Dim, what string) !f64 {
	i := text.index(' ') or { return error('${what}: "${text}" has no unit') }
	v := plain_number(text[..i]) or { return error('${what}: ${err}') }
	u := quantity.unit(text[i + 1..]) or { return error('${what}: ${err}') }
	if u.dim != want || u.pre != 0.0 || u.post != 0.0 || u.gauge {
		return error('${what}: ${u.text} is not a unit of ${want.name()}')
	}
	return v * u.scale
}

fn plain_number(s string) !f64 {
	v := strconv.atof64(s) or { return error('"${s}" is not a number') }
	if !math.is_finite(v) {
		return error('"${s}" is not finite')
	}
	return v
}

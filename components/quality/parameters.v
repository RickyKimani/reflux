module quality

import activity
import components

// parameter_lines is the report's section on M12's parameter files (step
// 12): what each model covers of reflux's compounds, and each file's
// differences with its second copy, every one settled.
fn parameter_lines(db components.Database) ![]string {
	pc := components.read_pcsaft(components.parameters_file(db.root, 'pcsaft.toml'))!
	cpa := components.read_cpa(components.parameters_file(db.root, 'cpa.toml'))!
	lkp := components.read_lkp(components.parameters_file(db.root, 'lkp.toml'))!
	psrk := components.read_psrk(components.parameters_file(db.root, 'psrk.toml'))!
	mut all := 0
	mut lkp_ok := 0
	mut mc := 0
	mut psrk_ok := 0
	mut psrk_mc := 0
	mut no_groups := []Problem{}
	for e in db.list() {
		r := db.find(e.cas)!
		all++
		if _ := r.component() {
			lkp_ok++
		}
		p := r.parameters
		has_mc := p.mathias_copeman_c1 != none && p.mathias_copeman_c2 != none
			&& p.mathias_copeman_c3 != none
		if has_mc {
			mc++
		}
		if g := psrk.psrk_groups(r) {
			// A compound's own main groups need their pairs in the table.
			if _ := activity.new_unifac(psrk.table, [r.name], [g]) {
				psrk_ok++
				if has_mc {
					psrk_mc++
				}
			} else {
				no_groups << Problem{r.ids.cas, r.name, err.msg()}
			}
		} else {
			if r.groups.unifac_vle.len > 0 {
				no_groups << Problem{r.ids.cas, r.name, err.msg().all_after(': ')}
			}
		}
	}
	gross := pc.compounds.filter(it.source.starts_with('Gross')).len
	mut bound := []Problem{}
	for c in pc.compounds {
		if fit := c.fit {
			if fit.bound != 'OK' {
				bound << Problem{c.cas, c.name, 'stopped on ${fit.bound}'}
			}
		}
	}
	assoc := cpa.compounds.filter(it.scheme != 'inert').len
	mut o := []string{}
	o << ''
	o << "## M12's models (data/parameters/)"
	o << ''
	o << '`tools/gen_m12_parameters.py` writes the four files from their papers and'
	o << 'holds each to a second copy (`data/parameters/NOTICE.md`). Of the'
	o << "${all} compounds in reflux's files:"
	o << ''
	o << '| Model | Compounds | Pairs | Refused |'
	o << '|---|---|---|---|'
	o << "| PC-SAFT | ${pc.compounds.len}: ${gross} Gross and Sadowski's, ${pc.compounds.len - gross} Esper et al.'s | ${pc.pairs.len} | ${pc.refused.len}, fitted with a dipole |"
	o << '| CPA | ${cpa.compounds.len}: ${assoc} associating, ${cpa.compounds.len - assoc} inert | ${cpa.pairs.len} | |'
	o << '| LKP | ${lkp_ok}, every compound with Tc, Pc and ω | ${lkp.pairs.len} | |'
	o << "| PSRK | ${psrk_ok} with PSRK's groups (${psrk.molecules.len} by a molecule group), ${psrk_mc} of them with Mathias–Copeman constants | | ${no_groups.len} with UNIFAC groups but not PSRK's |"
	o << ''
	o << "${mc} compounds have Mathias–Copeman constants. They're ChemSep's,"
	o << "fitted to an unstated equation of state (record.v); they're SRK's:"
	o << "methane's, acetone's, water's and nitrogen's are Holderbaum and"
	o << "Gmehling's Table 1 to its rounding, methanol's, ethane's, propane's"
	o << "and CO₂'s c₂ another fit's. PSRK takes them (D11), and Soave's α for"
	o << 'a compound without them, noted.'
	o << ''
	o << "### Esper et al.'s fits on a bound (${bound.len})"
	o << ''
	o << 'Their regression stopped on a bound of a parameter: the parameters are'
	o << "kept, as Esper's, and the fluid's notes say so."
	o << ''
	o << problems_table(bound)
	o << '### UNIFAC groups and no PSRK groups (${no_groups.len})'
	o << ''
	o << "ChemSep numbers its UNIFAC subgroups its own way, and its extension's"
	o << "120 to 142 aren't PSRK's: ${psrk.from_unifac.len} of its subgroups map to PSRK's,"
	o << "${psrk.no_psrk.len} don't."
	o << ''
	o << problems_table(no_groups)
	o << '### Against the second copies'
	o << ''
	o << '| Source | Item | Ours | Theirs | Settled |'
	o << '|---|---|---|---|---|'
	for d in pc.differences {
		o << '| ${md(d.source)} | ${md(d.item)} | ${md(d.ours)} | ${md(d.theirs)} | ${md(d.settled)} |'
	}
	for d in psrk.differences {
		o << '| ${md(d.source)} | ${md(d.item)} | ${md(d.ours)} | ${md(d.theirs)} | ${md(d.settled)} |'
	}
	o << ''
	return o
}

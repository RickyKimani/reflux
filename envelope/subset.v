module envelope

import thermo

// binary_of is a model's binary of components i and j (M12 step 13): the
// model itself with every other component's amount zero, so that a file's
// fluid gives the diagram of two of its compounds on its own parameters,
// its pairs with the others unused. The model is taken for one thread
// first (thermo.for_one_thread), and the binary is for that thread alone.
pub fn binary_of(model thermo.PhaseModel, i int, j int) !thermo.PhaseModel {
	nc := model.components().len
	if i < 0 || j < 0 || i >= nc || j >= nc || i == j {
		return refuse('binary', 'components ${i} and ${j} of ${nc}')
	}
	return subset_of(model, [i, j])
}

// subset_of is a model over the components keep names, in that order, the
// rest absent: binary_of's for any number, for an envelope of a stream that
// lacks some of its fluid's compounds.
pub fn subset_of(model thermo.PhaseModel, keep []int) !thermo.PhaseModel {
	nc := model.components().len
	for k, i in keep {
		if i < 0 || i >= nc || i in keep[..k] {
			return refuse('subset', 'components ${keep} of ${nc}')
		}
	}
	if keep.len == 0 {
		return refuse('subset', 'no components')
	}
	if keep == []int{len: nc, init: index} {
		return model
	}
	return SubsetModel{
		inner: thermo.for_one_thread(model)
		keep:  keep.clone()
		nc:    nc
	}
}

// SubsetModel is a PhaseModel over some of another's components, the rest
// absent.
struct SubsetModel {
	inner thermo.PhaseModel
	keep  []int
	nc    int
}

fn (s SubsetModel) components() []thermo.Component {
	all := s.inner.components()
	return s.keep.map(all[it])
}

fn (s SubsetModel) full(n []f64) []f64 {
	mut f := []f64{len: s.nc}
	for k, i in s.keep {
		f[i] = n[k]
	}
	return f
}

// part is the inner model's state over the kept components.
fn (s SubsetModel) part(st thermo.State) thermo.State {
	return thermo.State{
		t:      st.t
		p:      st.p
		n:      s.keep.map(st.n[it])
		v:      st.v
		z:      st.z
		ln_phi: s.keep.map(st.ln_phi[it])
	}
}

// whole is a kept state as the inner model's, the absent components' ln φ
// 0: nothing of an absent component's is asked of it.
fn (s SubsetModel) whole(st thermo.State) thermo.State {
	return thermo.State{
		t:      st.t
		p:      st.p
		n:      s.full(st.n)
		v:      st.v
		z:      st.z
		ln_phi: s.full(st.ln_phi)
	}
}

fn (s SubsetModel) phase(t f64, p f64, n []f64, root thermo.Root) !thermo.State {
	return s.part(s.inner.phase(t, p, s.full(n), root)!)
}

fn (s SubsetModel) ln_phi_derivs(st thermo.State) !thermo.LnPhiDerivs {
	d := s.inner.ln_phi_derivs(s.whole(st))!
	k := s.keep.len
	mut dn := []f64{len: k * k}
	for a, i in s.keep {
		for b, j in s.keep {
			dn[a * k + b] = d.dn[i * s.nc + j]
		}
	}
	return thermo.LnPhiDerivs{
		dt: s.keep.map(d.dt[it])
		dp: s.keep.map(d.dp[it])
		dn: dn
	}
}

fn (s SubsetModel) phase_label(st thermo.State) thermo.PhaseLabel {
	return s.inner.phase_label(s.whole(st))
}

fn (s SubsetModel) phase_residual(st thermo.State) thermo.PhaseResidual {
	return s.inner.phase_residual(s.whole(st))
}

module thermo

// PureOf is one compound of a Model alone, the others absent: F(T, V, [n])
// is the model's F(T, V, n eⱼ), its derivatives the model's in that
// compound's mole number. A vapour pressure needs the compound alone (M12
// step 14: reflux_psat on CPA, PC-SAFT and a cubic with an EoS/Gᴱ rule);
// a cubic's own is a new cubic of that compound, which keeps its bits.
struct PureOf {
	inner Model
	j     int
	nc    int
}

// pure_of is the j'th compound of m alone.
pub fn pure_of(m Model, j int) !Model {
	nc := m.components().len
	if j < 0 || j >= nc {
		return error('compound ${j} of ${nc}')
	}
	if nc == 1 {
		return m
	}
	p := PureOf{
		inner: m
		j:     j
		nc:    nc
	}
	// A model's branch limits (CPA's and PC-SAFT's floor in T) are its
	// compound's alone too; one without keeps the solvers' own paths.
	if m is Branches {
		return PureOfBranches{p, m}
	}
	return p
}

// PureOfBranches is a PureOf whose model has branch limits.
struct PureOfBranches {
	PureOf
	limits Branches
}

fn (p PureOfBranches) branches(t f64, n []f64) BranchLimits {
	return p.limits.branches(t, p.full(n))
}

fn (p PureOf) full(n []f64) []f64 {
	mut f := []f64{len: p.nc}
	f[p.j] = n[0]
	return f
}

fn (p PureOf) components() []Component {
	return [p.inner.components()[p.j]]
}

fn (p PureOf) min_volume(n []f64) f64 {
	return p.inner.min_volume(p.full(n))
}

// min_volume_at forwards a covolume that depends on T (Wong–Sandler's), or
// is min_volume's.
fn (p PureOf) min_volume_at(t f64, n []f64) f64 {
	return min_volume_at(p.inner, t, p.full(n))
}

fn (p PureOf) volume_function(t f64, n []f64) VolumeFunction {
	return PureVolumeFunction{p.inner.volume_function(t, p.full(n)), p.j}
}

fn (p PureOf) residual(t f64, v f64, n []f64) Residual {
	return pure_residual(p.inner.residual(t, v, p.full(n)), p.j)
}

fn (p PureOf) residual2(t f64, v f64, n []f64) Residual2 {
	r := p.inner.residual2(t, v, p.full(n))
	j := p.j
	return Residual2{
		Residual: pure_residual(r.Residual, j)
		f_tt:     r.f_tt
		f_tv:     r.f_tv
		f_vn:     [r.f_vn[j]]
		f_tn:     [r.f_tn[j]]
		f_nn:     [r.f_nn[j * p.nc + j]]
	}
}

fn pure_residual(r Residual, j int) Residual {
	return Residual{
		f:    r.f
		f_v:  r.f_v
		f_vv: r.f_vv
		f_t:  r.f_t
		f_n:  [r.f_n[j]]
	}
}

// PureVolumeFunction is the model's volume function at n eⱼ.
struct PureVolumeFunction {
	inner VolumeFunction
	j     int
}

fn (f PureVolumeFunction) at(v f64) VolumeDerivs {
	return f.inner.at(v)
}

fn (f PureVolumeFunction) residual(v f64) Residual {
	return pure_residual(f.inner.residual(v), f.j)
}

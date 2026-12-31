// M16's benchmark of PC-SAFT and CPA (steps 5 and 6, criterion 2): that every program timed
// solved the same thing, that the criterion's targets hold, and that the committed report
// shows it. The timings themselves depend on the machine; tools/benchmarks.vsh writes them to
// docs/benchmarks.md.
import benchmarks
import math
import os

// The answers are v0.13.0's: each vapour fraction, the envelope's two extremes, F and its
// derivatives; and FeOS's vapour fractions.
fn test_the_same_answers() {
	f := benchmarks.load_m16()!
	assert f.turns.len >= 3
	for t in f.turns {
		assert t.before.len == 4 && t.now.len == 4 && t.feos.len == 2
		for c in t.before {
			now := benchmarks.m12_case(t.now, c.model, c.kind)
			assert c.error == '' && now.answers.len == c.answers.len && c.answers.len > 0
			for i, x in c.answers {
				// An extreme of the envelope is where a slope is zero, and its points are counted.
				bound := if c.kind == 'envelope' { 1e-6 } else { 1e-9 }
				assert math.abs(now.answers[i] - x) <= bound * math.abs(x), '${c.model} ${c.kind}: ${now.answers[i]} against ${x}'
			}
		}
		beta := benchmarks.m12_case(t.now, 'PC-SAFT', 'pt').answers
		for i, x in benchmarks.m12_case(t.feos, 'PC-SAFT', 'pt').answers {
			assert math.abs(beta[i] - x) <= 1e-6, '${beta[i]} against FeOS ${x}'
		}
	}
}

fn test_criterion_2() {
	f := benchmarks.load_m16()!
	flash := f.times_of('PC-SAFT', 'pt')
	assert flash.now <= 1.25 * flash.feos, '${flash}'
	envelope := f.times_of('PC-SAFT', 'envelope')
	assert envelope.now <= 0.5 * envelope.before, '${envelope}'
	cpa := f.times_of('CPA', 'pt')
	assert cpa.now <= 0.5 * cpa.before, '${cpa}'
	assert math.is_nan(cpa.feos)
	assert benchmarks.m12_us(f.dwsim, 'PC-SAFT', 'pt') > 100.0 * flash.now
}

fn test_the_committed_report_has_the_m16_section() {
	f := benchmarks.load_m16()!
	text := os.read_file(benchmarks.report_path)!
	assert text.contains(benchmarks.m16_section(f))
}

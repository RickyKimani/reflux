// bench_m10b is V's side of M10b's speed (step 12): tools/gen_m10b_bench.py
// builds it as the library is built and runs it between its Python timings.
//
//     v -prod -cc gcc -nocache -cflags -ffp-contract=off -o bench_m10b tools/bench_m10b.v
//     bench_m10b --build           # how it was built, as JSON
//     bench_m10b --text            # the flowsheet timed, for the Python side
//     bench_m10b solve N           # N cold solves, each with its report: {"us": [...]}
//     bench_m10b study N           # N runs of the study, one worker: {"ms": [...]}
import benchmarks
import json2
import os

struct Micro {
	us []f64
}

struct Milli {
	ms []f64
}

fn main() {
	$if !prod {
		eprintln('build with -prod, as tools/gen_m10b_bench.py does')
		exit(1)
	}
	args := os.args[1..]
	if args == ['--build'] {
		println(json2.encode(benchmarks.Build{
			compiler: benchmarks.compiler()
			v:        @VCURRENTHASH
		}))
	} else if args == ['--text'] {
		print(benchmarks.m10b_text() or { fail(err) })
	} else if args.len == 2 && args[0] == 'solve' {
		println(json2.encode(Micro{benchmarks.m10b_solve_us(args[1].int()) or { fail(err) }}))
	} else if args.len == 2 && args[0] == 'study' {
		println(json2.encode(Milli{benchmarks.m10b_study_ms(args[1].int()) or { fail(err) }}))
	} else {
		eprintln('usage: bench_m10b --build | --text | solve N | study N')
		exit(2)
	}
}

@[noreturn]
fn fail(err IError) {
	eprintln(err.msg())
	exit(1)
}

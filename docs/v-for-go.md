# V for Go programmers, as used in this repo

Each section shows Go first, then V, and names the file in this repo where
the V version appears. Written against **V 0.5.3** (`c5e0272`, the commit in
[.v-version](../.v-version)). V is pre-1.0 and changes between releases, so if
something here stops compiling, check `v version` first. A note that names
V 0.5.2 was probed on it and gives the same on 0.5.3, unless it says otherwise.

---

## 1. Toolchain

| You want to…             | Go                     | V                           |
|--------------------------|------------------------|-----------------------------|
| run                      | `go run .`             | `v run .`                   |
| build                    | `go build`             | `v .` (debug) / `v -prod .` |
| test                     | `go test ./...`        | `v -W test .`               |
| format                   | `gofmt -w .`           | `v fmt -w .`                |
| lint                     | `go vet ./...`         | `v vet .`                   |
| docs                     | `go doc thermo`        | `v doc thermo`              |
| add a dependency         | `go get …`             | `v install …`               |
| script a task            | Makefile / shell       | `v run tools/check.vsh`     |

A `.vsh` file is a V script. Top-level statements run in order, and the
`os` module is imported implicitly, so `system_args`, `chdir` and friends
need no prefix. It's how reflux avoids a Makefile that wouldn't work in
nushell or PowerShell. See [tools/check.vsh](../tools/check.vsh).

A script has `os`'s functions without a prefix (`exists`, `new_process`), but not
its types: `struct Job { p &Process }` is "unknown type `Process`". Write `import os`
and `&os.Process`, which works beside the bare functions, or leave the type to be
inferred (`mut jobs := [new_process('v')]`).

A `.vsh` file always runs when V compiles it: `v -o sweep.exe
tools/flash_sweep.vsh` builds `sweep.exe`, runs it once with no arguments,
and keeps it, so `sweep.exe 1000` works afterwards. `go build` never runs
anything. For a script that's slow to run, that first run can be the whole
cost, so write it as a `.v` file with a `main` function when you only want
the binary.

**The big difference:** V compiles to C and then calls a C compiler. On your
machine the only C compiler is the **tcc** that ships inside V (`v doctor`
shows it). tcc compiles very fast but does almost no optimisation. That's
fine while you learn. Before you benchmark anything against DWSIM, install
GCC, Clang or the MSVC Build Tools and build with `v -prod -cc gcc .` (or
`-cc clang`, `-cc msvc`). A `-prod` build is usually much faster.

To see the C that V generates for a file, run `v -o out.c file.v`.
It is a good way to find out what a feature costs.

**Profiling** is built in, where Go has pprof: `v -profile prof.txt -o
prog.exe prog.v` instruments every function, and running the program
writes each one's calls, total and own time. The instrumentation costs about
30 ns a call, so tiny functions look slower than they are, but the call
counts are exact. It's what found M3's slow volume roots (2,200 attraction
evaluations for a binary flash). Two catches:
- With `-prod -cc gcc` the instrumented build of a PH flash crashed, while
  the same program profiled fine under tcc. Profile with tcc and read the
  shares, not the times. (M9 step 11's PFR did profile under `-prod -cc
  gcc`, 24 times slower than its plain build: 9.5 s a solve against 0.39 s,
  with 341 million calls of the bounds-checked index `v_fixed_index`. The
  shares still found what mattered: 93% of the published model's time in
  K(T)'s quadrature.)
- The file's columns are the calls, the time with what the function calls,
  the time in the function itself, the time a call, and the name, so sort
  on the second to find where a solve goes and on the third to find what's
  slow in itself.
- `gc_heap_usage()` reports the GC heap's size and free bytes, which is
  how a leak shows: run the code in a loop, call `gc_collect()`, and see
  whether the heap keeps growing.

**Facts about the build** come from compile-time values: `@VCURRENTHASH`
is V's commit (`c5e0272` here, as `.v-version` pins), while `@VHASH` is
something else. `$if gcc { … } $else $if tinyc { … }` and `$if prod { … }`
say how the program was built; [benchmarks/benchmarks.v](../benchmarks/benchmarks.v)
puts both in the report.

**Running a command:** `os.exec(['gcc', '-dumpfullversion'])` takes the
arguments as an array, like Go's `exec.Command`. The string form,
`os.execute('gcc --version')`, is deprecated because a shell can be
injected through it, so it's an error under `-W`.

**Don't name a module like a vlib one.** reflux's benchmark harness was
first `module benchmark`, the name the roadmap gave it. Its internal test
built, but an external test (`import benchmark`) failed with "redefinition
of function" for every function in it: V's test runner itself imports
vlib's `benchmark`. Go would tell two packages apart by import path. V
resolves the bare name, so the module is now `benchmarks`.

`-W` turns warnings into errors. Use it for tests and CI (see §4 for why).

**`v test` is slower than `go test`, and two settings matter.** Go compiles
each package once and links its tests. V compiles all of `vlib` that a test
uses with it. Each `_test.v` file was a program of its own until 0.5.3, whose
`v test` builds those of one folder and module into one, up to 16, or 32 if
they're the module's own (its name at their top). If that program fails, it
runs them again file by file. A file that sets an environment variable, calls
`exit` or reads `os.args` still runs alone. `VTEST_NO_BATCH=1` turns the
grouping off, and so does `-stats`.
- **Time limit:** since 0.5.3 a test program is stopped after 300 s, grouped or
  not, and reported as failed. `VTEST_TIMEOUT`, or `v test -timeout`, sets
  another in seconds, and 0 is none. A group that's stopped is run again file by
  file. reflux's longest group takes 47 minutes on the laptop, so
  [tools/check.vsh](../tools/check.vsh) sets 5400, and CI 2400. Go's limit is
  ten minutes a package.
- **Jobs:** a build peaks near 1 GB, so `VJOBS=4` is safe on a 14 GiB machine,
  and check.vsh sets it.
- **gcc and the module cache:** with gcc, V 0.5.2's module cache made each
  build about three times slower on Windows: 40 s against 12 s with
  `-nocache` for a small test. Most of the time goes on scanning cached
  objects' dependencies, plus replaying a build the cached path gives up on.
  On Linux it slowed tcc too: 144 s of processor time against 50 s for
  `flowsheet/units_test.v`, and 3.7 GB of memory against 0.5. V 0.5.3's still
  costs twice the time on an empty cache there, and a sixth more on a filled
  one. On Windows it keeps no module cache, for tcc or for MSYS2's gcc:
  `V3_CACHE_TRACE=1` prints why. So check.vsh passes `-nocache` everywhere.

Together they took the gcc check from about 30 minutes to about 6 (382 s,
257 s of it the tests), and the tcc check from about 5 minutes to 2.

**This V reports its own build failures.** When the C it wrote doesn't
compile, V sends a report to bugs.vlang.io: its version, the OS, the C
compiler's name and that compiler's error, with no source. It sends none for a
test or under GitHub Actions, and `V_C_ERROR_BUG_REPORT_DISABLED=1` turns it
off anywhere.

**`-cc tcc` isn't a promise.** When tcc can't build the C, V 0.5.3 warns
("tcc compilation failed (…), falling back to …") and builds it again with gcc,
even when `-cc tcc` was asked for by name. So a check that's meant to show that
something builds under tcc has to look for that warning.

**Gotcha: `v fmt -w` rewrites a file that doesn't parse.** `gofmt` refuses
one. A single quote in `'a code the test doesn't know'` ended the string
early, and `v fmt -w` reformatted what it made of the rest: the string's tail
became a label and a stray name, and three lines after it, a comment and a
declaration, were gone. Compile before formatting, or format with `-verify`
first.

**Gotcha: `v fmt` adds an import for a name that's a module's.** Like
`goimports`, it imports a module that a file uses without importing: write
`math.sqrt(2.0)` and `import math` appears. It goes by the name alone, so a
test that called `builtin.find(...)` on a constant defined in another test
file (and not this one) got `import builtin`, V's own built-in module, and
the build then failed with "module 'builtin' is imported but never used",
which says nothing about the missing constant. Name a constant so that it
can't be taken for a module, and read an error about an import you never
wrote as a name that isn't defined.

A `.vsh` script inside the project can import the project's own modules,
just as a program can. [tools/import_chemsep.vsh](../tools/import_chemsep.vsh)
is a 30-line script around `import components.chemsep`. Go would need a
`cmd/` package to do the same.

**Windows gotcha: keep the project path short.** tcc puts temporary files
with long names next to the output. In a deeply nested folder it fails with
`could not write … .o: No such file or directory`, then tries to fall back to
gcc, which you don't have. A path like `C:\Users\Ricky\dev\reflux` is fine.

**Windows gotcha: Smart App Control can refuse V's programs.** It judges
each unsigned program as it starts, and V reports a refusal as
`failed CreateProcess ...: The operation completed successfully`, which
reads like a bug in V. PowerShell gives the real reason: "An Application
Control policy has blocked this file". To see what was refused, read the
`Microsoft-Windows-CodeIntegrity/Operational` event log, events 3033 and
3077. On 2026-11-02, V's cached `vfmt.exe`, `vvet.exe` and `vtimeout.exe`
were refused, so `v fmt` and `v vet` couldn't run, and now and then so was
a test program just built, though the next build of it ran. Anything that
runs tests in a loop has to tell that refusal from a failed test.

---

## 2. Modules and visibility

```go
// Go: package name ≠ path; capital letter = exported
package thermo
func Solve() {}   // exported
func check() {}   // private
```

```v
// V: directory name = module name; `pub` = exported
module thermo
pub fn solve_tp() {}  // exported
fn check_tpn() {}     // private
```

- Every file in `thermo/` starts with `module thermo`. There is no
  `github.com/...` import path. `import thermo` is resolved relative to the
  folder that holds `v.mod`.
- Naming is **enforced**: functions and variables are `snake_case`, types are
  `PascalCase`. A function called `Solve` is a compile error.
- **Selective import:** `import thermo { Component, CubicKind }` lets you
  write `Component{…}` instead of `thermo.Component{…}`. See [demo.v](../demo.v).
- **The version, from `v.mod`:** `@VMOD_FILE` is the text of the nearest
  `v.mod`, filled in when the module compiles, and `v.vmod`'s `decode` reads
  it. So `flowsheet.version()` ([flowsheet/report.v](../flowsheet/report.v))
  keeps no second copy of the number. Go would take it from `-ldflags -X` or
  `debug.ReadBuildInfo`.
- **A module in a subfolder** is named by its folders from `v.mod`'s,
  joined by dots, as a Go import path ends in the package's directory:
  `water/if97/` holds files that start `module if97`, imported as
  `import water.if97` and called as `if97.state_pt(…)`. The parent module's
  tests can import it ([water/if97_95_test.v](../water/if97_95_test.v)), as
  long as it imports nothing of the parent's, and `v test water` runs both
  folders' tests.
- **Helpers that several test files share** go in such a submodule, since
  each test file builds alone (§9): `columns/idealised/` holds the test-only
  phase models that `columns`' three test files use, where a non-test file
  in `columns` would have made them part of the library, with notices for
  every function its own build doesn't call.
- Struct fields have visibility sections instead of per-field capitals:

```v
pub struct Cubic {
pub:          // readable outside the module, not writable
	kind CubicKind
mut:          // writable inside the module only
	cache f64
pub mut:      // readable and writable from anywhere
	note string
}
```

---

## 3. Immutability by default

```go
x := 1.0
x = 2.0          // fine in Go
```

```v
x := 1.0
x = 2.0          // compile error: `x` is immutable
mut y := 1.0
y = 2.0          // fine
```

The same applies to function arguments. To mutate an argument, **both** the
callee and the caller have to say so, which makes the call site honest:

```v
fn scale(mut v []f64, k f64) { for mut x in v { x *= k } }
scale(mut volumes, 1e6)
```

`LU.solve_into(b, mut x)` in [numeric/lu.v](../numeric/lu.v) is the pattern
for iterations: the caller owns `x`, says `mut` at the call, and the solve
writes into it instead of allocating a new slice on every Newton step.

**Only arrays, maps, structs, interfaces and pointers can be `mut`
arguments.** `fn set(mut s string)` is refused ("mutable arguments are only
allowed for arrays, interfaces, maps, pointers, structs or their aliases"),
and so is a `mut` f64 or int. Go has no `mut` at all, and would pass a
`*string`; V's message says to return the value instead. The integrators'
stage helper, which says why an evaluation failed, returns the reason as a
string, '' where it's fine (`ode_stage` in
[numeric/dopri5.v](../numeric/dopri5.v)).

`for mut x in arr` changes the elements in place. In Go, `for _, x := range arr`
gives you a **copy**, which is a classic bug. V's `for mut` does what it
looks like it does. See `cubic_real_roots` in [numeric/cubic.v](../numeric/cubic.v).

V also has no shadowing. Redeclaring `x` in an inner block is a compile
error ("redefinition of `x`"), which removes another family of Go bugs.
Two relatives of that rule:
- A variable can't take the name of the module it's in: `components`
  inside module `components` is an error.
- A local named like a module-level const is a warning, and so an error
  under `-W`. A test const `db` clashed with the `db` inside
  `components.load` this way.
- A loop's variable counts as well: `for c in comp` inside
  `for name, c in cases` is "redefinition of value iteration variable `c`".
  Go would quietly shadow the outer `c`.
- A parameter can't take an imported module's name either:
  `fn csv_names(components []string)` in a file that imports `components` is
  "duplicate of an import symbol".
- A local named like a builtin function is a notice, "variable `free`
  shadows a function declaration": V's `free()` is builtin. A column's count
  of free draws became `unfixed` (probed; M7 step 6).
- A method named `free` must take no arguments ("`.free()` methods should
  have 0 arguments"): V reserves the name for its manual memory management,
  whatever the type. Go has no such word. The flowsheet fuzzer's
  `Sheets.free(k)` became `drop` (probed; M10b step 9).

**Closures capture explicitly, and by value.** A Go closure silently
captures variables by reference, so a loop variable or a later assignment
can change what it sees. A V closure must list what it uses, and it gets a
copy taken when the closure is created:

```v
mut x := 1.0
f := fn [x] () f64 { return x }   // without [x]: compile error
x = 5.0
f()                               // 1.0, not 5.0
```

[numeric/integrate_test.v](../numeric/integrate_test.v) passes closures
like this to the quadrature.

**A closure is never freed.** Go's closures are ordinary garbage. V's
aren't: each one keeps a few hundred bytes for the life of the program. A
probe made 2 million closures in a loop, and the heap grew by 660 MiB per
2 million. The same values boxed as an interface stayed at the same size,
because the GC reclaims those. That's harmless in a test or a one-off
call, but not in code a solver runs a million times. Until M3 step 10 every
PH flash leaked 18 KB that way. So reflux's solvers take an interface, the
way Go's `sort.Sort` takes a `sort.Interface`, and callers pass a struct
with one method:

```v
// numeric/functions.v
pub interface Function {
	at(x f64) f64
}

// thermo/cubic.v: the struct carries what a closure would have captured
struct CriticalB {
	s f64
	m f64
}

fn (e CriticalB) at(b f64) f64 { … }

b := numeric.bisect(CriticalB{s, m}, 1e-6, 0.3)!
```

As in Go, a type satisfies an interface just by having the methods; there's
no `implements`. A struct that already has a method of the right name and
signature can be passed as it is: `flash.StateFlash` has
`eval(x, mut f, mut jac)`, which makes it a `numeric.System`.

The leak hides in small places: a comparator for `sort_with_compare` that
captures (`fn [cycles] (a &int, b &int) int`), a predicate passed to a
helper (`fn [k] (i int) bool`), a local helper (`feedish := fn [sp] ...`).
M10b's step 9 found five, which ran on every load or solve: planning's tear
search sorted its cycles with one, once per block, so 5,000 solves of one
flowsheet held 900 KiB more at the end than after the first 500 (about 140
bytes a solve). Sorting keyed structs with a plain function
(`keyed.sort_with_compare(shorter_cycle)`), passing a list (`?[]int`)
instead of a predicate, and passing what was captured as an argument kept
it flat. `grep -rn "fn \["` lists every capturing closure. A `fn (x int)
bool { ... }` with no capture list is a plain function, and costs nothing
(probed: 200,000 of each passed in a loop held 0 KiB and 22.7 MiB).

`mut` in the capture list doesn't change this: `fn [mut n] () { n++ }`
increments the closure's *own* copy, and the outer `n` stays where it was.
To share state the way a Go closure does, capture a reference:

```v
struct Counter {
mut:
	n int
}

mut calls := &Counter{}
f := fn [mut calls] (x f64) f64 {
	calls.n++ // the pointer is copied; the Counter it points to is shared
	return x * x
}
```

[numeric/integrate_test.v](../numeric/integrate_test.v) counts function
evaluations this way. My first version captured an `int` and counted zero.

**Immutable, but not what it points to, by halves.** A struct whose field is
a pointer under `mut:` can reach through it from an immutable receiver, as a
Go method on a value receiver changes what a pointer field points at. But V
lets only a `mut` method through: probed in V 0.5.2,

```v
struct Section {
mut:
	log &Readings = &Readings{}
}

fn (s Section) record(x Reading) {
	s.log.add(x)       // fine: add is `fn (mut r Readings) add(...)`
	s.log.list << x    // refused: "`s` is immutable"
}
```

`numeric.brent` takes `at(x f64) !f64`, with no `mut`, so M8's spec passes
it a struct holding `&Solver` whose `at` calls the solver's `mut` methods
([flowsheet/spec.v](../flowsheet/spec.v)). A `Section`'s readings are shared
with the sections made from it the same way, one `&Readings` between them
([flowsheet/section.v](../flowsheet/section.v)).

The other way through is a `mut` copy of the pointer, and the field needn't
be under `mut:` at all: probed in V 0.5.2,

```v
@[heap]
struct Work {
mut:
	n int
}

struct Model {
	w &Work
}

fn (m Model) bump() {
	m.w.n++        // refused: "field `w` of struct `Model` is immutable"
	mut w := m.w
	w.n++          // fine: the copy is mut, and it points where m.w does
}
```

So `mut` is checked on the path you write, not on what it reaches. The γ–φ
model keeps its workspace this way: `GammaPhi`'s methods take it
immutably, as `thermo.PhaseModel` asks, and `mut w := g.workspace()` gives
them the `&GammaWork` that one flash's copy holds
([thermo/gamma_phi.v](../thermo/gamma_phi.v), M6 step 5).

---

## 4. Errors and options: `!T`, `?T`, and `or {}`

This is the feature you'll use most, and it's where V differs most from Go.

```go
// Go
func SaturationPressure(m Model, t float64) (float64, error) {
	if t >= tc {
		return 0, fmt.Errorf("T above Tc")
	}
	...
}
p, err := SaturationPressure(eos, 350)
if err != nil {
	return 0, err
}
```

```v
// V: `!f64` means "an f64 or an error"
pub fn saturation_pressure(m Model, t f64) !f64 {
	if t >= c.tc {
		return error('T above Tc')
	}
	...
}
p := thermo.saturation_pressure(eos, 350.0)!           // propagate (Go's `return err`)
p := thermo.saturation_pressure(eos, 350.0) or { 0.0 }  // fall back to a default
p := thermo.saturation_pressure(eos, 350.0) or {       // handle it; `err` is in scope
	eprintln(err)
	return
}
```

- **You can't silently drop a Result.** Using the value of a `!` function
  without `!` or `or {}` is a compile error. Calling one as a bare statement,
  `f()`, is only a *warning*. Build and test with `-W`, which
  turns warnings into errors. Go lets you write `p, _ := …` without any
  complaint.
- `!` with no type (`fn check() !`) is Go's `func check() error`. See
  `Component.check` in [thermo/component.v](../thermo/component.v).
- **Several values or an error** is `!(A, B)`, Go's `(A, B, error)`, and
  `a, b := f()!` unpacks it. `overlapping_split` in
  [sweep/sweep_internal_test.v](../sweep/sweep_internal_test.v) returns
  `!(Point, thermo.Model, flash.FlashResult)`.
- **`none` is a keyword,** so it can't name a variable: `none :=
  quantity.Dim{}` is "non-name `none` on left side of `:=`". Go's `nil` is
  only predeclared, and can be shadowed; V's `none` can't. M9 hit it twice,
  naming a pure number's dimension, and calls it `pure`.
- **A keyword can name a field but not a variable:** `struct Read { as
  int }`, `Read{as: 2}` and `r.as` compile, and so does a parameter
  `fn f(as int)`, but `return as` is "unexpected keyword `as`": a
  name read on its own is parsed as the keyword. M14 step 3 calls the field
  `kind` (probed in V 0.5.2).
- **`?T` is an Option**: a value or `none`, with no error message. Use it
  when "nothing here" is a normal answer, not a failure. `liquid_volume` in
  [thermo/model.v](../thermo/model.v) returns `?f64`, and `none` there
  means "the liquid branch doesn't reach this pressure". `or {}` chains read
  naturally:

```v
v := liquid_volume(m, t, p, n) or { vapor_volume(m, t, p, n) or { return no_root(t, p) } }
```

- Map lookups use the same form, in place of Go's `v, ok := m[k]`:
  `want := book[kind] or { panic('missing') }`.
- **Option fields.** A struct field can be `?f64`. Leave it out of the
  literal and it's `none`; assign a plain `f64` and it's set. Read it with
  `or`. Go would use a `*float64` (and risk a nil dereference) or a
  separate `HasDhf bool`. See `IdealGas` in
  [thermo/ideal.v](../thermo/ideal.v):

```v
pub struct IdealGas {
	cp  CpForm @[required]
	dhf ?f64   // ΔH°f, J/mol, if known
}

ig := thermo.IdealGas{ cp: form }        // dhf is none
dhf := ig.dhf or { 0.0 }                 // a value either way
```
- **Option parameters.** A parameter can be `?f64` too: it takes a plain
  `f64` or `none`, and passes straight into an Option field, where Go would
  take a `*float64`. [water/iapws95.v](../water/iapws95.v)'s
  `fluid(dhf ?f64, s0 ?f64)` (M5a) is called `fluid(-241814.0, 188.724)`
  where the data has water's formation values, and could be `fluid(none,
  none)` where it hasn't. Probed under tcc and gcc.
- **An Option field of interface type refuses a pointer.** With
  `struct Holder { shape ?Shape }` and `m := &Sq{2.0}`, `Holder{shape: m}`
  is "cannot assign a pointer to option struct field", though a plain
  `Shape` field takes `m` as Go's interface would. Convert first:
  `Holder{shape: Shape(m)}`. M12's `eos/flash_test.v` keeps a fluid's
  `helm ?thermo.Model` so (probed, M12 step 5).
- **An Option of an interface works as a field**, `m ?thermo.Model`, set
  from a plain value and read with `m := s.m or { … }`, where Go would use
  a nil interface. `flash.StepBack` (M5a) holds the model a search may ask
  whether it has a state at a T, and its zero value has none. Built and run
  under tcc and gcc ([flash/step_back_internal_test.v](../flash/step_back_internal_test.v)).
  M6's cast, `?thermo.Model(fl.model)`, passed `v -check` and failed in C:
  a field set by assignment is the form that builds.
- **Typed errors** (Go's `errors.As`): make a struct that embeds `Error`
  and implements `msg()`, then test it with `is`:

```v
pub struct InputError {
	Error            // embedded: supplies default msg() and code()
pub:
	what  string
	value f64
}

pub fn (e InputError) msg() string {
	return 'invalid ${e.what}: ${e.value}'
}

thermo.new_cubic(.pr, [broken]) or {
	if err is thermo.InputError { /* … */ }
}
```

  Inside the `if err is …` branch, `err` *is* that type, so its own fields
  can be used without a cast. A failed lookup's `LookupError` carries the
  closest names, so a caller can offer them, not just print the message
  ([components/database.v](../components/database.v)):

```v
rec := db.find('watr') or {
	if err is components.LookupError {
		println(err.suggestions[0]) // Water (7732-18-5)
	}
	return
}
```

- **Spreading a smart-cast value works since V 0.5.3.** Inside `if err is
  UnitError`, `UnitError{...err, suggestions: s}` is a copy with new
  suggestions, as `unit` in [quantity/quantity.v](../quantity/quantity.v)
  writes it. V 0.5.2 compiled it and copied nothing. It also filled an
  interface variable with garbage from `m = Mix{...base, pairs: p}`, which M5b's
  file reader met ([flowsheet/file.v](../flowsheet/file.v)), and which is right
  now.

- **Wrapping** (Go's `fmt.Errorf("…: %w", err)`):
  `f() or { return error('loading ${path}: ${err}') }`. See `number` in
  [demo.v](../demo.v). V doesn't keep an error chain the way `%w` does.
  You get the message, not something you can unwrap.
- `or {}` blocks that have to produce a value can end in `exit()`,
  `panic()` or any function marked `@[noreturn]`.
- **Gotcha: inside `or {}`, `err` is the error,** even when the function has
  a parameter called `err`. Go names its error variable yourself, so the clash
  can't happen. M10a's `reflux_free(id i64, err &char, err_len i32)` wrote
  `remove(id) or { return fail(code, err, err_len, err.msg()) }`, and V took
  both `err`s for the error: "cannot use `IError` as `&char`". The parameter
  is `buf` now ([capi/capi.v](../capi/capi.v)).
- **An `or` block can't follow a `match` whose arms are Results.**
  `match which { true { half(x) } false { third(x) } } or { -1 }` is
  refused, and oddly: "unexpected `or` block, expression of type `!int` is
  not an Option or a Result". Each call takes its own `or`, as the PFR's
  choice of integrator does ([reactors/pfr.v](../reactors/pfr.v)), or the
  `match` yields plain values from calls that already handled theirs.
- **An error can carry an integer:** `error_with_code('…', k)`, read back
  by `err.code()` in the caller's `or`, where Go would define an error type
  with a field. `numeric`'s QR refuses a parameter the data don't determine
  that way, and `least_squares` passes its index on, which a fit turns into
  the parameter's name ([numeric/least_squares.v](../numeric/least_squares.v),
  M8 step 11).
- **An `or` block's value is the call's type,** so Go's `v, err := f()`,
  keeping the error to look at, has no `e := f() or { err }`: that's "wrong
  return type `IError` in the `or {}` block, expected `numeric.QpSolution`".
  A test that expects an error takes it in an `if`'s `else`, where `err` is
  in scope:

```v
if _ := qp(p) {
	assert false, 'solved'
} else {
	assert err is QpError && (err as QpError).kind == .infeasible, err.msg()
}
```

  ([numeric/qp_test.v](../numeric/qp_test.v); V 0.5.2, M8 step 9.)
- **A function returns `!T` or `?T`, never both.** Go's `(T, bool, error)`
  has no V spelling: `fn f() !?int` is refused ("the type must be Option or
  Result"). Pick the one the caller acts on. The consistency check's search
  for where a rate is zero returns `?[]f64`, none where it isn't zero
  anywhere, and takes a rate it can't evaluate there as NaN, which ends the
  search the same way ([equilibrium/consistency.v](../equilibrium/consistency.v)).
- **A `!` leaves a `mut` argument half written,** as Go's `return err` does
  a slice, but it's one character and easy to read past: `out[i] = half(x)!`
  over [4, 3, 8] into [9, 9, 9] fails and leaves [2, 9, 9]. So whatever says
  that a cache holds a value is cleared before a fill that can fail, and
  set after it. `activity.eval` kept the last T through a refusal, and gave
  wrong ln γ at that T from then on ([activity/model.v](../activity/model.v),
  corrected after M6 step 3).
- **`x0.map(it.clone())` of an immutable `[][]f64` still counts as
  aliasing it.** Assigning to an element of the copy is refused: "`x`
  aliases mutable data from an immutable value, clone it first", though
  every row was cloned. Building the copy row by row passes. Probed in V
  0.5.2:

  ```v
  fn grow(x0 [][]f64) [][]f64 {
  	mut x := x0.map(it.clone()) // refused at x[0] = …
  	mut y := [][]f64{}
  	for row in x0 {
  		y << row.clone() // fine
  	}
  	y[0] = [9.0]
  	return y
  }
  ```

  The three-phase split builds its phases this way
  ([flash/multi.v](../flash/multi.v), M6 step 7).
- **A loop variable can't take a parameter's name.** `for x in xs` inside a
  function whose parameter is `x` is refused, "redefinition of value
  iteration variable `x`", where Go would shadow it. Name it otherwise.
- **An array of Options needs every element cast.** A function's return
  and a struct field turn `Kind.pr` into `?Kind` by themselves, but an array
  literal takes its type from its first element and converts nothing after
  it. Probed in V 0.5.2:

  | Literal | |
  |---|---|
  | `[Kind.pr, none]` | refused: "cannot use `?void` as `Kind`" |
  | `[?Kind(none), Kind.pr]` or `[?Kind(none), .pr]` | refused: "cannot use `Kind` as `?Kind`" |
  | `[?Kind(none), ?Kind(.pr)]` | fine |

  The γ–φ tests run each pure liquid with the ideal gas and with PR as
  `for vapour in [?thermo.CubicKind(none), ?thermo.CubicKind(.pr)]`
  ([components/gamma_phi_test.v](../components/gamma_phi_test.v), M6 step 5).
- **A `match` can't yield a Result for one `or {}` after it.** In Go a
  switch's arms assign `v, err` and one `if err != nil` follows. In V,
  `y := match k { 1 { f(1) } else { f(-1) } } or { 0 }` is refused: each
  arm's `f` needs its own `or {}` or `!`, and the `or` after the match has
  nothing to handle ("expression of type `!int` is not an Option or a
  Result"). Put the dispatch in a function that returns `!T`, each arm
  `return f(…)!`, and handle that call once (probed in V 0.5.2;
  `state97` in [water_command.v](../water_command.v)).
- **There's no Result of an Option.** `fn find(x int) !?int`, Go's
  `(*int, error)`, is refused: "the type must be Option or Result", and its
  `return ?int(none)` "cannot use `?int` as type `!?int`" (probed in V
  0.5.2). Return the Option and an error code as a tuple, or make "none" a
  value of its own: `database_or_default` in
  [capi/flowsheet.v](../capi/flowsheet.v) returns `(?Database, i32)`.
- **A `!= none` check unwraps the Option in its branch.** After
  `if o != none { … }`, `o` is its value inside the braces, as after
  `if v := o { … }`, so `o or { … }` there is refused: "cannot use `or {}`
  block on non-option variable `o` (it was already unwrapped … by an
  earlier none check)". Go's `if p != nil` changes no type. Use `o` as the
  value, or test with `if v := o` and keep `o` an Option (probed in V 0.5.2;
  `proto_solve` in
  [spike/python_units/proto/proto.v](../spike/python_units/proto/proto.v),
  M10b step 0).
- **Never turn a Result into an Option with `o = f() or { none }`.** Go
  has no such step; in V 0.5.2 it compiles only as an assignment to an
  existing `?T` (`x := f() or { none }` is refused: "must provide a value
  of type"), and then it's wrong. When `f` fails, `o` holds an empty error,
  not `none`: `o or { g()! }` then returns that error from the function
  instead of running its block, and the error's `msg()` panics, "interface
  method IError.msg not implemented" (its `type_name()` is `''`). For an
  `int` the C doesn't compile at all. Write `if v := f() { o = v }`.
  Found in M12 step 14: `flash`'s stability test, whose extrapolated trial
  had no state on CPA, made a PT flash fail with that error, and Python
  exit with no traceback. Probed in a 25-line program, tcc and gcc alike.

- **Don't pass an unwrapped `?&T` straight to a call.** `outline(s.state()?)`,
  where `state` returns `?&A`, compiles and hands `outline` a pointer to
  something else: a field that's 7 reads 141496288, and may crash. Go has
  nothing like it, since a pointer and an error come back apart. Name it
  first, `a := s.state()?`, or unwrap it by `or { return }`; a `!&T` with `!`
  is right as well. Tcc and gcc alike (a probe, V 0.5.3; found as an access
  violation in [service/loops_test.v](../service/loops_test.v), M16 step 7).

---

**A Result isn't a value you can hold.** Go's `(T, error)` pair can sit in
a map or a slice; V's `!T` can't. Probed (M12 step 6): a map literal
`{'case': ge_cubic(...)}` of calls returning `!GeCubic` is a compile error
at every entry, "should have either an `or {}` block, or `!` at the end".
To test many calls that should each fail, hold the calls, not their
results: [mixing/ge_cubic_test.v](../mixing/ge_cubic_test.v)'s `Try`
struct has a name and a `fn () !GeCubic`, each a closure capturing what it
needs (`fn [srk, nrtl] () !GeCubic { return ge_cubic(srk, nrtl, .hv) }`),
and the loop runs `if m := tr.make() { … } else { … }`. Closures are fine
in a test; it's per-flash code that mustn't make them (§3).

**A `match` as one of several returned values** type-checks and then doesn't
build: `return match m { .t { a } else { b } }, ''` gives C that gcc and tcc
both refuse, "incompatible types when returning type 'double' but
'multi_return_double_string' was expected". `v -check` says nothing, so only a
build finds it. An `if` in the same place is fine. Put the match in a local
first (a probe, V 0.5.3; `held_value` in
[flowsheet/variables.v](../flowsheet/variables.v), M13 step 13).

## 5. Interfaces vs sum types

V has both, and reflux uses each where it fits.

**Interfaces** work as in Go: a type satisfies one implicitly by having the
methods. `Model` in [thermo/model.v](../thermo/model.v) is an interface
because the set of models is *open*: CPA, PC-SAFT or a wrapper someone
writes later must plug in without editing `thermo`.

```v
pub interface Model {
	components() []Component
	min_volume(n []f64) f64
	volume_function(t f64, n []f64) VolumeFunction // itself an interface
	residual(t f64, v f64, n []f64) Residual
	residual2(t f64, v f64, n []f64) Residual2
}

pub fn solve_tp(m Model, t f64, p f64, n []f64, root Root) !State
```

`Cubic` never says `implements Model`. Passing a `Cubic` to `solve_tp`
compiles because it has the five methods. Inside a function, `if m is Cubic`
checks the concrete type and smart-casts `m`, like a Go type assertion.

**An interface can ask for fields, not only methods**, which Go's can't.
`Unit` in [flowsheet/unit.v](../flowsheet/unit.v) has `name string`, so
every unit needs that field, and `u.name` works on the interface value with
no getter.

**In an array literal, the first element sets the type.** Go says
`[]Unit{mixer, valve}`. V says `[Unit(mixer), valve]`: cast the first
element, and the rest convert to it. Casting a later one instead,
`[mixer, Unit(valve)]`, is a compile error, since the array is then a
`[]Mixer`.

**An `if` expression can yield several values,** where Go has no `if`
expression at all. `return if r.beta == 1.0 { full, empty } else { empty, full }`
in [flowsheet/drum.v](../flowsheet/drum.v) returns a `(Stream, Stream)`. As
in Go, there's no tuple to hold them: `t := pick()` is a compile error for a
function returning two values.

**Nor can an array hold them.** Probed: `[]([]f64, f64){}` is accepted as a
type, but no expression has it, since `([1.0], 2.0)` is "expression
evaluated but not used", and appending each value is "cannot append `[]f64`
to `[]([]f64, f64)`". Name a struct instead, as Go would: `At{x, t, v}`
holds DWSIM's γ by state in
[components/dwsim_activity_test.v](../components/dwsim_activity_test.v).

**An interface can hold an interface.** `Translated` in
[thermo/translated.v](../thermo/translated.v) has a field `inner Model` and
implements `Model` itself, by evaluating `inner` at a shifted volume. So
`thermo.translate(thermo.translate(eos, c1)!, c2)!` is a valid model, and
`solve_tp` can't tell it from a cubic. It's the same decorator pattern as
wrapping an `io.Reader` in Go.

**An interface can embed another, `mut` methods and all,** as Go's can, and
a value of the bigger one passes where the smaller is asked: probed, a
`mut o Ode` parameter took a `StiffOde`, and the calls made through it
reached the caller's struct. `numeric.StiffOde` is `Ode` with a Jacobian,
so `rodas4` hands its problem to the first-step code it shares with
`dopri5` ([numeric/ode.v](../numeric/ode.v)).

**A value held as one interface can be asked whether it has another's
methods,** as Go's `if w, ok := u.(Warm); ok` asks. In V it's `is`, the
same word as for a concrete type:

```v
fn run(u Unit) string {
	name := u.name
	if u is Warm {
		return '${name}, from its last answer: ${u.calculate_from(1, 7)}'
	}
	return '${name}: ${u.calculate(1)}'
}
```

Probed under tcc and gcc: a `Unit` whose struct also has `calculate_from`
took the first branch, and one without it the second. Inside the branch `u`
*is* a `Warm` and no longer a `Unit`, so `u.name` there is an error ("type
`Warm` has no field named `name`"), where Go keeps `u` and gives you `w`
beside it: take what you need from the first interface before the test.
M8's optional interface for a unit that can start from its last answer
(D6) rests on this. A test against a concrete type works the same way, and
is what the PFR uses to keep Wilke's viscosities
([reactors/pfr.v](../reactors/pfr.v)): `if visc is Wilke { … } else { … }`
as an expression, with statements and a `!` call in its branches.

**But not to an interface that embeds another, for the embedded methods.**
With `interface Resumes { Warm; resumes() bool }`, `if u is Resumes {
u.calculate_from(…) }` compiles, and then the C compiler stops: V 0.5.2
writes the call as `Unit__calculate_from`, a function it never wrote
("implicit declaration of function"; tcc's "unresolved reference"). Probed
with three interfaces and one struct. Go's type assertion reaches embedded
methods like any other. So `flowsheet.Resumes` has a method of its own,
`resume`, which a column's answers by calling its `calculate_from`
([flowsheet/warm.v](../flowsheet/warm.v), M7 step 8).

**An interface can hold a pointer, and sees what's done to its target
later,** as a Go interface holding a `*T` does. Boxing a struct value as an
interface copies it to the heap, every time; boxing a pointer doesn't.
Probed in V 0.5.2:

```v
lin := &Lin{a: 1, b: [0.0]}
f := Fun(lin)    // boxed once
lin.a = 3        // f.at sees it: no new box, nothing allocated a call
```

`thermo.CubicWork` keeps one volume function boxed this way and moves it
to each composition in place, where `volume_function` boxed a new struct
every call: 704 of the 944 bytes `solve_tp` allocated
([thermo/work.v](../thermo/work.v)). And `if mut w := s.work { … }` on an
Option field of type `?&T` gives the reference itself, to call its `mut`
methods.

**An adapter struct is how every type of one interface gets another's
methods,** as in Go, where you can't add methods to an interface either.
`thermo.VolumeRoots` holds a `Model` and has `PhaseModel`'s five methods
([thermo/phases.v](../thermo/phases.v)). It's boxed once, when it's made,
and a call through it allocates nothing (probed: 0 bytes in 10,000 calls).
Methods on `Cubic` itself would have boxed a `Cubic` as a `Model` in every
call, to pass it on to `solve_tp`.

**A type assertion to a type that can't be in the interface is refused,** as
Go refuses both `x.(Cubic)` and `case Cubic:` where `Cubic` hasn't x's methods.
V 0.5.2 let `p as Cubic` through, and it returned a zero `Cubic` with no panic
(found in M6 step 4, when `Fluid.model` became a `PhaseModel`); 0.5.3 makes
that a compile error, as `p is Cubic` was. After changing a field's interface
type, still build the tests: M6 met a conversion to another interface that
passed `v -check` and failed in C.

**A method with a value receiver can still count its calls,** through a
pointer field. `numeric.Function` is `at(x f64) f64`, with no `mut`, so a
wrapper that counts evaluations can't increment a field of its own. It
holds `n &int` instead, and writes `unsafe { (*f.n)++ }`
([spike/eq16/spike.v](../spike/eq16/spike.v)). In Go you'd give the method
a pointer receiver and pass `&counter`; V's interface would then need
`mut` on the method and on every parameter that takes it.

**Sum types** are what Go lacks: a *closed* set of variants, checked by the
compiler. `Alpha` in [thermo/alpha.v](../thermo/alpha.v) is one, because the
module owns the full list of α functions:

```v
pub type Alpha = InvSqrtTr | Prsv | Soave | Unity

pub fn (a Alpha) eval(tr f64) (f64, f64) {
	match a {
		Unity { return 1.0, 0.0 }
		Soave { /* here `a` is a Soave, so a.m works */ }
		...
	}
}
```

- `match` must cover every variant (or have an `else`). Add `Twu{…}` and the
  compiler lists every `match` that still needs a branch. A Go type switch
  would compile and silently fall through.
- Variants carry their own data (`Prsv{kappa0, kappa1}`), and you can store
  a mix of them in one array: `alphas []Alpha`, one per component.
- You can define methods on the sum type itself. Go can't put methods on
  an interface.
- `match` and `if` are **expressions**, so they can return a value. Go has
  no ternary, but V's `x := if c { a } else { b }` does the same job. They
  can return several, too: `c2, c3 := if truncated { 0.0, 0.0 } else { a.c2, a.c3 }`
  (`MathiasCopeman` in alpha.v).
- **One branch can take several variants**, `Soave, Prsv, MathiasCopeman { … }`,
  like a Go `case A, B:`. There's no smart cast in such a branch, since `a`
  could be any of them, so it stays an `Alpha`. That's enough for `eval`,
  which only calls `a.root(tr)` there.
- **Don't test further inside a shared branch of an interface.** With
  `match u { Mixer, Drum { if u is Drum { u.label } } }`, `u` an interface, V
  0.5.3 checks it and then writes C that casts `u` to a `Mixer` first and to a
  `Drum` from there: tcc and gcc both refuse it ("`main__Mixer` has no member
  named `_object`"). One branch for each type builds and runs (probed in M13's
  step 0, `spike/m13/chain`). A report to make upstream.

Rule of thumb: interface when others will add implementations, sum type
when you own the list and want the compiler to check you've handled every
case.

**The standard library uses sum types too.** In `encoding.xml`, a node's
children are `[]XMLNodeContents`, where
`XMLNodeContents = XMLCData | XMLComment | XMLNode | string`. Go's
`encoding/xml` decodes into tagged structs instead. Walking the tree in
V is a `match` that must say what to do with each kind. The ChemSep
importer ([components/chemsep/chemsep.v](../components/chemsep/chemsep.v))
keeps elements, skips comments and formatting whitespace, and turns
anything else into an error, so stray text can't be ignored by accident:

```v
for c in node.children {
	match c {
		xml.XMLNode { out << c }
		xml.XMLComment {}
		string { if c.trim_space() != '' { return error('stray text') } }
		xml.XMLCData { return error('unexpected CDATA') }
	}
}
```

Two `encoding.xml` behaviours shaped the importer:
- it rejects a `<` inside an attribute value, which ChemSep's files have
  43 of;
- it reads a 3.8 MB file in about 1.5 s under tcc. That's fine for an
  importer that runs only when the data changes, which is why reflux loads
  its own TOML at run time instead.

---

## 6. Enums

```go
type CubicKind int
const ( VdW CubicKind = iota; RK; SRK; PR )
cubic.New(cubic.PR, comps)
```

```v
pub enum CubicKind { vdw rk srk pr }
thermo.new_cubic(.pr, comps)!       // the type is inferred, so `.pr` is enough
kinds := [CubicKind.vdw, .rk, .srk, .pr]  // name it once, then shorthand
```

A `match` on an enum is exhaustive too. See `CubicKind.consts()` in
[thermo/cubic.v](../thermo/cubic.v).

Forget to name the type in an array literal, as in `for kind in [.pr, .srk]`,
and the error is misleading: `cannot use int as thermo.CubicKind`. Nothing
tells V which enum `.pr` belongs to, so the elements fall back to ints.

**An enum's name can't be one capital letter:** `enum K { a b }` is refused,
since a single capital is a generic's type parameter. Go has no such rule (a
probe, V 0.5.3; M13 step 16).

**A flag enum** is a set of bits, as Go's `const ( T Want = 1 << iota; N )`:

```v
@[flag]
pub enum Want { t n }

eval(m, t, x, .t | .n, mut w)!   // both
if want.has(.t) { … }
```

It has no member for the empty set, and its empty value is awkward to
reach from outside its module. `Want.zero()` works in the enum's own module,
but `activity.Want.zero()` from another was `unknown function` in 0.5.2.
And `Want(0)` is refused: "casting numbers to enums, should be done inside
`unsafe{}` blocks" (a probe, V 0.5.2). So the module names it once, `pub
const ln_gamma_only = unsafe { Want(0) }` in
[activity/model.v](../activity/model.v), and callers use the name.

---

## 7. Structs

- **`@[required]` fields.** Leaving one out of a literal is a compile error.
  Go would give you `Tc = 0` without complaint. Every field of `Component`
  is required. See [thermo/component.v](../thermo/component.v).
- **Defaults:** `tol f64 = 1e-10` in the struct definition.
- **A fixed array of structs keeps its elements' defaults** since V 0.5.3.
  Before, with `struct Ratio { num i64 den i64 = 1 }` and `struct Dim { e
  [6]Ratio }`, a struct holding a `Dim` was made with `den = 0`. `quantity`'s
  `Dim` has six named `Ratio` fields for that reason, and keeps them, since
  names read better than indices ([quantity/quantity.v](../quantity/quantity.v)).
- **`@[params]` structs** give you named, optional arguments, which Go
  doesn't have. `new_cubic` takes a `CubicOptions`:

```v
thermo.new_cubic(.pr, comps)!                                   // no options
thermo.new_cubic(.pr, comps, kij: [0.0, 0.02, 0.02, 0.0])!       // one by name
thermo.new_cubic(.pr, [hexane], alphas: [thermo.prsv(0.2975, 0.05104)])!
```

  **The named form works only for the last parameter.** A test helper
  `refused(mut p Problem, x0 []f64, params SqpParams, kind SqpFailure, says
  string)` can't be called `refused(mut p, x0, tol: 0.0, .bad_input, 'tol')`:
  "expected 5 arguments, but got 4". With `params` last, it can
  ([numeric/sqp_test.v](../numeric/sqp_test.v); M8 step 9).

- **Consts can be structs and arrays,** which Go doesn't allow:
  `const butane = Component{…}` and `const kinds = [CubicKind.vdw, .rk, .srk, .pr]`.
- Receivers: `fn (c Cubic) residual(…)` is a value receiver, and
  `fn (mut s Solver) step()` is the equivalent of Go's `func (s *Solver) Step()`.
- **A reference parameter can't be kept in a struct for free.** Go's escape
  analysis moves a value to the heap when a pointer to it outlives the
  call. V refuses instead: putting a `&Definitions` parameter in a struct
  field is "`defs` cannot be assigned outside `unsafe` blocks as it might
  refer to an object stored on stack. Consider declaring `Definitions` as
  `@[heap]`". The tape's builder holds a copy, `defs: *defs`, cheap since
  the struct's arrays are shared headers ([expr/tape.v](../expr/tape.v)).
- **Read-only exported fields.** In Go an exported field can always be
  written by anyone who has the struct. V separates the two: fields under
  `pub:` can be read outside the module but not assigned, and only
  `pub mut:` fields can be assigned from anywhere. The importer's `Source`,
  `Repair` and `Duplicate`
  ([components/chemsep/chemsep.v](../components/chemsep/chemsep.v)) are
  `pub:`, so a report can't be edited after the fact. (I first assumed
  `pub mut:` meant "mutable only inside the module", as older V docs said.
  A probe showed it doesn't.)
- **A positional literal needs every field,** as Go's unkeyed literal
  does, and an Option field doesn't change that: with `struct G { a f64 b f64
  c ?f64 }`, `G{1, 2}` is "too few fields in `G` literal (expecting 3, got
  2)", while `G{a: 1, b: 2}` leaves `c` as `none`. M9 step 10 gave the
  conversion reactor's `Conversion` an optional expression, and seven test
  literals written `Conversion{rs[0], 0, 0.5}` stopped compiling, so a
  struct that may grow is written with names (a probe, V 0.5.2).
- **Struct update syntax**, which Go lacks: `Repair{...it, cas: rec.ids.cas}`
  copies `it` and changes one field. It works from another module on
  `pub:` fields too, which can be read there but not assigned, so it's how
  to get a changed copy of such a struct. The sweep's tests build wrong
  flash answers that way, `flash.FlashResult{...r, beta: r.beta + 1e-9}`,
  to show that its checks refuse them.

---

## 8. Arrays, maps, strings

| Go                                | V                                   |
|-----------------------------------|-------------------------------------|
| `make([]float64, 0, 3)`           | `[]f64{cap: 3}`                     |
| `make([]float64, n)`              | `[]f64{len: n}`                     |
| make + loop filling `s[i] = f(i)` | `[]f64{len: n, init: f(index)}`     |
| `s = append(s, x)`                | `s << x`                            |
| `s = append(s, t...)`             | `s << t` (there's no `s + t`)       |
| a fold over a slice               | `arrays.fold(s, 0.0, fn …)`, not `s.reduce(…)`, which arrays lack |
| `slices.Sort(s)`                  | `s.sort()`                          |
| `slices.SortFunc(s, cmp)`         | `s.sort_with_compare(fn (a &T, b &T) int {…})`: the comparison takes pointers |
| `slices.Clone(s)`                 | `s.clone()`                         |
| loop + `if`                       | `s.filter(it > big_b)`              |
| loop + append                     | `s.map(it * 1e6)`                   |
| loop + early return               | `s.any(it < 0.0)`                   |
| `s[0]`, `s[len(s)-1]`             | `s.first()`, `s.last()`             |
| `[3]float64`                      | `[3]f64` (fixed size, stack)        |
| `map[CubicKind][]float64{…}`      | `{CubicKind.pr: [112.6, 2486.0]}`   |
| `fmt.Sprintf("%8.4f", x)`         | `'${x:8.4f}'`                       |
| `fmt.Sprintf("%-20s", s)`         | `'${s:-20}'`                        |
| `strconv.ParseFloat(s, 64)`       | `strconv.atof64(s)!`                |

`it` is the implicit element name inside `filter`, `map`, `any` and `all`, but not in an
array's `init:`, where it's an old name for `index`, the `any`'s own `it` too:
`[]bool{len: 2, init: rows.any(it[index] != 0.0)}` warns, then writes C that no compiler
takes, and `v fmt -w` turns that `it` into `index`. Name the element there,
`rows.any(|r| r[index] != 0.0)`, or fill the array in a loop.

**An index can say what to do when there's nothing there.** In Go, `s[i]`
past the end panics, and a map gives the zero value for a missing key, so you
check `len(s)` first or write `v, ok := m[k]`. In V both take an `or` block,
and a map lookup can propagate with `!`:

```v
command := args[0] or { '' }   // no arguments: '' rather than a panic (main.v)
j['format']!.int()              // a missing key is an error, "map key does not exist"
```

A plain `m[k]` still gives the zero value, as Go's does.
[flowsheet/report_test.v](../flowsheet/report_test.v) reads its JSON with `!`,
so that a key the report left out fails the test instead of reading as 0.

**`encoding.csv`** quotes a field that needs it, with a comma, a quote, a line
break or a leading space, as Go's `encoding/csv` does. Its reader's `read()`
returns an error at the end, where Go's returns `io.EOF`, so the loop is
`rows << reader.read() or { break }`.

**Arrays have `==` but no `<`.** Go's slices have neither, and you reach
for `slices.Equal` and `slices.Compare`. V's `==` compares element by element,
but `a < b` is a compile error ("only `==` and `!=` are defined on arrays"),
and there's no `Compare` to call, so `earlier` in
[flowsheet/tear.v](../flowsheet/tear.v) is a short loop.

**Inside a sort's comparison, an array needs a dereference.** The arguments
are pointers, and pointer indexing is only allowed in `unsafe`, so `a[0]` is
an error for `a &[]int`. Write `(*a)[0]`.

**An interface method can take a `mut` receiver.** Go's method sets decide
this quietly: only a pointer has the pointer methods. V says it in the
interface, under `mut:`, and in the signature that takes it:
`numeric.Equations` has `mut: eval(x []f64, mut f []f64) !`, and `broyden`
takes `mut system Equations`. The call site says `mut` too:
`numeric.broyden(mut s, y)`. A struct can be its own solver's system that way,
as `flowsheet.Solver` is.

**An unused parameter is a notice, and `_` is the name that silences it.** A
test's stub for an interface doesn't need its arguments:
`fn (s Stub) calculate(_ thermo.Fluid, _ []Stream) !Outcome`. It still
satisfies the interface, as in Go.

**Gotcha:** arrays are **shared** when assigned, like Go slices. Use
`.clone()` when you keep a copy of an argument. `new_cubic` and `State`
clone the arrays they store, so the caller can reuse theirs.

V does stop the dangerous case, which Go doesn't: a mutable variable may
not alias an immutable array. With `b := [1, 2]`, both `mut a := b` and
`a = b` (for an existing `mut a`) are compile errors ("use
`array2 = array1.clone()`"). With `mut b`, `mut a := b` compiles and shares:
`a[0] = 9` changes `b` too, until `b << 3` reallocates and they part, just
like Go. The stability iteration hit the first case, keeping last step's
array (`last_step = step.clone()` in
[flash/stability.v](../flash/stability.v)).

**A slice of a `mut` array is a copy, with a notice.** `y := x[0..2]` with
`mut x` is "an implicit clone of the slice was done here": V won't let `y`
alias what `x` may still change, so it copies, and says so. Write
`x[0..2].clone()` when the copy is meant, or `unsafe { x[0..2] }` when it
isn't. A slice of an immutable array shares, as a Go slice does, with no
notice. Probed; the inside-out loop's state builds x as it goes, and its
slices became `.clone()` ([columns/inside_out.v](../columns/inside_out.v)).

**`clone` on an array of arrays is deep,** where Go's `slices.Clone` copies
only the outer slice. Probed: after `c := b.clone()` on a `[][]f64`,
`c[0][0] = 9` leaves `b` as it was. A row taken out still shares, as in Go:
after `mut row := d[0]`, `row[0] = 7` changes `d`, and after `e[0] = e[1]`
the two rows are one. Swapping rows, `a[0], a[1] = a[1], a[0]`, swaps them.
The equilibrium's row reductions clone what they're given before reducing
it ([equilibrium/equilibrium.v](../equilibrium/equilibrium.v)).

**Gotcha:** `'abc'.f64()` returns `0.0` with no error. Always parse user input
with `strconv.atof64`, which returns `!f64`.

**`strconv.atof64` reads what Go's `ParseFloat` reads.** Probed side by
side with Go 1.27, both:
- accept `inf`, `Infinity` and `NaN` in any case, and underscores between
  digits (`1_000`);
- refuse surrounding spaces and `0x10`;
- read `1e-400` as 0, with no error.

The one difference is overflow. Go returns ±Inf *and* `ErrRange`, but V's
`!f64` is a value or an error, never both, so `1e400` is just an error.
[quantity/quantity.v](../quantity/quantity.v) checks `math.is_finite`
itself. An underflow's 0 then meets the same "above zero" check as a typed
0.

**Writing them: `nan`, `+inf`, `-inf`.** In `'${x}'` V writes NaN as `nan` and
the infinities as `+inf` and `-inf`, where Go's `%v` writes `NaN`, `+Inf` and
`-Inf`. A whole number keeps its point (`300.0`), but one written with an
exponent doesn't: `1e+10`, `1e-300`, as Go's `%v` writes them. A test of a message that quotes a bad value has to expect V's
spelling: [capi/props_test.v](../capi/props_test.v) does. And a comparison
with NaN is false either way round, so `t <= 0.0` lets NaN through: check
`math.is_finite` before a range.

**Cutting strings: `all_after` and `trim_string_left`.** Go's
`strings.Cut(s, "=")` returns `found`, and `TrimPrefix` and `TrimLeft` say
which they are by name. In V:
- `'ab'.all_after('=')` is `'ab'`, the whole string, when the separator isn't
  there, and so is `all_before`. Check `contains` first when that matters.
- `trim_left('v')` takes a set of characters, as Go's `TrimLeft` does, so
  `'vv1.0'` loses both v's. `trim_string_left('v')` is Go's `TrimPrefix`.
- `strconv.atoi` takes a sign, `+1` or `-1`, as Go's `Atoi` does, and refuses
  `''`. [release/release.v](../release/release.v) checks that a version's parts
  are digits itself.

**Multi-line text: a plain literal, never `'''`.** Go writes multi-line text
in backquotes. V's `'...'`, `"..."` and raw `r'...'` may all run over
lines, the newlines kept, and the first two still interpolate. There are no
triple quotes: `'''x'''` is an empty string, then `x`, then another empty one.
Probes of it are refused under `-W` ("expression evaluated but not used"), but
M10b met one that compiled to `''`, the text dropped without a word. A test of
text built so should check what it holds, as `benchmarks/m10b_test.v` checks
the study's text.

**`strings.levenshtein_distance(a, b)`** is in V's standard library, while
Go's has no edit distance. It counts bytes, not runes, so dropping the
two-byte `°` from `°C` is two edits. `quantity` and `components` use it
for their suggestions.

**Gotcha: `.sort(a.x < b.x)` sees only `a` and `b`.** The comparison is
compiled inline, so it can't read anything else, not even a module
constant: `ps.sort(names[a.k] < names[b.k])` is refused with "can not access
external variable `names`". Write a function and pass it,
`ps.sort_with_compare(by_name)`, with `fn by_name(a &P, b &P) int`, which
can read constants as any function can. Go's `slices.SortFunc` takes a
closure either way. [chem/chem.v](../chem/chem.v) sorts a formula's
elements by symbol so.

**Gotcha (a V bug): `f() or { none }` into an Option field.** A struct
field of type `?T` set from a function returning `!T`, as
`S{ p: get() or { none } }`, passes V's checker, and V 0.5.2 then writes C
that assigns an option to a plain struct, which neither tcc nor gcc
compiles ("incompatible types when assigning to type 'main__P' from type
'__v_option'"). Go has no Options to trip on. Make the Option first and
fill it: `mut p := ?P(none)` then `if x := get() { p = x }`, as
[flowsheet/reactions.v](../flowsheet/reactions.v) does for a species'
formula and gas data.

**Gotcha (a V bug): an empty `[]` as an `or {}` block's value.**
`return parse(s) or { fail(err.msg(), []) }`, with `fail` taking a
`[]string`, passes V's checker, and V 0.5.2 writes C naming an array it
never declared (`'__arr_lit_2' undeclared`), which neither tcc nor gcc
compiles. Probed alone. Go's `nil` slice has no such step to get wrong. Give the type,
`[]string{}`, or return from inside the block:
`x := parse(s) or { return fail(err.msg(), []string{}) }`, as
[flowsheet/spec.v](../flowsheet/spec.v) does for a spec's bounds.

**Gotcha: a test file's function can hide its module's constant.** A
test file is compiled into its module, as Go's internal tests are, so its
names share the module's scope. In [kinetics](../kinetics/exact.v),
`const one = Ratio{1, 1}` is the number 1, and a test defined a helper
`fn one(...)`. `one + one` in the module still meant the constant, but
`mut coeff := one`, where a function value fits too, took the test's
function, and the error landed in the module's file: "cannot assign to
`coeff`: expected `fn (...)`, not `kinetics.Ratio`". The module builds
alone; only its tests broke. Go refuses the second declaration outright.
Keep a test's helpers' names apart from the module's.

**`index` on an array gives −1; on a string, an Option.** `[3, 4, 5].index(9)`
is `-1`, as Go's `slices.Index` is, but `'hello'.index('z')` is `?int`,
taken with `or {}`. So `if p := a.index(x) { … }` doesn't compile for an
array, and `if p := s.index(t)` is the way for a string.

**Gotcha: a `rune` has no `is_digit`.** `u8` has `is_digit()`,
`is_letter()` and `is_space()`, as Go's `unicode` package has for runes,
but V's `rune` has none of them: `r.is_digit()` is "unknown function".
Compare with literals, `` r >= `0` && r <= `9` ``, as
[chem/smiles.v](../chem/smiles.v) does in a small `digit(r rune) bool`.

**Gotcha: `toml.Any` converts without complaint.** `doc.value('name').f64()`
on a string returns `0.0`, and a missing key gives a `Null` that also
converts to zero. Check the type first (`if v is f64 || v is i64`), or use
`value_opt`, which returns an error for a missing key. This is why the
component reader in M2 checks every value's type.

**Gotcha (a V bug): don't interpolate an inline `.map()`.**
`println('${m.values().map(it.int())}')` prints the array's internal
struct instead of `[2, 3]`. Assign it to a variable first and interpolate
that. Found in the M2 data-format spike, with V `eab77e7`.

**A panic can't be caught.** Go has `recover`, so a library's panic can be
stopped at a boundary. V has nothing like it: a panic ends the program, whoever
it came from. So anything a library might panic on has to be kept from reaching
it. Until 0.5.3, V's `toml` could panic on a `\u` escape, in a slice that's off
by one, so reflux refused every such escape before parsing. Fuzz a library you
hand user input to.

A hang is as bad, and the fuzz found one (M10b step 9): V 0.5.2's
`toml.parse_text` never returned on a key of digits and a dash with no `=`
after it, `1-b`, or a text cut after `1-butanol`. Where an `=` came later, it
read everything up to it as the key: `{ 1-butanol  0.2, methanol = 0.05 }` was
one key, `1-butanol0.2,methanol`. V 0.5.3 refuses both, but mostly with no line
("bare key expected .bare, .minus, … but got "eof""), so `check_text` in
[flowsheet/file.v](../flowsheet/file.v) still refuses them first, with one.

**V's `toml` still misreads a bad number.** `1e5x` is 100000 and `1e` is 0,
without a word, on 0.5.2 and 0.5.3. 0.5.2 also took `1x` for 1, and
`99999999999999999999`, too long for 64 bits, for a whole number; 0.5.3 refuses
those two ("cannot be represented losslessly"), with no line. `check_text` refuses
them all, each at its line.

To find where a fuzz hangs, have it print each call to stderr before making
it, and build the test as a program (`v -o fz.exe capi/fuzz_test.v`): `v
test` keeps a test's output until it ends.

**An array of arrays can't break its lines before a decimal** (M12 step
12). V's `toml` refuses an inner array that begins after a newline
inside its outer array if it holds a number with a decimal point: `a = [\n
[0.5],\n]` and `a = [[1], \n[0.5]]` give "expected token "comma" but found
"period"", where `a = [[1, 2, 0.5], [3, 4, 1.5]]` on one line, `[\n [1e3],\n]`,
`[\n 0.5,\n 1.5,\n]` and `[\n { b = 0.5 },\n]` all read (a probe of each).
Python's `tomllib` reads them all, so a generator's file can be valid TOML
that reflux can't read: `data/parameters/psrk.toml` writes its interactions
as `[[interactions]]` tables with named keys, which read the same in both.

**A library's TOML tree has line numbers.** `toml.parse_text(text)!.ast.table` is
a tree of `ast.Value`, and its leaves keep `pos.line_nr`, where `doc.value(...)`
keeps nothing. Strings in it are decoded, so writing one back means escaping it
again. Quoted keys can't hold an escaped quote.

**Gotcha: `int` is 64-bit, but C's `int` is 32-bit.** Like Go's `int`, V's
`int` is 64-bit on 64-bit platforms (`sizeof(int)` is 8 in this V). In any
function that C, or Python's `ctypes`, calls, use explicit widths: `i32`
or `i64`. The Python spike found this the hard way. A `status &int` array
filled from a 4-byte NumPy buffer corrupted the heap
([docs/spike-python-ffi.md](spike-python-ffi.md)). Go programmers who've
used cgo know this as `C.int` versus `int`.

**Gotcha: an array has `map`, `filter`, `any` and `all`, but no `reduce`.**
`xs.map(math.abs(it)).reduce(math.max, 0.0)` is "unknown function: reduce".
vlib's `arrays` module has them as functions, `arrays.reduce(xs, fn (acc f64,
x f64) f64 {...})!`, a Result for an empty array, and `arrays.fold(xs, 0.0,
fn ...)`, as a probe showed, but each takes a closure, which this code keeps
out of anything run often (§10). A loop is what
[components/published_test.v](../components/published_test.v) uses, as Go
would.

Nor is there a `zip`: `for a, b in xs.zip(ys)` is "unknown function:
xs.zip" (a probe, M5b), and inside a loop of more the compiler's later
messages are about the loop's body, not the call. Index one array by the
other's index, `for i, key in keys { got := gots[i] … }`, as
[transport/gas_test.v](../transport/gas_test.v) does.

**Gotcha:** the string format spec has no `>`. `'${s:>8}'` prints `s` without
padding. Right-align is `'${s:8}'` and left-align is `'${s:-8}'`.

**Files:**
- `os.ls(dir)` returns bare names, not paths, in whatever order the file
  system gives. Go's `os.ReadDir` sorts by name. So sort wherever order
  can matter: `components.load` sorts a user directory's file names, so
  which duplicate wins is the same on every machine.
- `os.read_file` returns the bytes as they are, CRLF and all, and
  `split_into_lines()` handles both line endings. The ChemSep `.ipd` and
  `.lib` readers rely on that, since the vendored files keep their CRLFs.

---

## 9. Tests

- Test files end in `_test.v` and test functions are named `test_*`. They
  run with `v -W test .`.
- `assert cond, 'message'` replaces `t.Errorf`. A failing assert prints both
  sides of the comparison for you.
- `!` works inside test functions, and an error fails the test.
- **Internal vs external** works like Go's `package x` and `package x_test`:
  - [numeric/cubic_test.v](../numeric/cubic_test.v) starts with
    `module numeric`, so it can call the private `eval`.
  - [thermo/cubic_test.v](../thermo/cubic_test.v) has no `module` line and
    imports `thermo`, so it can only see `pub` names. That keeps the public
    API honest.
- **Each internal test file builds alone with its module,** where
  `go test` builds a package's test files together. So two test files in
  `numeric` may each declare a `struct Problem`, but neither may take a name
  the module's own files use. When `numeric/sqp.v` declared
  `pub interface Problem`, `newton_test.v` and `stiff_test.v` stopped
  building ("cannot register struct `Problem`, another type with this name
  exists"), and running `sqp_test.v` alone didn't show it. The interface is
  `Constrained` now (M8 step 9). After adding a name to a module, run all
  of its tests, not the new file's. A function clashes the same way:
  `capi`'s `pick` for a flowsheet's study broke `fuzz_test.v`, which has a
  generic `pick` of its own ("redefinition of function `pick`"), and a
  local in `capi` named `inputs`, like a function of that test's, is a
  notice there ("variable `inputs` shadows a function declaration"), which
  the checks don't allow (M10b's bundle B; now `plan_index` and `chosen`).
  The other side of it: one test file can't use another's helpers. A
  `helper()` in `a_test.v` is "unknown function: helper" in `b_test.v` of
  the same module, where Go's test files share a package. So M12's
  `eos/flash_test.v` builds its own fluids rather than call
  `pcsaft_test.v`'s (probed, M12 step 5).
- **`-prod` drops asserts.** `v -cc gcc -prod test` builds a test with
  every `assert` compiled out: a test whose `assert 1 == 2` fails under a
  plain build passes, reporting "0 asserts". Go's `go test` has no such
  mode. For a long test that needs gcc's speed, build with
  `-cc gcc -cflags -O2`, which keeps them (probed, M12 step 5; found when
  `eos/flash_test.v`'s sweep "passed" with 0 asserts).
- `math.tolerance(a, b, tol)` is the relative-or-absolute float compare.
- **An expensive fixture, computed once.** A `const` whose value is a
  function call is evaluated when the program starts, so every test function
  in the file shares it. Go would need `TestMain` or a `sync.Once`.
  [components/chemsep/chemsep_test.v](../components/chemsep/chemsep_test.v)
  imports the whole ChemSep database this way, once (about 4 s), for 16
  tests:

```v
const imported = import_files(@VMODROOT, vendored) or { panic(err) }
```
- **`module main` can be tested,** as Go's `package main` can.
  [main_test.v](../main_test.v) starts with `module main`, sits beside
  main.v, and calls the program's own `run(args, mut c)`, so the command line
  is tested in the test's process, with no program to build and start. Its
  output goes to a `Console` of two `strings.Builder`s, which the real program
  marks `live` so that it prints instead. `Builder.str()` empties the builder,
  so read it once.
- **`fn testsuite_end()`** runs after the file's tests, like the cleanup after
  `m.Run()` in Go's `TestMain`. main_test.v removes its scratch directory
  there.
- **Each `_test.v` file is a program of its own,** built with its module's
  other files but not with the other test files, so a helper in one isn't
  seen by another. [capi/capi_test.v](../capi/capi_test.v) and
  [capi/database_test.v](../capi/database_test.v) each have a `c_string`.
  Its functions do join the module's, though, so a test function named like
  a local in one of the module's files makes that local a notice ("shadows a
  function") in the test's build: the fuzzer's `text` did, against
  `database.v`'s `text`, and became `c_text`.
  A test's *const* is worse: a local named like it in any of the module's
  files is an error, "duplicate of a const name", in that file, so the
  test breaks code it never touches. The fuzzer's `const names` broke
  `units.v`'s local `names` and became `fuzz_names` (probed; M10b step 9).
- **A table of cases is an array of structs, not a map.** A map literal keyed
  by calls runs every call and keeps one entry per distinct key, so cases
  that all return the same code collapse into the last, and only it is
  checked:

```v
m := {
	code(1): 'first'  // both return -1
	code(2): 'second'
}
// m is {-1: 'second'}, and m.len is 1
```

  A struct can't be a map key at all ("map key type not supported"). Go
  allows a comparable struct as a key, and would have caught the duplicates
  in a literal of constants, but not of calls either.
- **`-run-only` filters every file in the call,** like `go test -run`
  across packages: `v test -run-only test_the_second_start a_test.v
  b_test.v` runs that function in whichever file has it and nothing in the
  other, which passes with no tests run ("0 total" for that file alone). A
  mutation script that ran a file's whole test with another file's one
  function, in one call, saw two planted mistakes in M7's start survive that
  the first file's test catches (step 12, after the owner chose more solver
  work). Give each file its own call.
- The thermo tests are mostly **identities**, not stored numbers: derivatives
  against finite differences, Euler homogeneity, Σ nᵢ ln φᵢ = Gʳ/RT, and the
  Newton solver against the polynomial roots. Identities catch bugs that
  matching a single textbook value would miss.

---

## 10. Memory and performance

- By default V uses a garbage collector (Boehm), so your mental model from Go
  carries over, with one exception: **closures are never freed** (§3).
  `-autofree` and `-gc none` exist, but you don't need them.
- Dynamic arrays `[]f64` live on the heap. `[3]f64` lives on the stack. In
  hot loops such as flash iterations or column stages, allocate once and reuse.
  This is the same advice as in Go.
- Passing a struct as an interface (`solve_tp(eos, …)`) boxes it, as in Go.
  That's cheap compared with a volume solve, but worth knowing.
- **Measure with `-prod` and a real C compiler** (see §1). tcc numbers
  don't tell you anything about speed.
- **Measure before optimising, with a profile** (§1, `-profile`). M3's
  first benchmarks found reflux slower than DWSIM on most flashes, and the
  profile put 88% of the time in one place: a volume solver recomputing
  the same a(T, n) on every step. One change there made every flash
  2.3–5.7 times faster ([docs/benchmarks.md](benchmarks.md)). Allocation,
  the usual suspect, wasn't near the top.
- **"Allocates nothing" can be tested.** `gc_heap_usage().total_bytes`
  counts every byte allocated since the program started, so its change
  across a loop is what the loop allocated, as Go's `testing.AllocsPerRun`
  tells you. A probe gave 0 for a loop that only writes into an existing
  array and 211,264 bytes for 1,000 arrays of ten `f64`s. M9's tape spike
  ([spike/tape/spike.v](../spike/tape/spike.v)) uses it to show that its
  evaluations allocate nothing in 1,800,000 calls.
- **But under gcc it counts small allocations in batches.** gcc's build
  of the collector hands out small blocks from a free list of its own, and
  counts them only when that list refills. A probe made 1,000 arrays of ten
  `f64`s, one at a time: under tcc each moved the count by its 112 bytes,
  and under gcc 939 of them moved it by 0, though the total came out about
  right, 112,784 bytes. So under gcc one call's change in the count says
  nothing, and a test that something allocates nothing proves it only
  under tcc. CI runs both, so tcc's build catches it. M8's test of a
  reaction's fill counted the bytes to show how many integrals ran. On
  CI's gcc builds the fill counted 0, so the test failed. The fill's
  workspace now counts its integrals itself
  ([kinetics/law_test.v](../kinetics/law_test.v)).
- **What's live isn't the heap's size.** `gc_heap_usage().heap_size` is
  what the collector has taken from the OS, free blocks included, like
  Go's `MemStats.HeapSys`: it grows in large steps when the collector
  chooses, and never shrinks. `gc_memory_use()` is that less the free
  blocks, like `HeapInuse`, and after `gc_collect()` it's what the program
  still holds. A test of a leak wants the second. M10a's memory test
  watched the first, and failed on Ubuntu when the heap doubled once with
  nothing leaked; `reflux_collect` reports the second since M8 step 0. Its
  test ([capi/capi_test.v](../capi/capi_test.v)) shows the difference: 16
  MiB allocated and dropped leaves the count within 1 MiB, and 8 MiB kept
  raises it by at least 7. The garbage is made in a function of its own
  (`@[noinline]`), because the collector reads the stack conservatively,
  and a stale pointer left in the caller's frame would keep a piece alive.
- **`@[direct_array_access]` turns off a function's bounds checks.** Each
  `v[i]` is normally a call to `array_get`, which panics out of range. With
  the attribute it's a bare pointer read, and an index past the end reads
  garbage without a word: a probe read element 200 of a 100-long array and
  got 30.0. Go has no such switch; its compiler drops a check only where it
  can prove the index in range. Keep it for hot loops whose indices are
  right by construction, such as the tape spike's interpreter.
- **`os.get_line()` returns `''` at the end of the input and for an empty
  line alike,** where Go's `bufio.Scanner` says which with `Scan()`. A
  probe gave `[a]`, `[]`, `[b]` and then `[]` for ever from the input
  `a`, an empty line and `b`. So a program that reads requests a line at a
  time, as `tools/bench_reactor.v` does from `tools/gen_m9_bench.py`, stops
  at the first empty line, and its client never sends one; its `println`
  reaches the client through the pipe at once.
- **A `match` on an enum is an if-else chain in the C,** tested arm by arm,
  not a `switch`. In the tape spike, putting the commonest arms first
  changed nothing measurable, so gcc's optimiser seems to cope, but don't
  count on a jump table.

---

## 11. C interop, both directions

This is V's biggest practical advantage over Go: there's no cgo tax and no
separate build mode. M10a's C API, [capi/](../capi), does it both ways, and
M1's spike ([spike-python-ffi.md](spike-python-ffi.md), its code removed
in M10a step 7) found the way.

**V calling C.** `#flag` adds compiler flags, `#include` pulls in a header,
and `fn C.name(...)` declares what you'll call. `@VEXEROOT` is V's install
directory and `@VMODROOT` the folder holding `v.mod`. From
[capi/capi.v](../capi/capi.v):

```v
#flag -I @VEXEROOT/thirdparty/libgc/include
#include "gc_threads.h"

fn C.capi_gc_enter() int

r := C.capi_gc_enter()
```

When the C side needs the preprocessor (`#if defined(GC_THREADS)`), write a
small C header and call it, as [gc_threads.h](../capi/gc_threads.h) does.
V code can't see C macros.

**Module `main`'s functions keep their C names.** A function in any other
module becomes `module__name` in the C V writes, but one in `main` stays
`name`, so it can collide with the C library V includes. `fn finite(x f64)
?f64` in `main` compiled under tcc and Ubuntu's gcc, and failed under
Windows' gcc (MinGW-w64), whose `math.h` declares `int finite(double)`:
"conflicting types for 'finite'". Go has no such shared namespace. In
`main`, don't name a function as the C library may declare one, and build
`main` with gcc before trusting tcc's word; `reflux water`'s helper is
`json_number` ([water_command.v](../water_command.v), CI on M5a's bundle
C).

**C (or Python) calling V.** `@[export: 'name']` gives a function a fixed C
symbol, and `v -shared` builds a `.dll` or `.so`:

```v
@[export: 'reflux_abi_version']
pub fn reflux_abi_version() i32 {
	r := enter() // register the calling thread with the collector
	defer {
		leave(r)
	}
	return abi_version
}
```

```bash
v -cc gcc -shared -o reflux capi
```

What M1's spike and M10a learned, in V terms:
- **`int` is 64-bit.** Use `i32` or `i64` at the boundary (§8).
- **V's `i64` is C's `long long`.** That's `int64_t` on Windows and macOS,
  but on Linux `int64_t` is `long`, a different type to the C compiler. So a
  header declaring `int64_t` can be compiled against V's functions only where
  they agree: `capi` includes `reflux.h` on Windows, and there gcc refuses a
  header whose declaration disagrees with the code ("conflicting types").
- **V has no `const`.** `&char` is `char *` and `&&char` is `char **`, and an
  exported function's definition says just that, so a header declaring
  `const char *` conflicts with it, the same way. `reflux.h` declares
  `char *` for text going in, and says in words that the library never
  writes through it. Go's cgo has the same blind spot, from the other side:
  it calls a `const char *` function with a `*C.char`.
- **A C array of strings** arrives as `&&char`. Index it in `unsafe`, check
  each pointer for nil, and copy it with `cstring_to_vstring`:
  `texts_in` in [capi/database.v](../capi/database.v).
- **Globals** (`__global registry = Registry{}`) need `@[has_globals]` at the
  top of the file that declares them, or `-enable-globals` for the whole
  build. The attribute covers that one file, not its module: in
  [capi/registry.v](../capi/registry.v) it had to move there from `capi.v`.
  V discourages globals, but a registry of handles that the garbage
  collector must see is a legitimate use.
- **A shared library starts on its first call, not when it loads.** V 0.5.2
  wraps every exported function so that it first runs the library's
  initialisation (`_vinit`: the collector, the globals, each module's
  `fn init()`), once, behind a plain `static bool`. Go's `-buildmode=c-shared`
  starts its runtime when the library loads. Two consequences, both found by
  M10a's probes:
  - two threads making the first calls at once race through that flag, and
    the second can run before the collector allows threads to register: Boehm
    aborts with "Threads explicit registering is not previously enabled". So
    one call must come first, from one thread: the Python package makes it at
    import;
  - the thread making that call becomes the collector's main thread, and
    stays registered for good. If it ends, on Linux the next collection
    signals the dead thread and aborts ("Signals delivery fails constantly").
    Windows asks whether a thread has exited before suspending it. So on
    Linux the library unregisters that thread at the end of its first call,
    unless it's the process's first thread, as Boehm allows once for the main
    thread ([capi/gc_threads.h](../capi/gc_threads.h)).
- **A C function pointer is a V function type.** Declare the type,
  `type Callback = fn (ctx voidptr, x f64, out &f64) int`, take the pointer
  as `voidptr`, and cast it, `f := unsafe { Callback(p) }`: V calls it as C
  would, from any thread. A `ctypes` callback, a Python function, is such a
  pointer, and ctypes takes the GIL itself on whichever thread calls it, a
  thread V spawned included (M10b step 0's probe,
  [spike/python_units/probe/probe.v](../spike/python_units/probe/probe.v)).
  Go's cgo can't call a C function pointer at all without a C wrapper. Two
  cautions:
  - a struct field of the type needs `@[required]` (§14's "uninitialized
    `fn` struct fields");
  - a Python exception the callback doesn't catch is printed by ctypes, and
    the C caller gets whatever was in the return register: 435378750, then
    40, in the probe, never a clean failure. So the Python side catches
    everything and returns a code, and the V side checks every output.
- **`usize` is deprecated** in V 0.5.2, an error under `-W` ("use `uint`
  instead"); `uint` is 8 bytes on 64-bit Windows. For a C function returning
  `size_t` or the collector's `GC_word`, declare `u64` on the 64-bit targets
  CI builds: `fn C.GC_get_gc_no() u64` (probed in V 0.5.2).
- **`defer { … }`** runs at function exit, as in Go, except that it takes a
  block rather than a call, and that inside a loop's body it runs at the end
  of each pass: `for i in 0 .. 3 { defer { log << i } … }` logs each i
  before the next pass begins, where Go's would run all three on return
  (probed in V 0.5.2; M14 step 3 had assumed Go's).
- **tcc can't build usable shared libraries** on Windows or Linux; use gcc.
- **gcc exports every symbol from a Windows DLL** unless told otherwise: 1,600
  of them, the collector's included. A `.def` file listing the exports
  (`-ldflags reflux.def`) used to give exactly those. V 0.5.3 asks gcc for them
  all, whatever the file lists, so it takes `-Wl,--exclude-all-symbols` too. One
  name stays, `_v_interface_exports`, V's own table, which it marks for export
  itself. On Linux a linker version script leaves the header's alone, since
  `-fvisibility=hidden` can't hide symbols from objects compiled before
  ([tools/python.vsh](../tools/python.vsh)).

For dense linear algebra beyond the built-in LU, the
[`vsl`](https://github.com/vlang/vsl) package wraps BLAS and LAPACK, with
pure-V fallbacks.

---

## 12. Concurrency, briefly

`spawn f()` is `go f()`, and `chan f64` and `select` exist. `shared` and
`lock` are how you guard shared state. This part of V is less mature than
Go's. A single flowsheet solve is mostly sequential, but the cases of a
sensitivity analysis are independent, which makes them the first place
`spawn` will pay off.

**A deadline** is Go's `select` with `time.After`, written with a duration
as the case:

```v
ch := chan string{cap: 1}
spawn fn [ch] () {
	ch <- work()
}()
select {
	s := <-ch { println(s) }
	10 * time.second { println('gave up') }
}
```

The spawned closure lists what it captures, like any V closure. A test
that would otherwise hang can fail this way:
`test_minimize_gives_up_on_a_huge_hessian` in
[numeric/minimize_test.v](../numeric/minimize_test.v) does. The test
program still exits while the thread spins, as a Go program does when
`main` returns.

**A thread returns a value.** `spawn` gives a `thread T`, and an array of
them waits for all and gives their results, where Go needs a `WaitGroup` and
a slice to write into:

```v
mut ts := []thread []i64{}
for k in 0 .. 8 {
	ts << spawn work(k) // fn work(k int) []i64
}
all := ts.wait() // [][]i64, in the order spawned
```

A method call spawns as a function's does, `ts << spawn s.slope(sol, k)`:
the optimiser takes each input's differences on a thread of its own that
way ([study/optimize.v](../study/optimize.v)).

**A map isn't safe for concurrent use,** as in Go, and V doesn't catch the
misuse, as Go's runtime often does ("concurrent map writes"). `capi`'s
registry is a map behind a `sync.Mutex` (`mu.lock()`, then `defer {
mu.unlock() }`). Its planted mistakes in M10a step 1 showed what the lock
prevents, with 8 threads:
- writes without the lock hung the test rather than failing it;
- reads without the lock, while the others wrote under it, went wrong only
  while a write was resizing the map. A live key wasn't found, in about one
  run in three under gcc `-prod`, and only in the first round, which grew
  the map from empty.

So a test of a lock must make the map grow while it reads, and more than
once: [capi/capi_test.v](../capi/capi_test.v) runs 20 rounds, each on an
empty map. It then catches the unlocked read in every run.

**`Mutex.try_lock` always fails on Windows** unless the program is built
with `-d windows_7`: V 0.5.2's Windows mutex is an SRW lock, and its
`try_lock` is `TryAcquireSRWLockExclusive` only behind that flag, `false`
otherwise, on a free mutex too (probed: `false`, then `true` with the
flag). Go's `TryLock` works everywhere. On Linux it's `pthread_mutex_trylock`
and works. So refusing a second caller, rather than waiting, is a flag
guarded by a lock that's held only to look and set it: `claim` in
[capi/registry.v](../capi/registry.v), one thread at a time on a
flowsheet's handle (M10b's D4).

---

## 13. Generics, JSON and reflection

Generics use square brackets, as in Go 1.18+, and are monomorphised (one
copy per type). V's `json2` decodes straight into a struct by field name.
Together they make the fixture loader in
[thermo/fixtures_test.v](../thermo/fixtures_test.v) one function for every
fixture type:

```v
fn read_fixture[T](name string) !T {
	text := os.read_file(os.join_path(os.dir(@FILE), '..', 'testdata', name))!
	return json2.decode[T](text)!
}

fx := read_fixture[ThermoFixture]('m1_thermo.json')!
```

`@FILE` is the path of the source file, filled in at compile time, so the
test finds `testdata/` from wherever it's run. (Note: V 0.5's old `json`
module is gone; it's `json2` now.)

**One formula on two number types.** A generic function works on any type
whose operators its body uses, and V's operators can be defined for a
struct. So M6's activity models are written once, generic over `f64` and
`numeric.Jet` (a value with its first two derivatives, whose `+ - * /`
differentiate as they go), and `$if N is f64 { } $else { }` picks what
differs, decided at compile time. From [activity/num.v](../activity/num.v):

```v
fn lift[N](c f64) N {
	$if N is f64 {
		return c
	} $else {
		return numeric.constant(c)   // a jet that doesn't move
	}
}

fn wilson[N](nc int, p []N, x []N, mut s []N, mut out []N) {
	…
	mut v := lift[N](1.0) - nlog[N](s[i])
	…
}

wilson[f64](nc, values, x, mut s, mut ln_gamma)      // the value
wilson[numeric.Jet](nc, jets, xj, mut sj, mut out)   // its derivatives
```

A probe ran one such formula both ways under tcc and gcc `-prod`: the jet's
value was the f64 one's bits, and its derivatives agreed with central
differences. A generic function's `mut` parameter is written `mut out []N`,
before the name, as anywhere else; `out mut []N` doesn't parse. A bare
`0.0 * x[i]` builds for `f64` and not for the struct: V has no
`f64 * Jet`, and the C it writes is refused ("invalid operand types for
binary operation", from a planted mistake in M6 step 3). So every constant
in such a formula is lifted first. Go's
generics can't do this: Go has no operator overloading, so a formula over a
type parameter can't use `*` on a struct.

A key the struct doesn't have is ignored, as Go's `encoding/json` ignores
it, nested objects included, so a test reads only the fields it uses from
a large fixture: [reactors/dwsim_test.v](../reactors/dwsim_test.v) declares
a few fields of `testdata/m9_dwsim.json`'s many (a probe, V 0.5.2).

A key that may be missing from the JSON fits an Option field. Where Go
would use a `*float64` that's nil when absent, V's `json2` leaves a `?f64`
as `none`, and reading it forces you to handle that case. From
[tdep/fixtures_test.v](../tdep/fixtures_test.v):

```v
struct Point {
	t            f64
	chemicals_y  ?f64 // only for the DIPPR forms
}

if want := p.chemicals_y {
	assert agree(corr.eval(p.t), want, 1e-12, 0.0)
}
```

A JSON key can't be a V keyword such as `int`. The fixture generator writes
`integral` instead. `error` is fine: it's a builtin function, not a keyword,
so a struct field can be called that.

A generic *struct* decodes too, which helps when one JSON list holds records
of several shapes. [flash/dwsim_test.v](../flash/dwsim_test.v) has PT cases,
PH and PS cases, and bubble and dew points in one `cases` list, and decodes
the list once per shape. Each record's `kind` says which shape it is:

```v
struct DwCases[T] {
	cases []T
}

fn read_cases[T](kinds []string) ![]T {
	all := json2.decode[DwCases[T]](read_text()!)!
	return all.cases.filter(it.kind in kinds)
}

pts := read_cases[DwCase](['pt'])!
```

Keys that a shape lacks are left at their zero values, and keys it doesn't
know are ignored. Go's `encoding/json` behaves the same way, and Go 1.18+
would write the wrapper as `type cases[T any] struct{ Cases []T }`.

**Writing JSON** is `json2.encode(r)`, by field name, as decoding is.
[flowsheet/report.v](../flowsheet/report.v) writes a flowsheet's report that
way:

```v
pub struct StreamReport {
	from ?string @[json_null] // the unit it leaves, or none for a feed
	t    f64     @[json: 'T'] // K
	// …
}

json2.encode(r, prettify: true, indent_string: '  ')
```

Where it differs from Go's `encoding/json`:
- In a list, `[]?f64`, a `none` is written `null`, and needs no attribute (probed in V
  0.5.3; `RecordReport` in [dynamics/report.v](../dynamics/report.v)).
- `@[json: 'T']` renames a key, as a Go tag does. An Option that's `none` is
  left out unless the field has `@[json_null]`, which writes `null`. Go writes
  a nil pointer as `null` unless the tag says `omitempty`: the defaults are the
  other way round.
- A double is the shortest decimal that reads back as it, as in Go, so a report
  comes back from its JSON to the last bit. NaN and infinity become `null`,
  where Go's encoder returns an error.
- An enum is written as its name, `"wegstein"`, where a Go `iota` constant is
  written as its number unless it has a `MarshalText`.
- A map's keys come out sorted, as Go's do, though a V map keeps its order when
  you loop over it. A list whose order matters, such as a mixture's
  components, has to be an array.
- `prettify: true` puts every value on a line of its own, an array's elements
  too: long, but two reports diff line by line.

To read JSON with no struct, decode into `json2.Any`, then use `.as_map()`,
`.as_array()`, `.f64()`, `.str()` and `x is json2.Null`. In V 0.5.2 `.arr()` is
deprecated, which `-W` makes an error, and 0.5.3 has no `json2.raw_decode(text)`:
write `json2.decode[json2.Any](text)` ([water/if97/iapws_test.v](../water/if97/iapws_test.v)). [flowsheet/report_test.v](../flowsheet/report_test.v)
checks the report that way, so that a key on the wrong field can't hide
behind the struct that wrote it and read it back.

**json2 knows a type by its short name, not its module.** Go's
encoding/json works on the value's own type, wherever it was declared.
V 0.5.2's json2 doesn't tell two types of one name in different modules
apart: once module `transport` declared a struct `Method`, decoding a
flowsheet report, whose `solver.method` is `flowsheet`'s enum `Method`,
failed with "Expected object, but got string" at that key, though the
report holds no `transport.Method` at all. A probe of two modules, `main`'s
enum `Method` in the struct decoded and `other`'s struct `Method` only
imported and used elsewhere, failed the same way; encoding was right. So
a type that json2 decodes needs a name no other module in the program
uses: reflux's is `transport.MethodUsed`.

**Indexing a map of `json2.Any` needs `or {}` or `!`.** Go's `m["b"]` is the
zero value for a missing key; V's is too for a map of plain values, but a
sum type's has no zero value, so `m['b']` alone is refused ("`or {}` block
required when indexing a map with sum type value"), and `m['b'] == none`
with it. Test a key with `'b' !in m`, and read one with `m['a']!` or
`m['a'] or { json2.Any(0) }` (probed in V 0.5.2;
[main_test.v](../main_test.v), the water report).

**Reflection happens at compile time.** Go's `reflect` inspects values at
run time, through `interface{}`, and a mistake is a run-time panic. V's
`$for` loops over a type's fields while compiling, and generates ordinary
typed code for each one. [components/record.v](../components/record.v)
sets a struct's float field by its name this way:

```v
fn set_field[T](mut s T, key string, v f64) ! {
	$for f in T.fields {
		$if f.typ is ?f64 {
			if f.name == key {
				s.$(f.name) = v // becomes s.tc = v, s.pc = v, … : one branch per field
				return
			}
		}
	}
	return error('no ${typeof(s).name} key `${key}`')
}
```

`$if f.typ is ?f64` is decided at compile time, so fields of other types
never reach the assignment, and the assignment is type-checked like any
other. The component file's keys are simply the struct's field names. The
importer, and the TOML writer and reader still to come, share one
definition and can't drift apart.

Two smaller gotchas from the importer:
- `strconv.atof64` rejects `abc` and `1.2.3` but accepts `nan` and `inf`,
  so check `math.is_finite` yourself.
- `arr.filter(…)` and `arr.map(…)` give you `it` but not `index`, which
  exists only in array initialisers (`[]int{len: n, init: index}`). Use a
  loop.

Two limits of `$for`, both met in the component-file writer
([components/file.v](../components/file.v)):
- `s.$(f.name)` can't go inside a string interpolation. Assign it to a
  variable first.
- `if d := s.$(f.name) { … }` unwraps an Option *float* field,
  but leaves an Option *struct* field (`?CorrelationData`) still an Option
  inside the block. Pass the Option to an ordinary typed function and
  unwrap it there.

**Struct equality is deep.** In Go, `==` on a struct that holds a map or a
slice doesn't compile, and you reach for `reflect.DeepEqual`. V's `==`
compares structs field by field, through arrays, maps and Options. The
round-trip test is just `assert read_toml(path)! == record`, for each of
642 compounds.

V's `toml` module has quirks to code around:
- `nan` reads back as the *string* "nan";
- `inf` reads back as the integer 9218868437227405312;
- integers come back as `i64`, `int` or `u64` depending on their size.

[components/file.v](../components/file.v) checks every value's type, and
takes an integer as a float only when it's exact (|i| ≤ 2⁵³).

---

## 14. V limits that shaped this code

**V's compiler has a 32 MB stack on Windows and 8 MB on Linux,** and
some programs need more than 8. V's `makev.bat` links V with
`-Wl,-stack=33554432`; on Linux it gets the default `ulimit -s`, 8 MB. So a
program V compiles on Windows can overflow V on Linux: "V panic: stack
overflow", in the compiler, before any C. M10b's bundle B did it with one
expression: `(item as Thing).n`, an `as` cast from `capi`'s `Item`
interface, once one of `Item`'s types held a whole `flowsheet.Loaded`. CI's
Ubuntu jobs both failed on `capi/capi_test.v`; the smart cast,
`if item is Thing { item.n }`, compiles. To reproduce it on Windows, copy
`v.exe` with its PE header's stack reserve set to 8 MiB, beside a
`<copy>.vroot` file naming V's folder (how V 0.5.2's `v1_fallback.exe` found
its root): the copy overflowed where Linux did, and bisecting the test
under it found the cast. Go's goroutine stacks grow, so Go has no such
limit.

**Operator overloading needs both operands to be the same type.** `2.0 * x`
doesn't compile when `x` is a user-defined `Dual`. That's why the models use
hand-written derivatives rather than automatic differentiation (see
[docs/design.md](design.md)).

**Formatted numbers depend on the C compiler.** V compiles to C, and
`${x:.4g}` ends up in the C library's printf. Go's `fmt` is Go's own code,
the same on every platform. When a value is an exact tie, such as 267.25
to four figures, C libraries disagree: a tcc build printed 267.3 and a gcc
build 267.2. The generated data-quality report differed by that one
character between the two CI compilers. So
[components/quality/quality.v](../components/quality/quality.v) rounds each
value itself, half away from zero with `math.round`, before printing it,
and a rounded value is never a tie. Plain `${x}` (shortest round-trip,
`f64.str()`) is V's own code and was never affected, which is why the
component files always matched.

**Inside a `match` or `if` expression, a result needs its `!`.** A plain
`return solve()` forwards a `!T` straight through, as Go's `return solve()`
forwards a `(T, error)` pair. But each arm of
`return match method { .line_search { s.line_search() } … }` is an
expression, not a return, and V refuses a bare result there. It has to be
`s.line_search()!`, which yields the value or propagates the error
unchanged, a custom `NewtonError` included
([numeric/newton.v](../numeric/newton.v)). The same goes for
`return if c { f() } else { g() }`.

**A result isn't a value you can keep.** Go's `(T, error)` pair can go in a
slice; V's `!T` can't. `[flash.tvf(…), flash.pvf(…)]` is refused ("should
have either an `or {}` block, or `!` at the end"), and so is
`r := if c { f() } else { g() }` when f and g return results. A `!` on each
call compiles, but then a failure propagates, and you can't inspect it. To
keep calls whose failures you want to inspect, keep closures instead and
call them later. [flash/vf_test.v](../flash/vf_test.v) tests bad input with a map of
them:

```v
bad := {
	'β < 0': fn [m, z] () !flash.FlashResult {
		return flash.tvf(m, 250.0, -0.1, z)
	}
	// …
}
for name, call in bad {
	call() or {
		assert (err as flash.FlashError).kind == .bad_input, name
		continue
	}
	assert false, '${name} was accepted'
}
```

Nor can a result be an argument: `fn kind_of(r !State) Failure` is refused,
"result type arguments are not supported". The other way to check many
calls' refusals is a small function per call that handles its own
`or {}` and returns what's checked, as
[water/if97/functions_test.v](../water/if97/functions_test.v)'s `pt_fails`
does: `_ := state_pt(p, t) or { return kind(err) }`.

**Interface methods and function types can take `mut` parameters**, so a
callback can fill buffers the caller owns, with no allocation and no
pointers: `numeric.System` is `eval(x []f64, mut f []f64, mut jac []f64) !`.
(The solvers take interfaces rather than function types because V never
frees a closure; see §3.) The tests wrap function values in a struct, with
a field `f fn (x []f64, mut f []f64, mut jac []f64) !`. A struct field of
function type must be `@[required]` or given a default: V flags one that
would otherwise start as a nil function ("uninitialized `fn` struct fields
are not allowed").

**A smart-cast interface's field inside `${}` doesn't compile.** After
`if m is thermo.Cubic { … }`, `m.kij[i]` works, but `println('${m.kij}')`
makes C that casts through `_object` twice, and both tcc and gcc refuse it
("has no member named `_object`"). Take the field into a local first,
`kij := m.kij`, and interpolate that. A report to make upstream.

**Nor a smart-cast sum-type parameter inside an `or` block's `${}`.**
With `fn read(a json2.Any) !int`, after `if a is string`, the line
`return pick(a) or { error('no ${a}') }` makes C that hands
`json2.Any.str` the value where it takes a pointer: tcc refuses it
("cannot convert 'struct json2__Any' to 'struct json2__Any *'"), and V
then builds with gcc: a test that builds in 37 s under tcc was still
building after ten minutes. `pick(a)` outside the `or` block is fine. Take it into a local
first, `name := a`, and use `name` in both places: a probe built under
tcc both ways, the first refused and the second printing `no two` (M14
step 8, `service/units.v`'s `unit_set_from`). A slow test build may be
this: V's warning names tcc's error.

**`import runtime` builds on Windows since V 0.5.3.** With 0.5.2, tcc couldn't
parse the `psapi.h` it includes, so reflux counted the processors with a C call
of its own until M15; `reflux study` now asks `runtime.nr_cpus()`.
`v vet` checks style, not types, so it wouldn't have warned about that or
about `a + b` on arrays: build what you change.

**`v -check` type-checks without building,** as `go vet` does with types
or `go build` with no output: `v -W -check tools/check.vsh` scans, parses
and checks every function, makes no C and runs nothing. That last part
matters for a `.vsh`, which a plain build would also run. It takes about
0.8 s here. A probe, `x := 3` then `y := x + "a"`, failed with
"operator `+` cannot concatenate `int` and `string`", exit 1.
[tools/affected.vsh](../tools/affected.vsh) runs it on changed scripts and
`tools/` programs, which no test compiles (M12 step 0).

**Double-quoted strings interpolate too.** `'${x}'` and `"${x}"` are the
same in V, unlike Go's `"..."` and backquoted raw strings. A script that
builds V source as text has to use raw strings, `r'${x}'`, or it
interpolates its own variables.

**An apostrophe in a single-quoted string ends it, and the error lands far
away.** `println('expander by DWSIM's S: …')` closes the string at `DWSIM`. In
[flowsheet/dwsim_test.v](../flowsheet/dwsim_test.v) the parser carried on and
reported "unexpected token `}`" 64 lines further down, at the end of a later
function. When an error makes no sense where it points, look above it for a
`'s`, and write such a string in double quotes, as `v fmt` prefers anyway.

**Options compare with `==`.** `s.from == none` is whether there's a value,
and two Options are equal when neither has one or both have equal ones, as a
probe showed. Go would compare two `*string` by address, so you'd write a
helper; [flowsheet/golden_test.v](../flowsheet/golden_test.v) just writes
`g.from == w.from`.

**`v -o FILE script.vsh` builds the script and runs it too.** A `.vsh` is a
script: building it with `-o`, as you'd `go build -o` a command, also runs it
once, with no arguments. M7's step 12 had a ChemSep script build
`tools/column_sweep.vsh` with `-o` to run it later with `--cases`, and the
build ran the whole 1,200-column sweep first (probed on a one-line `.vsh`:
the build printed its output). `v run script.vsh args` is the way; it writes
`script.exe` beside the script, which a copy already running holds on
Windows, so a second `v run` of it fails to replace the binary.

**Reading stdin a line at a time: neither of V's own ways will do for a
service.** M14's service reads JSON-RPC requests from a pipe, one a line, and
must answer each before the next arrives (the application waits for it).
Probed in `spike/m14/serve_stub` (2026-12-15), V 0.5.2 on Windows:
- `os.get_raw_line()` reads a byte a call: a 2 MB line took 5.5 s through a
  pipe and 15.7 s from a redirected file.
- `io.new_buffered_reader(reader: os.stdin()).read_line()` holds a line back
  until the next one arrives (line 1 answered at line 2), so a caller waiting
  for each answer deadlocks: the Tauri probe hung.
- `os.stdin().read(mut buf)` is C's `fread`, which waits to fill `buf`: the
  same hold-up, until 64 kB or the pipe's end.
- `os.fd_read(0, 65536)` is C's `read` on file descriptor 0, which returns
  what the pipe has. A line reader over it (keep the bytes after the last
  newline for the next call) answers each line as it arrives, and reads 2 MB
  in 0.3 s. Go's `bufio.Scanner` behaves like this out of the box.

**V's TOML positions are scalars' only, and one byte late.** `toml.ast`'s
`token.Pos` (offset, length, line, column) is on each scalar value: a string
(quotes included), a number, a bool, a date. Tables, keys, arrays and inline
tables have none. Its `pos` is one past the value's first byte: on all
144,854 scalars of the repository's 717 TOML files, `pos.pos - 1` is the
first byte and `pos.len` the length (`spike/m14/spans`, 2026-12-15). M14's
span scanner gives keys and tables their ranges itself, held against those
positions.

**A string slice is a copy, so `text[i..]` in a loop is quadratic.** A Go
slice of a string shares its bytes; V 0.5.2's `s[a..b]` allocates and
copies them (its strings end in a zero byte, so a slice can't share): the
slice's `.str` pointer isn't the text's. `text[i..].starts_with('y')` at
every `i` of a 200,000-byte text took 41 s, comparing `text[i]` in place
3 ms (probed 2026-12-15). M14 step 2 found two such loops: the span
scanner's header close and `check_text`'s triple quotes, which cost 108 ms
on a 1,050-unit flowsheet (1.5 ms compared in place).

**An Option field assigned `f() or { ...; none }` doesn't build.** With
`db ?Db` a field and `f` returning `!Db`, `s.db = f() or { log(err); none
}` type-checks, and V 0.5.2 writes C that assigns an option to the plain
struct: tcc refuses it, then gcc (`incompatible types when assigning to type
'main__Db' from type '__v_option'`).
An if-guard builds: `if db := f() { s.db = db } else { log(err) }` (probed
2026-12-15; found in M14 step 2's server).

**Windows hands a program's stdin over in text mode.** C's runtime there
turns each CRLF read from file descriptor 0 into LF (seen in step 1: a
request sent with CRLF arrived without its CRs), unless the descriptor is put
in binary mode:
`C._setmode(0, C._O_BINARY)` with `#include <io.h>` and `<fcntl.h>` in a
`_windows.c.v` file (`service/stdio_windows.c.v`). A protocol that counts
bytes, as LSP's `Content-Length` does, is broken by the translation; Go's
`os.Stdin` is binary already. The service sets stdout
so too, for the bytes it writes to be the bytes sent.

**V's TOML errors place themselves by an excerpt, not a line.** Most of
V 0.5.2's `toml` errors, its checker's and its parser's, carry no line:
they end `... in ...EXCERPT...` (or `in this (excerpt): "...EXCERPT..."`),
the text ten bytes either side of the token's position (`Scanner.excerpt(pos,
10)`), each newline written as `\n`. The one with a `(line,col)` is an
escape's, and that's inside its string, not the file. `flowsheet`'s
`syntax_error` finds the excerpt in the text when it's there once, which
gives the line; before M14 step 2 an escape's error was put on line 1. The
parser also reads one comma before an array's first element and any comma
after a newline inside one (`[,1]`, `[1,\n,2]`), and one before an inline
table's first key (`{,a = 1}`), which TOML refuses.

**V's TOML wants a table before its own sub-tables,** when its name has two
parts or more: `[study.s.report]` and then `[study.s]` is refused, "key
`study.s` is already declared", and so is `[study.s]` after `[[study.s.vary]]`.
TOML allows both, and Python's `tomllib` reads them. `[a]`
after `[a.b]` is taken (0.5.3, a probe, M15 step 4). So `reflux/edit` puts a new
table above the first of its own sub-tables (`table_place`).

**A `_test.v` file can't count on another's helpers,** even inside a module
(`module service` at its top): a helper in `server_test.v` isn't seen from
`diagnostics_test.v`, though `v test` may build the two into one program
(§1). Go compiles a package's test files together. Put shared helpers in the
module's own code, or repeat them.

**An `or` block whose value is an error built with `[]` breaks tcc.**
`return opt() or { fail('why', []) }`, the error the block's value, makes C
that uses an array literal's temporary before declaring it: tcc refuses it
(`'__arr_lit_2' undeclared`), and gcc after it. Write `or { return fail('why', []) }`:
the same in V, and C that builds (`.claude/probes/arrlit`, M14 step 4). An
array literal inside `.any()` or an `if` expression's arms is fine. Go has
no hidden temporaries to misplace.

**A copied interface value still reaches the caller's object.** A watcher
passed in a `@[params]` struct's interface field, `watch Watcher =
Unwatched{}`, then copied, `mut w := p.watch`, and called, `w.stop()`,
changes the `&Counter` the caller gave: copies of an interface share what
it points to, as Go's interface holding a pointer does. That's how one
cancel flag reaches a study's every worker and every solve inside it
(`.claude/probes/watcher`, M14 step 5: three calls in the loop and one
through a second copy, and the caller's count was 4). Give it a pointer
(`&Counter{}`, or a `@[heap]` struct), so there's one object to share.

**`==` on arrays of floats compares numbers, not bits,** since V 0.5.3, as Go's
`slices.Equal` does: `[0.0] == [-0.0]` is true, and an array with a NaN isn't
equal to itself. V 0.5.2 compared the memory, so the first was false and the
second true. A test that means "the same bits" says so:
`a.map(math.f64_bits(it)) == b.map(math.f64_bits(it))`
([flowsheet/format8_test.v](../flowsheet/format8_test.v), M15 step 2).

**`match` on an enum must name every case or have an `else`,** which Go's
`switch` never asks. V 0.5.2 let some through, and the case left out gave `''`
or zero without a word (probed); 0.5.3 refuses them ("match must be
exhaustive"). It found three in reflux ([fit/rates.v](../fit/rates.v) had one,
M15 step 2).

**A string of several words right after `&& … in` can be misread.**
`cond && 'two words' !in xs` is refused in V 0.5.3 ("only `c`, `r`, `js` are
recognized string prefixes"). Swap the halves, or put the test in brackets. It's
fixed on V's `master` (`c6ab515bf`, 2026-12-16), after the commit reflux pins.

## 15. Exercises

Three small ones to do in this repo while learning V.

1. **Boston–Mathias α.** Boston & Mathias (1980) replace the Soave form
   above Tc with an exponential that stays positive. Add it as a new `Alpha`
   variant. The compiler will list every `match` that needs a branch, and
   [thermo/alpha_test.v](../thermo/alpha_test.v) shows what to check: α(1) = 1,
   α′ and α″ against finite differences, and continuity with Soave at
   Tr = 1.
2. **Second virial coefficient.** Write
   `fn second_virial(m Model, t f64) f64` for a pure component, using
   B = lim_(V→∞) V·F/n² (evaluate at a very large V). Then check something
   [design.md](design.md) says: at zero pressure the Joule–Thomson
   coefficient tends to (T·dB/dT − B)/Cp⁰, not to zero.
3. **Benchmark.** Time one million `solve_tp` calls under tcc, then under
   `v -prod -cc gcc`. Compare the same loop written in Go.

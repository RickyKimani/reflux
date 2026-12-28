# Contributing to reflux

Thanks for helping. A bug report, a number that looks wrong, or a page that lost
you is as useful as code.

## Reporting something

[Open an issue](https://github.com/RickyKimani/reflux/issues/new/choose) and pick
the form that fits. The most useful thing in it is the flowsheet's text, cut down
to the smallest one that still shows the problem.

Known faults and work put off are in [docs/deferred.md](docs/deferred.md), so look
there first. For a security problem, see [SECURITY.md](SECURITY.md) instead.

## Before you write much code

Open an issue first for anything larger than a fix: a new unit, a new model, a
change to the file format. [docs/roadmap.md](docs/roadmap.md) says what's planned,
and it saves you building something that's already under way.

## Building it

You need gcc (on Windows, MSYS2's UCRT64 one) and [V](https://vlang.io) at the
commit in [.v-version](.v-version). Another V may not build it.

```bash
v -prod -cc gcc -o reflux .
```

The application also needs Node, pnpm and Rust: [docs/ui.md](docs/ui.md) says how
it's built. The Python package needs [uv](https://docs.astral.sh/uv/):
[docs/python.md](docs/python.md).

## Checking it

```bash
v run tools/affected.vsh         # only what your change can reach
```

```bash
v run tools/check.vsh            # everything in V: about an hour
```

```bash
v run tools/python.vsh test      # the C API and the Python package
```

For the application, in `ui/`:

```bash
pnpm install
pnpm check && pnpm lint && pnpm format:check && pnpm test
```

CI runs all of it on Windows and Linux for every pull request, so you needn't run
the long ones yourself.

## What a change needs

- **A test that fails without it.** For a formula, hold it to something
  independent: a published table, a worked example, or another library. Reference
  numbers go in `testdata/`, with where they came from in its README.
- **A source.** Say which paper or book an equation or a constant is from, beside it.
- **An answer or an error, never a guess.** A solver returns a result only once it
  has checked it. Anything else is an error that says what went wrong.
- **SI inside.** Units are converted only on the way in and out.
- **Answers that stay put.** If a report in `testdata/flowsheets/golden/` moves, say
  which and why, there and in [CHANGELOG.md](CHANGELOG.md).
- **Clean origins.** reflux is under the MIT licence. Don't copy code or data from
  a program under the GPL, or from anywhere whose licence doesn't allow it. Comparing
  answers with one is fine.

[docs/design.md](docs/design.md) explains how the thermodynamics is built. If you're
new to V, [docs/v-for-go.md](docs/v-for-go.md) explains it through this code.

## Pull requests

Branch from `main`, keep to one thing, and say what changes and why. By opening one
you agree that your work is released under reflux's [licence](LICENSE).

# reflux's website

Plain files, built from the repository and served by GitHub Pages at
<https://rickykimani.github.io/reflux/>. Nothing runs on a server, and a page
fetches nothing from anywhere else.

## Building it

You need Node 24, pnpm 10, Python 3.11 or later, and reflux at the version in
[v.mod](../v.mod). From this folder:

```bash
pnpm install
node build.mjs --reflux ../reflux.exe --serve
```

Then open <http://localhost:4173/reflux/>. The build takes about half a minute the
first time and a few seconds after that, since it keeps each flowsheet's solution in
`.cache/` until its text or the version changes. It writes `dist/`.

| Option | |
|---|---|
| `--reflux FILE` | The program that solves the flowsheets. Or set `REFLUX_EXE`, or have it on your PATH. |
| `--from DIR` | The checkout to describe, if it isn't this one. |
| `--serve` | Serve it here once it's built. |

If your Python has another name, give it in `PYTHON`.

The build stops if a link leads nowhere, if a timing it quotes has gone from
[benchmarks.md](../docs/benchmarks.md), if a flowsheet no longer solves, or if a public
name of the Python package has no place in the reference. A line that begins with
`note:` is worth reading, and stops nothing.

## What's where

| | |
|---|---|
| `build.mjs` | The frame every page has, the copies, and the check of every link. |
| `pages/` | One file for each part of the site. The words that are only the site's are here. |
| `lib/source.mjs` | The checkout: its version, its documents, its timings, and reflux solving. |
| `lib/text.mjs` | Markdown, docstrings and code as HTML. |
| `lib/drawing.mjs` | Flowsheets drawn by the application's own code, `ui/src/lib/`. |
| `lib/reference.py` | The Python package's names, signatures and docstrings. |
| `static/` | The styles, the fonts and the scripts, copied as they are. |
| `depropanizer.toml` | The home page's column. |

What the site takes from elsewhere is changed there: a guide in `docs/`, an example in
`examples/`, a method's description in its docstring. When a docstring or a guide names
a milestone ("M8's D5"), the build takes it out, and notes one it couldn't.

## When it's published

`.github/workflows/pages.yml` publishes it when a release comes out, when `site/`
changes on `main`, and when it's started by hand. The words and looks are `main`'s, and
all it describes is the last release's. If the build stops, the site stays as it was.

## At a release

A few sentences say what reflux has or hasn't, and nothing checks them:

- "What's in it" and "What it doesn't have yet", in `pages/home.mjs`
- "What's still slow", in `pages/fast.mjs`
- "What it can't do yet", in `pages/checked.mjs`

Put them right on a branch, built against the new version with the command above. Merge
it once the release is out, since a merge publishes at once.

A new public name in the Python package stops the build until `pages/python.mjs` says
which part of the reference it goes in.

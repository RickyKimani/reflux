# The user guide

`reflux-user-guide.pdf` shows how to set up a flowsheet in reflux, unit by unit.
It's written for the reflux in this repository, whose version is on its cover.

## Where things are

Each unit and each chapter has a folder of its own. When one changes, its folder
is the only one to edit.

    guide.typ            the order of the chapters, and nothing else
    style.typ            how it looks, and the pieces a page is made of
    units/heater/        one unit, 20 in all
      heater.typ           its words
      heater.toml          the small flowsheet its page shows
      heater.mjs           that flowsheet's other runs, and what reflux must refuse
      results/  img/       made by the tools: reflux's answers, and the window's pictures
    chapters/studies/    one chapter, 16 in all, laid out the same way
    facts/               made by the tools: the forms, the symbols, the logo
    tools/               make.mjs, and what it uses

## Changing a unit

Do it from this folder, once `pnpm install` has been run in `ui/` and reflux is built
(`v -o reflux.exe .` in the repository's folder).

1. Edit `units/heater/heater.typ`, and `heater.toml` if its example changes.
2. Run `node tools/make.mjs --pictures heater`. It solves that unit's flowsheets,
   takes its pictures again and compiles the whole guide.

While you're still writing, `node tools/make.mjs --only heater` compiles that
page alone into `preview/heater.pdf`, in a few seconds.

A new unit type needs a new folder under `units/`. The guide finds it by the
palette's own list, and doesn't compile until the folder is there.

## What keeps it true

- **No answer is typed.** The numbers are read from reflux's reports. A claim in
  words, such as "the hotter, the less methane", is checked by a `sure` beside it.
- **The settings are the form's.** Their names and order are read from the
  application's source. If a key is added, renamed or taken away, the guide
  doesn't compile, and the message names the file to edit.
- **What reflux refuses is run.** The messages under "If it won't solve" are its
  own. If it stops refusing one, `make.mjs` says so.
- **The pictures are the application's,** taken by a script that fills in the
  forms as the steps say.

A number typed in a flowsheet, such as the heater's 100 °C, may be repeated in the
words. Change it in both.

## The tools

    node tools/make.mjs [--pictures] [--only] [NAME …]

With no name it does every part. It needs Node, Typst 0.15.1 and:

| Variable | What it is | If it isn't set |
|---|---|---|
| `REFLUX_REPO` | reflux's source, with the packages in `ui/` installed | the one this folder is in |
| `REFLUX_EXE` | the reflux built from it | `reflux.exe` in that source |
| `REFLUX_WINDOW` | its window, already built | it's built |
| `REFLUX_PYTHON` | a Python with NumPy and reflux, for the Python unit and the demo | those two aren't run again |
| `REFLUX_WINDOWS` | how many windows work at once, about 1 GB each | 2 |
| `TYPST` | the Typst to use | the one on the PATH |

Make it from a release's source, not from a branch being worked on, or the guide
will describe what nobody has yet. Commit the PDF with the pages it's made from.
`tools/lessons/shrink.py` makes new pictures small enough to keep: run it after
`--pictures`, then make the guide once more without.

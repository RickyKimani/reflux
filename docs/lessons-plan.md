# The lessons — a write-up for each worked example

The 25 flowsheets in `examples/` explain themselves in a few comments. Eighteen of
them also have a lesson: two to four pages with the steps, the pictures, the law
behind the answer, a sum by hand and things to try. Those are in the owner's
`reflux-extras/examples`, outside the repository. This plan brings them in, and keeps
them true as reflux changes.

It isn't a milestone. It has no version of its own, and what it adds to the
CHANGELOG goes in the next release's entry.

Status: **built and committed** (2026-12-27). Approved as drafted the same day, the PDFs
in the repository included. The steps' write-ups and the exit review are below. CI hasn't
run its part yet: it does at the first push.

## What the research found

Checked on 2026-12-27, on copies in a temporary folder.

### The lessons and the flowsheets

- **All 18 lessons' flowsheets are the shipped ones,** line for line once the
  comments are left out. So a lesson needs no flowsheet of its own.
- **Four folders have another name** than the example, and two lessons another title:

  | Lesson's folder | Example |
  |---|---|
  | `recycle` | `ammonia-loop.toml` |
  | `column` | `first-column.toml` |
  | `design` | `column-design.toml` |
  | `gas-pipe` | `dry-gas.toml` |

  "See why distilling gets stuck" is "Why distilling gets stuck" in the index, and "Make
  power from steam" is "A steam power cycle".
- **Seven say Beginner where the index says Intermediate:** `ammonia-loop`,
  `first-column`, `column-design`, `boiling-diagram`, `two-layers`, `dry-gas` and
  `hydrogen`.
- **Seven examples have no lesson:** `natural-gas` (Beginner), `depropanizer`,
  `water-butanol` and `co2-wash` (Intermediate), `methanol-plant` and `steam-reformer`
  (Advanced), and `fuel-cell` (Expert).

### What 0.12.0 changed

- **No number moved.** The 18 lessons read 136 reports. Made again with 0.12.0, all
  24,440 numbers in them are 0.11.0's to the bit.
- **A sentence did go wrong.** The ammonia lesson says that with a purge of 3% or less
  "the loop needs more than 100 passes, and reflux gives up". 0.12.0 solves 3%, 2% and
  1% in 55, 58 and 63 passes, because Wegstein's method now hands over to Broyden's.
  The sentence was typed, so no report could have caught it.
- **An instruction did too.** `two-layers` says that a feed's × drops what was typed.
  Since PR #19 it keeps it.
- **Some of reflux's results are typed.** Most numbers in the text come from the reports.
  But seven descriptions of pictures, in six lessons, have results typed in them, such as
  "27.081 °C, 50 kmol/h". So have a few sentences: `boiling-diagram`'s "about 3% in the
  liquid and 20% in the vapour", `steam-power`'s 276 °C, and the heat of reaction and K in
  `hydrogen`'s sum. I found these by searching, so step 2 reads every lesson for more.
- **The steps in 0.12.0's window:** `first-flash` was done from beginning to end. It made
  the shipped flowsheet, the window and the command line agreed, and of its seven
  pictures four are the same to the pixel. **The other 17 are untried:** the laptop ran
  out of memory, which made the window too slow for the script, so I stopped. Step 1
  does them.

### What it would weigh

The repository is 21.6 MiB packed.

| | Size | Notes |
|---|---|---|
| The sources: 18 `lesson.typ`, 18 `lesson.mjs`, the template and tools | 0.3 MiB | |
| The pictures the lessons use, 94 of 122 | 2.8 MiB | 1.1 MiB with 256 colours each. Packing them again without loss saves nothing. |
| The 18 PDFs | 3.1 MiB | 2.4 MiB packed. Moving only reflux's version in them adds 0.1 MiB. |
| The reports | 1.5 MiB | made again in 36 s |

The same sources give the same PDF, byte for byte, on one machine.

### What it would cost CI

- **Solving and compiling:** 36 s for the 136 reports and 4 s for the 18 PDFs, four at a
  time on this laptop.
- **Doing every lesson's steps in the window:** 52 s for the one that ran here, much of it
  starting up. CI's Ubuntu machine does the 78 browser tests in 4 minutes, so I expect
  about 5 for the 18 lessons. That's a guess until it's tried.
- **There's room.** `ubuntu / package`, which already has reflux, Node and a browser, takes
  11 minutes. The longest job takes 44, so the whole run wouldn't get longer.

### The application can't open a web page

It has no permission to, and no plugin for it. A link to a lesson needs Tauri's own
`opener` plugin, which hands an address to the system's browser.

## Exit criteria

1. **Every one of the 18 lessons is in the repository,** under its example's name, and
   uses the shipped flowsheet and not a copy.
2. **Every number reflux works out is read from a report** that the present reflux gives,
   those in the pictures' descriptions too. What's typed is what the reader types,
   measured data and constants, each with its source.
3. **Every statement about what reflux does is checked,** such as a refusal or how many
   passes a loop takes: a lesson doesn't compile if its statement is false.
4. **The steps work as written in the present window,** and make the shipped flowsheet.
5. **CI fails when a lesson is out of date:** a number, a statement, a step, or a PDF that
   isn't its source's.
6. **A reader finds a lesson** from `examples/README.md`, the application and the command
   line's download, each in one click or one line.
7. **The wording is ours.** Each lesson is read against its sources, and none repeats a
   textbook problem's words.
8. **The examples' and the packing tests pass,** no golden report moves, and the downloads
   grow by no more than the README's lines.

## Decisions

| # | Decision | Recommended | Why |
|---|---|---|---|
| D1 | Where they live | `examples/lessons/`: a PDF for each lesson, and a folder beside it with its source and pictures. The flowsheets stay where they are. The tools go in `tools/lessons/`. | The draft of path-to-1.0 had a folder for each example, flowsheet and all. But 0.12.0 shipped the flowsheets side by side, and its README, `install.md` and downloads name them so. The start page, the packer and the test look only at the top folder, so a folder below it disturbs none of them. |
| D2 | What's committed | The sources, the pictures in 256 colours, and the PDFs. Not the reports, nor the 28 pictures no lesson uses. | About 3.8 MiB packed. With the PDFs there, one click on GitHub shows a lesson, and each tag has its own version's. With the pictures there, anyone can correct a sentence with only reflux, Node and Typst. |
| D3 | The names | Each lesson takes its example's file name, title and level, read from `index.json`. | One list to keep. It moves seven lessons from Beginner to Intermediate, as M15 decided. |
| D4 | `examples/README.md` | A third column, "Lesson", linked to the PDF. `examples_test.v` holds it to the PDFs that exist. `pack.py` writes the links as web addresses in the download's copy. | A link to a file that isn't in the download would be broken there. |
| D5 | The downloads and the release | No PDFs in them. `README.txt` gives the address, and the release's notes link to the tag's lessons. | They would take the command line's download from 3.9 MiB to about 6.5. Eighteen more files on the release's page would bury the installers. |
| D6 | The application | "Lesson" under an example that has one, on the start page and in Help › Examples. It opens the PDF of the window's own version in the browser, by Tauri's `opener` plugin, allowed for reflux's own lessons and nothing else. | It's where a beginner starts. The price is one more plugin and the need for a network. Putting the PDFs in the installer instead would add about 2.5 MiB to its 7.5. |
| D7 | CI: numbers and statements | At every push, in `ubuntu / package`: every report solved, every lesson compiled, and each PDF's words compared with the committed one's. Typst is pinned at 0.15.1, with its checksum. | About a minute. The words and not the bytes, since I haven't tried whether Linux gives the same bytes. A changed picture or curve isn't seen by this check. |
| D8 | CI: the steps | In the same job, each lesson's steps done in the window, and the flowsheet they make held to the shipped one. If that takes over 8 minutes, it moves to a step before each release. | A renamed button breaks a lesson with no number moving. |
| D9 | The pictures | All taken again from 0.12.0's window, on Windows. CI doesn't compare them. Afterwards, only when the window they show has changed. | They're of 0.11.0, and Linux draws letters differently. |
| D10 | What changes in the lessons | What's wrong or has changed: the two sentences above, the ways round 0.11.0's bugs where the shipped flowsheet still comes out, "You need reflux 0.12 or later". Nothing else. | You've accepted them as they are. |
| D11 | Specifications, studies and optimisations | Not added to these 18. They're taught in the lessons still to write. | 0.12.0 has forms for them, but the 18 are complete without. |
| D12 | The seven without a lesson | Not in this change. The README's column stays empty for them. Then one at a time, in this order, each for you to accept: `natural-gas`, `depropanizer` (with a specification), `co2-wash` (with a study), `water-butanol`, `methanol-plant` (with an optimisation), `steam-reformer`, `fuel-cell`. | Each is new writing, with a sum by hand and a source to find. `fuel-cell` comes from your CAT 1, so what it may cite is yours to say. |
| D13 | The version | None. The CHANGELOG's words wait at the end of this plan, as the command line's did. | The next version is yours to choose. The README's links work as soon as this is merged, and the application's with the next release. |

**If you'd rather not have PDFs in the repository** (D2), the alternative is that CI
makes them and each release carries them, as single files or a zip. It saves about 2.4
MiB. But GitHub then downloads a lesson and doesn't show it, a lesson between releases
can't be read at all, and the release's page gets longer.

## Steps

1. **The lessons, brought in.** Copied from `reflux-extras`, which stays as it is, and
   renamed. The tools moved to `tools/lessons/`, using the shipped flowsheets. Every
   lesson's steps done in 0.12.0's window, one at a time, the pictures taken again, and the
   wording put right. The first lesson that needs a real change is shown to you before the
   others. **— done**
2. **The checks.** The typed results read from reports, each statement about reflux
   checked, runs that must be refused, and CI's part (D7, D8), timed. **— done, but for
   CI's own run**
3. **Finding them.** `examples/README.md` and its test, `pack.py`, `README.txt`,
   `install.md`, and the repository's README. **— done**
4. **The application's link** (D6), with its browser tests, its screens and `ui.md`. It can
   be left out, and the rest still stands. **— done**
5. **The end.** Planted mistakes in each check, `docs/design.md`, `ui-design.md`,
   `testdata/README.md` if it needs a row, `docs/deferred.md`, `CLAUDE.md`, and the exit
   review here. **— done**

The only V that changes is a test, so I'd run `affected.vsh` and not the full tcc check.
CI runs the full one at the push.

## Not here

- The seven lessons still to write (D12), and new examples.
- A web version. Typst's HTML leaves out the grids and the pictures in them. The website is
  1.0's, in the path-to-1.0 draft.
- One book of all the lessons.

## What was built

### Step 1, the lessons

- **All 18 are in `examples/lessons/`,** each PDF three pages. The template's opening takes
  the title and level from `index.json`, and so does a lesson that names another.
- **The steps work in 0.12.0's window.** Each lesson's make the shipped flowsheet, and what
  the window shows after each thing to try is the command line's CSV, byte for byte.
- **The 94 pictures are of that window,** in 256 colours.
- **What the words changed:** `ammonia-loop`'s second answer (shown to the owner first, who
  said to go on), `two-layers`' feed form, `column-design`'s way to the column it's measured
  against (Help › Examples, in place of the last lesson's own file), and the version, the
  titles and the levels. Every PDF was compared with the original word by word: nothing
  else differs, and no number moved.

### Step 2, the checks

- **`tools/lessons/make.mjs`** solves 148 reports (77 runs, 4 that must be refused, 67 of
  other commands or of the sums' data) and makes the PDFs. All 18 take 23 s with
  `--check`, which compares words and leaves the PDFs alone. Done in the window too, two
  at a time, a lesson takes half a minute to two minutes, and all 18 nine to eleven here.
- **`sure`** holds what a sentence claims to the reports: 96 of them. A lesson whose claim is
  false doesn't compile, and the message is the claim.
- **`refused`** is what reflux must refuse, and what it must say. A run there that
  solves, or fails for another reason, fails the lesson.
- **The sums by hand** read ChemSep's constants from `data/components/`, so a sum
  can't quote a number the data doesn't have.
- **CI** (`ubuntu / package`) has two steps more: Typst 0.15.1 by its checksum, with
  `pdftotext`, and `make.mjs --steps --check` with 20 minutes to do it in.

### Step 3, finding them

`examples/README.md` has a Lesson column, held to the PDFs there are by
`service/examples_test.v`. In the command line's download, `pack.py` makes its links web
addresses at the version's tag, and `README.txt` names the folder there. `install.md` and the
repository's README say where they are.

### Step 4, the application's link

- **Lesson** is at the foot of an example's cell, on the start page and in Help ›
  Examples. The cell is now a box with two buttons in it, since a button can't hold another.
- **The address** is the PDF's at the window's own version. A window built from
  here still calls itself 0.12.0, whose tag has no lessons, so GitHub says the page isn't
  there. The next release's will be. The released 0.12.0 has no Lesson link at all.
- **The permission** (`capabilities/default.json`) allows `examples/lessons/*.pdf` at a
  version's tag, and refuses an address with `..` or `%` in it. The pattern alone let
  one with `..` through to anyone's repository: a test found it.
- **Tried in the built application:** its own test sees another site refused, and one click
  opened the right address in Edge. No test does that click, since it opens a real browser.
- **The start page's bouncing scroll bar** (M15's step 9) still has its test: with the
  fix out, the taller cells bounce at 680 px where the shorter ones did at 640, and it
  tries both.
- Eight screens made again: the start page's six and the examples' two.

### Step 5, planted mistakes

48, each in a copy of the tree, and all caught:

| Where | Planted | Caught by |
| --- | --- | --- |
| The lessons and what they read | 14: the shipped flowsheet, a title or a level changed; a false claim; a run that should be refused solving, or refused for another reason; words changed and the PDF not; two reports of one name; a picture unused, missing or in all its colours; a page spilled | `make.mjs --check` |
| The steps | 6: another flow typed, another temperature tried, a picture not taken, an answer with no run, a refusal that isn't one, a button renamed in the window | `make.mjs --steps --check` |
| The link's address and permission | 10: another version's, the flowsheet's, any site or page allowed, `..` or `%` let through, the plugin's own default allowed, a lesson promised or forgotten | `ui/test/examples.test.ts` |
| The link in the window | 4: on an example with none, opening the example, out of the keyboard's reach, a refusal not said | the browser tests |
| The README's column and the folder | 8: a PDF, a folder or a script missing, a lesson of no example, a link missing, wrong or to nothing, `examples.json` stale | `service/examples_test.v` |
| The download | 6 at the packer's links and words, one a link to no lesson | `python/tests/test_install.py` |

One line no test can hold: `open_js_links_on_click(false)` in `lib.rs`. The page has no
links, and the permission would refuse one anyway, so nothing differs without it.

### Found by the last run of all 18

On a busy laptop `hydrogen`'s steps stopped at a thing to try. Auto-solve leaves alone a file whose
last solve took over a second, and this one had taken 1.6, so the script waited for a solve
that never came. CI's machines would have met it too. The scripts now count every solve as
quick, as the browser tests do, and five lessons' own limits of 5 to 8 s are out, leaving
30. Proved both ways: with every solve counted slow the lesson fails, with every one quick it
passes.

### Found besides

In `docs/deferred.md`: `reflux kinetics check` and `explain` refuse a flowsheet of format 9,
a splitter's name can touch its mark, and `affected.vsh` takes the lessons' pictures for 67
tests' data by their names. The seven lessons still to write (D12) are there
too.

## Exit review

1. **Every lesson is in the repository: met.** 18 of 18, under their examples' names, on the
   shipped flowsheets.
2. **Every number is read from a report: met.** Each lesson was read for typed ones.
   What's typed is what the reader types, measured data and constants, with their sources.
3. **Every statement about reflux is checked: met,** by 96 claims and 4 refusals.
4. **The steps work as written: met,** in 0.12.0's window on Windows. CI's will be the first
   run on Linux.
5. **CI fails when a lesson is out of date: built, not seen.** Here, every mistake planted
   in a lesson was caught by the command CI runs. CI itself hasn't run it, and
   its first run says whether the steps stay at every push (D8: 8 minutes at most) or move to
   before each release. On this laptop, busy, they took 9 and 11.
6. **A reader finds a lesson: met.** One click in `examples/README.md` and in the application,
   one line in the download's `README.txt`. The application's and the download's links lead
   somewhere from the next release on.
7. **The wording is ours: met.** Every run of eight words in the lessons was looked for in the
   owner's separations books and notes that hold text, 16 of them and 1.6 million words:
   Seader's, Wankat's, Coulson and Richardson's and Sinha and De's among them. One run is
   shared, "is the mole fraction in the vapour and x", where a lesson names its symbols.
   Dutta's, Treybal's and Anantharaman's books, and eight sets of notes, are scans, so they
   weren't compared.
8. **The tests pass and nothing else moved: met.** No golden report or answer changed.
   Passed here: all 18 lessons' steps and PDFs, the 1,570 unit tests, the 78 browser tests, the
   built application's 4, svelte-check, lint and Prettier, the packing tests and the wheel's,
   and the 79 V test files `affected.vsh` picks. Eight browser tests failed at first, on a
   laptop running too much at once, and passed when run again on their own.

The PDFs weigh 3.1 MiB and the pictures 1.1, against the 3.8 the plan expected of both.

## For the CHANGELOG

These go in the next version's entry, which isn't begun here.

- Added: a lesson for eighteen of the examples, in `examples/lessons/`: how to build it in
  the application, why it answers as it does, a sum by hand to check it with, and things to try.
- Added: Lesson, under an example on the start page and in Help › Examples, opens it in
  the browser.

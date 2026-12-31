#import "/style.typ": *
#show: chapter.with(
  "text",
  "The file, the command line and Python",
  lede: [A flowsheet is a short text file. You never have to open it, but it's there when that's quicker, and other programs can use it.],
)

=== The text

Press #keys[Ctrl][E] to switch between the drawing and the text. They are the same thing: change one, and the other follows. This is the flowsheet from #see("start"), whole:

#from-file("chapters/start", starts: ("format", "# ", "[components", "[model", "[feed", "[unit"))

Each table in square brackets is one thing, and its name follows the dot. A unit's inlets and outlets name streams, and two units are joined by naming the same one. The file is in a format called TOML, and a line that begins with #raw("#") is a note to yourself.

The editor underlines a mistake as you type and says what's wrong. Rest the pointer on any word to have it explained. The #ui[In the file] part of each unit's page shows its table.

The file also keeps where you put each unit, in a #raw("[diagram]") table. Leave that out, and reflux lays the drawing out for you.

=== The command line

It solves the same files with no window, which suits a script or many files at once. It's a download of its own, #raw("reflux-" + app.reflux + "-windows-x64.zip") or #raw("reflux-" + app.reflux + "-linux-x64.tar.gz"), and there's nothing to install: unpack it, and run the program inside.

#table(
  columns: (78mm, 1fr),
  head([Type], [What it does]),
  raw("reflux solve plant.toml"), [Solves it and prints the streams.],
  raw("reflux solve plant.toml --csv out.csv"), [Writes the streams to a file too. #raw("--json") writes everything.],
  raw("reflux study plant.toml cooling"), [Runs the study of that name.],
  raw("reflux optimize plant.toml best"), [Runs an optimisation. #raw("fit") runs a fit.],
  raw("reflux reconcile plant.toml morning"), [Fits the flowsheet to a plant's readings. #see("reconciling")],
  raw("reflux dynamic plant.toml surge"), [Runs it through time. #see("dynamics")],
  raw("reflux envelope plant.toml --stream gas"), [Traces a stream's phase envelope.],
  raw("reflux water T=450degC P=40bar"), [Looks up steam.],
  raw("reflux help solve"), [Says what a command takes.],
  table.hline(stroke: 0.4pt + rule),
)

=== Python

For a notebook, a loop of your own, or a unit reflux doesn't have. Install it with #raw("pip install reflux-sim"). It's still #raw("import reflux"):

#code(read("demo.py").replace("\r", "").trim(), lang: "python")

#lead[It prints:]

#code(read("results/demo.txt").replace("\r", "").trim())

Results are in kelvin, pascals, moles a second and watts. #see("python") shows how to write a unit of your own.

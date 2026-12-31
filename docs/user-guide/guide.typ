// The user guide, in order. Each unit and each chapter is a file of its own:
// change that file, and nothing else, when the thing it describes changes.
#import "style.typ": *
#show: guide

#let chapters = (
  "First steps": ("start", "window"),
  "Setting up a simulation": ("basis", "feeds", "diagram", "numbers", "reactions"),
  "The units": (),
  "Solving and results": ("solving", "results", "specifications", "studies", "plots", "reconciling", "dynamics"),
  "Beyond the window": ("text", "keys"),
)

#if only == none {
  cover()
  contents()
}
#for (title, names) in chapters {
  if title == "The units" {
    if only == none { units-overview(title) }
    // Every unit the palette has, in its order.
    for g in app.groups {
      for t in g.types { if only == none or only == t { include "units/" + t + "/" + t + ".typ" } }
    }
  } else {
    if only == none { part(title, names) }
    for n in names { if only == none or only == n { include "chapters/" + n + "/" + n + ".typ" } }
  }
}

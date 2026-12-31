# reflux serve

`reflux serve` is reflux as a service: the application's (M14) one way into
reflux, and any editor's or script's that speaks JSON-RPC. It reads requests
on stdin and writes answers and notifications on stdout until it's told to
exit or stdin closes. Its editor methods are the Language Server Protocol's
(3.17), so an editor that speaks LSP gets diagnostics, colours, hover,
completion and navigation in a flowsheet file; its own methods are named
`reflux/…`.

Every action the application takes is a text edit or one of these requests,
and each has a twin on the command line or in Python whose result is the
same bytes. `ui/parity.json` lists them, and `parity_test.v` runs each pair
on the golden flowsheets (M14's D19).

```
reflux serve           # one JSON message a line
reflux serve --lsp     # LSP's Content-Length framing
```

## Messages

- **JSON-RPC 2.0,** every message an object with `"jsonrpc": "2.0"`. A
  request has an `id`, a number or a string, which its answer carries back;
  a notification has none and gets no answer. Batches (arrays of messages)
  are refused.
- **Framing.** By default each message is one line of UTF-8 ending in LF
  (`\r\n` is taken too); reflux writes its messages so, with no line breaks
  inside them. With `--lsp`, each is LSP's `Content-Length: N` header, a
  blank line, then N bytes; reflux writes `Content-Length` alone. A message
  longer than 64 MiB, headers longer than 8 KiB, or a header without a
  length is refused with a parse error (`id` null) and the stream read on
  from the next cut.
- **Order.** Answers to the editor methods and edits come back in the order
  asked. The runs (below) go to one worker thread, in the order asked, and
  are answered when they finish, so their answers can come after later
  requests'.
- **Never a panic.** A message reflux can't read, or one nested deeper than
  64, gets an error, and the session goes on.
- **Positions** are LSP's: a line from 0 and a character in it. The
  character counts UTF-16 code units unless the client offers `utf-8` in
  `capabilities.general.positionEncodings`, when it counts bytes.
- **Numbers** in answers are SI and read back as the same double, as the
  reports' are ([report-format.md](report-format.md)); a run's tables are
  in the session's unit set (below).

### Errors

An error's `code` says what kind; its `message` says why, in words, and
where a name was misspelt what it may have meant.

| Code | Name | When |
|---|---|---|
| −32700 | ParseError | the message isn't JSON, or a frame is refused |
| −32600 | InvalidRequest | not a JSON-RPC 2.0 message; a batch; too deep; initialize twice; a request after shutdown |
| −32601 | MethodNotFound | no such method (with the nearest) |
| −32602 | InvalidParams | a parameter missing or of the wrong type; a document that isn't open; a version not after the last |
| −32603 | InternalError | reflux's own fault: a report to make |
| −32002 | ServerNotInitialized | a request before `initialize` |
| −32800 | RequestCancelled | a run cancelled by `$/cancelRequest`; its `data` has what it had done |
| −32801 | ContentModified | an edit asked of a version that's no longer the document's |
| −32803 | RequestFailed | a request reflux understood and can't do: an edit refused, a file that doesn't load, a run that can't begin |

A run that fails in the model's terms (a flowsheet that doesn't converge, a
fit that can't) isn't an error: its answer is the command's report of the
failure, as `reflux solve` writes one.

## The session

### `initialize`

The first request; anything else before it is refused (a notification
dropped).

- **Params:** LSP's `InitializeParams`. reflux reads
  `capabilities.general.positionEncodings` and
  `initializationOptions.units`, the unit set of the runs' tables and the
  hovers: reflux's by name, `"SI"` (the default), `"engineering"` or
  `"field"` (case aside), or a set of the user's own, `{"name": "Plant",
  "temperature": "R", "pressure": "psia"}`. A set of one's own names any
  of the quantities below by its key, each in one of its choices (or `""`,
  the quantity bare); the rest are SI's. A temperature or pressure
  difference takes its quantity's unit, so a unit must show the difference
  too: a gauge pressure (`barg`, `psig`) can't. A wrong set is refused
  with InvalidParams, its message saying the quantity, the unit and the
  choices (`initializationOptions.units: Plant: kg is no unit of
  temperature that shows its differences too: K, degC, °C, degF, °F, R`),
  and the session isn't begun.
- **Result:** `{"capabilities": {...}, "reflux": {"units": {...},
  "unitChoices": {...}}, "serverInfo": {"name": "reflux", "version":
  "0.13.0"}}`, the capabilities being the position encoding chosen,
  `textDocumentSync` (open and close, changes by range: 2), semantic tokens
  in full with their legend, hover, completion (triggered by `"`, space,
  `.` and `[`), definition, references and document symbols; `reflux.units`
  the session's set, its name and each quantity's unit by key, and
  `reflux.unitChoices` each quantity's choices, quantity's common units
  that show their differences, for a client's editor of sets.

| Unit set | Temperature | Pressure | Molar flow | Mass flow | Volume flow | Power | Molar H | Specific H | Fractions |
|---|---|---|---|---|---|---|---|---|---|
| SI | K | Pa | mol/s | kg/s | m³/s | W | J/mol | J/kg | 1 |
| engineering | °C | bar | kmol/h | kg/h | m³/h | kW | kJ/mol | kJ/kg | % |
| field | °F | psi | lbmol/h | lb/h | gal/min | Btu/h | Btu/lbmol | Btu/lb | % |
| key | `temperature` | `pressure` | `molar_flow` | `mass_flow` | `volume_flow` | `power` | `molar_enthalpy` | `specific_enthalpy` | `fraction` |

### `initialized`

A notification after `initialize`'s answer. The service reads the data
root's component data then, once a session, so that a document's first
check doesn't wait for it.

### `shutdown`

Answers every run already asked for, then answers `null`. After it, every
request is refused and every notification but `exit` dropped. To stop the
runs instead, cancel them first.

### `exit`

A notification: the process ends, with status 0 after `shutdown` and 1
without it. If stdin closes first, the same.

## Documents

The service keeps each open document's text, which the client sends; it
never reads an open document's file. Each is checked as it changes: its
diagnostics published, its spans and the model its last clean load built
kept for the requests below. Its directory is its URI's, for the files a
flowsheet names.

### `textDocument/didOpen`

`{"textDocument": {"uri", "languageId", "version", "text"}}`. The URI is
`file:///C:/…` or `file:///home/…`; another scheme is kept, with no
directory. Its diagnostics are published.

### `textDocument/didChange`

`{"textDocument": {"uri", "version"}, "contentChanges": [...]}`, each change
`{"range", "text"}` or `{"text"}` for the whole. The version must be after
the last. Its diagnostics are published.

### `textDocument/didClose`

`{"textDocument": {"uri"}}`. The document is forgotten, and an empty list of
diagnostics published for it.

### `textDocument/publishDiagnostics`

Sent by reflux after each open and change: `{"uri", "version",
"diagnostics": [...]}`, each `{"range", "severity", "source": "reflux",
"code", "message"}`, its severity 1 for an error. The range is the bytes the problem is about: the value,
the key, the place inside an expression. `code` is `"syntax"` for text
that isn't TOML, else the failure's kind as a report names it
(`"bad_file"`, `"bad_specification"`, `"bad_flowsheet"`, …). Loading stops
at a file's first error, so a document has one diagnostic, or none when it
loads; a document that read clean keeps its last clean model for the
requests below while it doesn't.

What a flowsheet still lacks is not an error: its `code` is `"unfinished"`
and its severity 3 (information), and a solve is refused until it's done.
From file format 9 a file loads with ports open, each one marked at its
`""`, `port in2 is open: join it to a stream to solve`; with a feed no unit
takes, at its name in `[feed.NAME]`, `feed spare goes to no inlet: join it
to a unit to solve`; with a closed loop that nothing says what goes round, at
the name of a unit of it, `nothing feeds the loop of valve, evaporator, …, so
nothing says what goes round it: a [loop] at one of its streams does`; with a
setting a unit needs left out or `""`, at its
`""` or at the unit's name in its header, `efficiency is missing`; and with
no unit, at its first line, `there is no unit yet: add one to solve` (but
for a file of fits, which has none). Such a file is clean: its edits are
taken and its model kept. An empty `[components] names` is unfinished too,
though it stops the load.

What a unit lacks also has LSP's `data`, `{"unit", "key", "one_of"}`, for a
client to say it in its own words and open the right field: `key` the port
or the setting's path in the unit's table (`"efficiency"`, `"fractions[1]"`,
`"conversions[0].reaction"`), `one_of` the settings any one of which would
do (`["outlet_P", "delta_P"]`, the first being `key`), or empty.

### `window/logMessage`

Sent by reflux: `{"type", "message"}`, 1 an error, 2 a warning, 3
information. A notification that couldn't be done (it has no answer to
carry why) is logged so.

## The editor

Each takes `{"textDocument": {"uri"}}`, and those at a place
`"position": {"line", "character"}` too; `null` where there's nothing to
say.

### `textDocument/semanticTokens/full`

`{"data": [...]}`, LSP's relative encoding, five integers a token. The
legend's types: `property` (a key), `number`, `unitOfMeasure`, `keyword`,
`variable` (a stream or unit's variable), `constant` (R, π, …),
`definition`, `function`, `family` (a model's), `species`, `namespace` (a
table), `operator`, `stream`, `enumMember`; its one modifier, `reading` (a
name an expression reads, for `in` bindings).

### `textDocument/hover`

`{"contents": {"kind": "markdown", "value"}, "range"}` or `null`: a
quantity in SI and the session's units, a unit of measure's dimension, a
reading's scale, a constant's value, a stream's ends, a compound's record
and source, an expression's name.

### `textDocument/completion`

`{"isIncomplete": false, "items": [{"label", "kind", "detail"}]}`: the keys a
table can have, a key's values (types, families, compounds, streams, units
of measure), names in an expression. Kinds are LSP's: 3 function, 6
variable, 10 property, 11 unit, 12 value, 14 keyword, 18 reference, 20
enum member, 21 constant.

### `textDocument/definition`

A name's definition as a `Location` (`{"uri", "range"}`), or `null`: a
stream's source, a unit's table, a definition's or reaction's.

### `textDocument/references`

Every use of the name at the position, as `Location`s; with
`"context": {"includeDeclaration": true}`, its definition too.

### `textDocument/documentSymbol`

The document's tables as `DocumentSymbol`s (`{"name", "detail", "kind",
"range", "selectionRange", "children"}`): the model tree and the outline.

## The basis

### `reflux/compounds`

`{"query"}` → `{"compounds": [{"cas", "name", "formula", "aliases",
"models": [{"model", "has", "source"}]}]}`: the data root's compounds
matching by name, alias, formula or CAS number, case ignored, whole matches
first, then those starting with it, then those holding it (at most 50; an
empty query the first 50). `models` says, for each model family that needs
parameters of its own (UNIFAC, Dortmund, PC-SAFT, CPA, IAPWS-95 and IF97 for
water), whether this compound has them and from where. Each compound has its
`structure` (ChemSep's structural formula, `CH3(CH2)3OH`) and `smiles`,
`""` where its file has none; its `constants`, `[{"name", "value", "unit",
"shown": {"value", "unit"}, "source"}]`, the molar mass, Tc, Pc, ω and Tb
in SI and as the session's unit set shows them (a temperature or pressure in
the set's unit, the molar mass in g/mol, ω bare), each value `null` where
its file lacks it; and its `file`, relative to the data root.

`{"textDocument"}` → the same for the document's own compounds, in its
order, each with `as`, the name the file gives it: from the text's load,
its own data directories included, or where the text doesn't load each
looked up in the data root, a name that isn't one answered
`{"as", "why"}`. A petroleum cut has `"table": "cut"`, no CAS number or formula, and
its boiling point, specific gravity and Watson K before its other constants, each
with whose estimate it is in `source`, or `"the file"`. A distillation curve is one entry,
`"table": "assay"`, with `cuts`, each as a cut's.

### `reflux/model`

`{"textDocument"}` → `{"model", "models", "pairs", "streams", "stale"}`:
the report's `model` section for the file's default model, each named
model's (`{"name", "report"}`), each pair of the file's compounds, a
distillation curve's cuts each by its own name, with
whether it has binary parameters and their source, and the streams by name,
the feeds and then each unit's outlets, as a report lists them. `stale` is true when the text no
longer loads and this is its last clean load's. A document that has never
loaded answers `{"model": null, "why"}`.

### `reflux/reaction`

`{"equation", "T", "textDocument"}` or `{"equation", "T", "components"}`:
an equation over a document's compounds or the ones named, at T (a quantity,
`"298.15 K"` by default). The answer is
`{"balanced": true, "species", "nu", "standard": {"T", "dH", "dS", "dG",
"ln_K", "source"}}`, its standard values in the ideal gas at 1 bar;
`"standard": null` with `why` where they can't be had; or
`{"balanced": false, "why", "column", "imbalances": [{"element", "left",
"right"}], "suggestion"}`, the balanced equation suggested.

### `reflux/values`

`{"textDocument"}` → `{"values", "stale"}`: the document's TOML as JSON,
read by the parser `load` reads it with, each table's keys in the file's
order, a date or time as its text, a float that isn't finite (TOML's `inf`
and `nan`) `null`. The basis editors' fields show it. A text that doesn't
parse answers its last that did, `stale` true; one that never has,
`{"values": null, "stale": true, "why"}`.

## The diagram

### `reflux/flowsheet`

`{"textDocument"}` → `{"units", "feeds", "products", "loops", "controllers", "layout", "stale"}`:
the flowsheet as the document's text last loaded, `stale` true when it no
longer loads. Each unit is `{"name", "type", "ports"}` in the file's order,
its ports `{"name", "dir", "stream", "key", "index"}` in the unit's order,
inlets then outlets: the port's name (`in2`, `vapour`, a column's feed by
its name), `"in"` or `"out"`, its stream (`""` for an open port, file
format 9), and where the file names it,
the key and the place in a list that `connect` takes, as the file reads
them: the side's key, `in` or `out`, where the unit's table has it (`in2`
is `in` at index 1 where `in` is a list, a column's feed its place among
the feeds), else the port's own key (`vapour`, a column's feed by its
name); `index` null for a key of one stream.
`feeds` are the feeds by name; `products` the streams a unit makes and
none takes (an open outlet makes none). `loops` are the loops that nothing is
fed to, each `{"name", "stream", "units", "streams"}`, its units and streams on the
way round, and its `[loop]`'s name and stream (file format 11), or `""` for both
where nothing says what goes round it. One with a port open isn't a loop yet.
`controllers` are the file's
(format 10), each `{"name", "reads", "measures", "streams", "units",
"moves": {"key", "table", "name"}}`: the expression it reads, what that
measures (`"level"`, a unit set's quantity, or `""`), the streams and units it
names, and the input it moves with its `"feed"` or `"unit"` and its name.
`layout` is the file's `[diagram]` (file format 9),
`{"units": [{"name", "at", "flip"}], "streams": [{"name", "bends", "at"}]}`,
a flip `"none"`, `"horizontal"`, `"vertical"` or `"both"`, cells `[x, y]`, a stream's `at` null but for a feed's or product's end.
A document that has never loaded answers `{"units": null, "why"}`, `why`
its first error's message (`the file has not loaded yet: a flowsheet
needs at least one component`).

## The forms for specs, studies and the rest

What the application's forms for `[spec]`, `[study]`, `[optimize]`,
`[reconcile]`, `[controller]` and `[dynamic]` tables
ask, from the code the solver itself uses. Each answers from the text's last
load, `stale` true when the text no longer loads, and one that has never
loaded says why in `why`. A value is the document's last solve's, which its
`solve` describes: `"none"` (not solved since it was opened), `"solved"`,
`"stale"` (the text has changed since) or `"failed"`. A cancelled solve
leaves the one before it.

### `reflux/inputs`

`{"textDocument"}` → `{"feeds": [{"name", "inputs"}], "units": [{"name",
"type", "inputs"}], "loops": [{"name", "inputs"}], "petroleum": [{"name", "table", "inputs"}],
"controllers": [{"name", "inputs"}], "stale"}`: every number the file gives a feed, a unit or a
closed loop, in the file's order, which a spec, a study or an optimisation may vary, and in
`petroleum` what each cut and curve is made from (`table` is `cut` or `assay`), which a spec
can't.
They're Python's `inputs()`. Each is `{"key", "path", "text", "value", "unit",
"quantity", "shown": {"value", "unit"}, "why", "spec", "found", "still",
"controller"}`. With
`"of": "NAME"` it's that feed's or unit's alone, which a large flowsheet
answers sooner. A controller's one input is its set point, which only a run
through time may change. Of an input:

- `key` is what `vary` takes (`unit.cooler.outlet_T`), `path` the same without
  its table and name;
- `text` is the value as the file writes it (`"230 K"`; the number's side of a
  column's specification), `value` and `unit` it in SI, `quantity` what a unit
  set calls it (`""` for a dimension no set names), and `shown` it in the
  session's units;
- `why` is `""`, or why it can't be varied: another specification varies it
  (`spec` names it), or it can't change alone, as one of a feed's mole
  fractions can't, since they must sum to 1. reflux finds the second by
  reading the unit again with a value a little either side;
- `found` is what the last solve found it to be, as `shown` is, where a
  specification varies it, or `null`;
- `still` is why a run through time can't change it, nor a controller move it, or
  `""`: a specification varies it, or it's what a vessel is;
- `controller` is the controller that moves it, or `""`.

### `reflux/variables`

`{"textDocument"}` → `{"scopes": [{"name", "what", "type"}], "components",
"solve", "stale"}`: the streams and the units an expression may name
(`what` is `"stream"` or `"unit"`, `type` a unit's), a unit with no heat or
work left out, and the components as the file names them.

With `"of": "NAME"` → `{"of", "variables", "families": [{"name",
"members"}], "solve", "stale"}`, one stream's or unit's own: `T`, `P`, `F`,
`h` and `vf`, and the families `n` and `y` with a member for each
component; or a unit's `duty`, `work` and the rest, and a vessel's `T`, `P`,
`level` and `amount`, the last two with no value but in a run through time. Each is `{"name",
"component", "text", "words", "quantity", "value", "unit", "shown", "why"}`:
`text` names it in an expression (`'let down'.T`), `words` says it (`"the
temperature of let down"`), and `value` is `null` with `why` where it has
none.

### `reflux/flows`

`{"textDocument"}` → `{"flows", "unit", "why", "stale"}`: what sets each flow
in a run through time, by the rules `reflux dynamic` runs by. There's a flow
for each feed and for each outlet of each vessel, each `{"stream", "from",
"feed", "along", "into", "setter", "key", "controller", "why", "gives"}`:

- `stream` is the one it begins with and `along` all it goes on as, `from` the
  feed or vessel it leaves (`feed` true for a feed) and `into` the vessel it
  reaches, `""` where it leaves the flowsheet;
- `setter` is `"feed"` (a feed's own flow), `"given"` (a flow the vessel is
  given), `"valve"` (a valve's opening), `"pressure"` (whatever holds the
  vessel at its pressure), or `""` where nothing does, or too much, which `why`
  says in the words the run would refuse it with;
- `key` is the input that says how much (`unit.letdown.opening`), `""` for a
  pressure's, `controller` the controller that moves it, or `""`, and `gives`
  the vessel's own keys that could set it.

`why` is why no run could be made whatever set the flows, with the `unit` it's
of, else `""`. A document that has never loaded answers `{"flows": null, "why"}`.

### `reflux/expression`

`{"textDocument", "text"}` → what an expression is, though the file needn't
have it yet: `{"reads": true, "text", "variable", "words", "latex",
"quantity", "units", "names": {"streams", "units"}, "value", "unit",
"shown", "why", "solve"}`. `variable` is true for one name alone, and `words`
is then its words; `units` are those a number compared with it may be typed
in, the session's first, `degC` and the like among them only for a stream's
own T or P; `names` are the streams and units it reads. A temperature or
pressure worked out from others is a difference: it's shown in K, or without
a gauge.

`{"textDocument", "text", "equation": true}` → an equation or a constraint:
`{"reads": true, "relation": "=" | "<=" | ">=", "left", "right", "target",
"latex", "met", "solve"}`, its sides as above. `target` is `{"text",
"number", "unit"}` where its right side is a number, `null` where it's an
expression; `(product.T in degC) = 25` is `product.T`, `25`, `degC`, which
is how an equation takes a unit with an offset. `met` is whether it holds at
the last solve, to six figures, or `null`.

One that doesn't read → `{"reads": false, "why", "column", "suggestions"}`,
in the words the solver would refuse it with.

## Edits

### `reflux/edit`

The diagram's, the inspector's and the basis editors' changes, made by
reflux as text edits on the document's own text, keeping every byte outside
them: comments, key order, blank lines, quoting.

- **Params:** `{"textDocument": {"uri", "version"}, "operations": [...]}`.
  The version, if given, must be the document's (else ContentModified).
  The operations are made in order, each on the text the ones before left.
- **Result:** `{"version", "edits": [{"range", "newText"}], "notes"}`: the
  edits on the text as it was, sorted and apart, which the client applies
  as one undoable change and then sends as `didChange`. `notes` say what
  the edits did beyond what was asked: a file moved to format 9 for its
  diagram, a feed's fractions scaled to sum to 1, a closed loop's `[loop]` moved
  to another of its streams when the unit that made its own went.
- **Refused** (RequestFailed) with why: an operation that can't be made, or
  operations that would leave a file that loaded not loading (the first
  problem's line and reason). Nothing is changed. Where that problem is of
  one setting, the error's `data` is `{"key"}`, the setting as reflux's
  errors name it: `"study.recovery.vary[0].points"`.

A key or table is a list of names and indexes:
`["unit", "cooler", "outlet_T"]`, `["model", "pairs", 1, "alpha"]`. A value
is JSON, written as TOML writes it: a quantity is its text with its unit
(`"240 K"`), an expression its text.

#### `add`

`{"op": "add", "table", "values", "array"}`: a table (`[[...]]` with
`"array": true`) with its values, placed after the last table of its kind,
or before the first of a later kind, a blank line between tables. A list of
tables too long for one line (over 100 characters, as a reconciliation's
readings are) is written a table to a row. A list the file has already keeps
its layout, whichever it is, when it's set whole or one more is put into it. A unit put on the way to a product
takes the stream, so the product's place in `[diagram]` goes, as it does by
`connect`.

#### `remove`

`{"op": "remove", "key"}`: a table with its sub-tables, or an entry or an
array's element with its comma. A unit or feed goes with its diagram
tables, and a unit's outlets' too.

#### `set`

`{"op": "set", "key", "value", "prune"}`: a key's value in place, or a new
line at its table's end, or into an inline table, or a new table; an index
one past an array's end appends; `null` takes the key out. With
`"prune": true`, the keys of the key's table that the file then refuses are
taken out (a model's family changed, its old options go), never a key this
request set.

#### `input`

`{"op": "input", "key", "value"}`: one of `reflux/inputs`' numbers at another
value, in SI, written where the file has it, in the unit the file has it in
and to ten figures (`"31 bar"` for 3100000 where it was `"30 bar"`). An
optimum put in the flowsheet is one of these for each input it varied.

#### `rename`

`{"op": "rename", "kind", "from", "to"}`: a `unit`, `stream`, `definition`,
`reaction`, `spec`, `study`, `optimize`, `reconcile`, `controller`, `dynamic`, `loop`,
`cut` or `assay` table renamed at every use, its
headers, strings and expressions, quoted where it needs to be. A unit and a
stream can't share a name, nor a cut and a curve. A curve's cuts go with it: with `naphtha`
now `heavy`, `naphtha_2` is `heavy_2` wherever the file has it. With `"kind": "output"` and
`"study": "NAME"`, one of that study's reported outputs, in `report` and in its sensitivities.

#### `connect`

`{"op": "connect", "unit", "port", "stream", "index"}`: a unit's port
named to a stream; `index` places it in a port written as a list
(`in = ["a", "b"]`). A stream of `""` opens the port (file format 9): the
diagram's delete sends it for a unit's inlet whose stream went with the
unit, and two connects of one new name join an open outlet to an open
inlet. As with every edit, one that would leave a stream from nowhere is
refused. A stream that was a product and now runs on into a unit loses the
place its end was given (`[diagram.stream.NAME]`'s `at`), as it no longer has
an end of its own. A splitter's outlet with a flow of its own (`flows = { recycle =
"3 mol/s" }`) keeps it: the flow is named by the new stream in the same edit.

#### `move`

`{"op": "move", "unit" | "stream", "at": [x, y]}`: a unit, or a feed or
product's end, placed at a grid cell in the file's `[diagram]` (file
format 9).

#### `flip`

`{"op": "flip", "unit", "flip": "none" | "horizontal" | "vertical" | "both"}`:
a unit's symbol mirrored, the file's `flip` written or, for `"none"`, taken
out. Refused for a unit with no place yet (move it first).

#### `bends`

`{"op": "bends", "stream", "bends": [[x, y], ...]}`: a stream's line drawn
through these cells; `[]` takes them out.

#### `compound`

`{"op": "compound", "add", "at"}`, `{"op": "compound", "move", "to"}` or
`{"op": "compound", "remove", "uses"}`: a compound added to
`components.names` at a place (the end by default), moved, or removed
(never the last). With `"uses": true` its uses go too: its entry in each
composition and power (a feed's or estimate's other fractions scaled to sum
to 1, with a note; a feed of it alone refused), pairs naming it, reactions
whose equations name it, and a reactor's `reactions` element naming one. A petroleum
cut's or a distillation curve's own table goes with it, with a note, and what names one of
the curve's cuts.

#### `pair`

`{"op": "pair", "list", "model", "a", "b", "values"}`: binary parameters set
by hand. `list` is `kij` (`kij_overrides`, either way round), `pairs`
(an activity model's `[[model.pairs]]`), `eos_pairs` or `transport`, and
`model` a named model's, if not `[model]`'s. `values` is an object of its
keys (`{"k": 0.01}`, `{"tau_ab": "…", "alpha": "0.3"}`), or `null` to take the
pair out. Only kᵢⱼ may be given the other way round: the others' values
have a direction.

## Runs

The runs go to one worker thread, in the order asked; each answers
`{"report", "tables", "csv"}`. `report` is the command line's `--json` for the same
file, as one line (the whitespace outside its strings dropped), so the
application and a script see the same bytes: [report-format.md](report-format.md)
documents each. `tables` are what the application shows, each
`{"name", "label", "columns": [{"name", "unit"}], "rows": [{"label",
"values"}]}`: a table of streams, points or states, `label` naming what a
row is, each column's values in its unit in the session's set (a quantity
with no unit in the set stays SI). `csv` is the command's `--csv` for the
same run, as text, byte for byte (the application's copy and export), or
null where the command writes none: a failed solve, and the runs whose
command has no `--csv`.

A report's messages (an error's, a warning, a note, why a point has no value) have
their amounts in SI, as the command line writes them. In another set, the answer has
`"said"` beside its report: an object of each message with an amount in it, as the
report has it, to the same message in the set's units, to five figures. It's left out
where there are none. A refused request's own `message` is in the set's units already.

A run on a document takes `{"textDocument": {"uri"}}` and uses the model its
text last loaded to; one that doesn't load is refused (RequestFailed, with
its first diagnostic's line). `name` names one of the file's studies,
optimisations, reconciliations, runs through time or fits; a file with only one
needs none.

### `reflux/solve`

`{"textDocument"}` → `reflux solve FILE --json`'s report, solved or failed,
and, solved, its tables: `streams` (T, P, vapour fraction, the flows, H, S,
V), `component flows`, `mass flows`, `mole fractions` and `mass fractions`,
and for each phase any stream has (`vapour`, `liquid`, `liquid2`) its share,
H, S, V, viscosity, thermal conductivity and surface tension, and its
`… mole fractions`, null in a stream without it. Then `energy`, each unit's
heat and work, positive into its material: a column for each name the units
give theirs (`duty`, `work`, a column's `condenser`, `reboiler` and side
heaters) and `exchanged` for what a heat exchanger's hot side gives its cold,
null where a unit has none by that name (no table where no unit has any).
Then its units along their length, each table named by its unit: a PFR's `profile NAME`
(volume, length, T, P and each compound's molar flow, from its inlet), a pipe's `profile
NAME` (length, T, P, vapour fraction, speed, liquid holdup, Reynolds number and friction
factor), a column's `column NAME` (each stage's T, P, V, L and its liquid's and
vapour's H, from the top, and its trays' `efficiency` where any has one) with `column NAME x` and `column NAME y` (their
mole fractions), an extractor's `extractor NAME` (each stage's T, P, raffinate and extract,
from its feed's end, and its `duty` where its T is held) with `extractor NAME raffinate` and
`extractor NAME extract` (their mole fractions), and a heat exchanger's `exchanger NAME` (its
curves: the duty from the hot inlet, T hot and T cold). An extractor has `taken NAME`, how much
of what comes with its feed leaves in the extract, and `lost NAME`, how much of the solvent
leaves in the raffinate. A yield reactor has `yields NAME`, how much of
each product it made, and `elements NAME`, each element's atoms in and out. An exchanger, a
pipe and a shortcut column have a `design NAME` of one row too: what the pipe lost to
friction, to the rise and to speeding up, the exchanger's UA and least approach (a
difference, in K in every set), or the column's equilibrium stages, the least of them, the
stages in a column (to the nearest, its condenser and reboiler counted),
its feed stage as a column numbers it, its reflux ratio and the least, its end
temperatures, and each component's relative volatility, over the heavy key's.

### `reflux/study`

`{"textDocument", "name", "workers"}` → `reflux study FILE NAME --json`'s
report and its points (any number of workers from 1 to 64 gives the same
bytes; 1 by default). The points' columns are the inputs, the outputs, then
each derivative the study asks for, `d(OUTPUT)/d(INPUT)`, in SI.

### `reflux/optimize`

`{"textDocument", "name", "workers"}` → `reflux optimize FILE NAME --json`'s
report, and its tables: `inputs` (lower, upper, start and optimum, an input
a column), `objective` at the optimum, `constraints` (each one's two sides)
and `iterations`.

### `reflux/reconcile`

`{"textDocument", "name"}` → `reflux reconcile FILE NAME --json`'s report, and
its tables. `readings` and `differences` have a reading a column, in its own
unit: what was read and what the reconciled flowsheet has; and, as
differences, its error, the change and the reconciled value's standard error.
`checks` has a reading a row: how many standard errors off it is, and how much
the others check it, 0 to 1. `inputs` and `input differences` have an input a
column: the file's value, its least and most, what it comes to and its 95%
interval; and its change and standard error. Each is null where there's none.

### `reflux/dynamic`

`{"textDocument", "name"}` → `reflux dynamic FILE NAME --json`'s report,
finished, stopped part-way or failed, and its one table, `run`: a row for each
time it kept, with the columns of the command's `--csv` in its order, each in
the session's unit (`time` in s). A run that couldn't start has no table and no
CSV. Cancelled, it answers with what it had done, its report `"stopped"`.

### `reflux/fit`

`{"textDocument", "name"}`, a fit file → `reflux fit FILE [NAME] --json`'s
report, and its tables: `parameters` (start, value, standard error, lower
and upper, a parameter a column in its unit) and `residuals` (each
measurement's measured and model values and weighted residual, as the
report has them). Not cancellable once begun.

### `reflux/envelope`

`{"textDocument", "stream"}` → `reflux envelope FILE [--stream NAME]
--json`'s report and its tables: a stream's phase envelope on the file's
model, the first feed's by default. `points` (T and P in the trace's
order); `dew points` and `bubble points`, the line's two sides, each
critical point ending one side's run and beginning the other's (as the
command's table places it), a side's runs apart by a null row; `marks`,
each labelled: the line's critical points, its cricondenbar and
cricondentherm, and a critical point the report marks `stable: false`,
inside the two-phase region (`critical point, unstable`); `metastable
points`, those the report marks `metastable: true`.

### `reflux/binary`

`{"textDocument", "a", "b", "at"}` → `reflux envelope FILE --binary A B --at
X --json`'s report: T–x–y at a pressure, P–x–y at a temperature, each
branch a table (`from A`: x, y, T, P), then `azeotropes` (x, T, P, each
labelled minimum- or maximum-boiling).

### `reflux/water`

`{"a", "b", "if97"}`, two of T, P, h, s and x as the command takes them
(`"T=450degC"`) → `reflux water A B [--if97] --json`'s report and its
state. Not cancellable.

### `reflux/kinetics`

`{"textDocument", "state"}`, a reactions or flowsheet file, and a state as
the command takes it (`["900 K", "15 bar", "CH4=0.2", …]`) →
`reflux kinetics check FILE [STATE] --json`'s report. Not cancellable.

### `reflux/rates`

`{"textDocument", "state"}`, a reactions or flowsheet file and an optional
state as `reflux/kinetics` takes one → `reflux kinetics explain FILE
[STATE] --json`'s rates report: each rate as reflux read it, as plain
text, Unicode and LaTeX, its parts and the definitions it uses, and at a
state their values in SI (each `null` with none). Not cancellable.

### `reflux/progress`

Sent by reflux while a run goes: `{"id", "kind", …}`, `id` the run's
request's.

| `kind` | Fields | When |
|---|---|---|
| `block` | `block`, `units`, `tears`, `specs` | a solve begins a block |
| `pass` | `block`, `number`, `tears`, `specs` | each pass, with each tear's and spec's residual |
| `ended` | `block` | the block is solved |
| `point` | `index`, `status`, `done`, `total` | a study's or optimisation's point, solved, failed or not reached |
| `time` | `at`, `lasts` | how far a run through time has got, s, at each hundredth of it at most |

### `$/cancelRequest`

`{"id"}`: the run stops at its next pass or point, or isn't begun, and
answers RequestCancelled with its reason (`"cancelled, after 12 passes"`,
`"cancelled, 30 of 50 points not solved"`, `"cancelled before it began"`)
and, where it had a report, `data: {"report", "tables"}` with what it had
done (the report's failure `"cancelled"`). A solve answers within a pass, a
study within a point, an envelope or a run through time within a step. A request that isn't a run,
or is already answered, is ignored.

## Every method

| Method | Kind | Twin |
|---|---|---|
| `initialize`, `shutdown` | request | the session |
| `initialized`, `exit` | notification | the session |
| `textDocument/didOpen`, `didChange`, `didClose` | notification | the file's text |
| `textDocument/semanticTokens/full`, `hover`, `completion`, `definition`, `references`, `documentSymbol` | request | reads |
| `reflux/compounds`, `reflux/model`, `reflux/reaction`, `reflux/values` | request | reads for the basis editors |
| `reflux/flowsheet` | request | reads for the diagram |
| `reflux/inputs`, `reflux/variables`, `reflux/flows`, `reflux/expression` | request | reads for the forms; `inputs` is Python's `inputs()` |
| `reflux/edit` | request | the edited text |
| `reflux/solve`, `study`, `optimize`, `reconcile`, `dynamic`, `fit`, `envelope`, `binary`, `water`, `kinetics`, `rates` | request, on the worker | the command line's `--json` |
| `$/cancelRequest` | notification | stopping the command |
| `textDocument/publishDiagnostics`, `window/logMessage`, `reflux/progress` | sent by reflux | |

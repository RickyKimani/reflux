#import "/style.typ": *
#show: chapter.with(
  "dynamics",
  "Through time",
  lede: [A solve says where a plant settles. A run says how it gets there: a drum filling, a pressure climbing, a controller bringing it back.],
)
#let part = "chapters/dynamics"
#let run = report(part, run: "surge")
#let drum = run.vessels.first()
#let liquid-out = run.streams.find(s => s.name == "liquid").flow

=== What it needs

#drawing("/chapters/dynamics/img/drawing.png", width: 88%)

This is #see("start", body: [the first flowsheet]) with three things added:

+ *A vessel with a size.* Only vessels hold anything: a #see("flash_drum") with a volume, a #see("tank") and a #see("cstr"). Everything else settles at once. On the drum's form, open #ui[Holds material in a dynamic run] and give its #ui[Volume].
+ *Something that sets each flow.* A feed's flow is its own. Out of a vessel, put a #see("valve") on the stream and give it an #ui[Opening], or type the flow on the vessel's form. Leave the valve's size empty, and it's the size that passes the flow you solved for.
+ *Controllers,* if you want them. Without one, a valve stays where you left it.

A column can't be in a run.

=== A controller

#beside(shot("/chapters/dynamics/img/controller.png"), split: (1fr, 74mm))[
  A controller holds a reading where you want it by moving something. Drag #ui[Controller] from the bottom of the palette onto the valve it's to move.

  + *What it reads,* such as #raw("drum1.level"), and its #ui[Set point].
  + *What it moves,* and which way. As the level rises, this valve opens.
  + *Its tuning.* The #ui[Gain] is how hard it pushes. The #ui[Integral time] is how patiently it goes on pushing until the reading is back.

  The drawing shows it as a circle, joined to what it reads and what it moves. When you press Solve it does nothing: the valve is where you left it.
]

=== A run

Press #ui[+] beside #ui[Dynamic runs] in the tree. Say how long it lasts, and what changes when. This one lasts half an hour, and turns the gas up from 1000 to 1200 kmol/h after five minutes. #ui[What sets each flow] lists every path between vessels. If one has nothing to set it, the button beside it takes you to where that's put right.

Press #ui[Run], or #keys[Ctrl][F5]:

#shot("/chapters/dynamics/img/run.png", width: 88%)

The pressure jumps to #bar(calc.max(..drum.P), digits: 1) and is back at 40 within ten minutes, because its controller opens the gas valve quickly. The level's controller is gentler. It lets the drum take up the surge, and the liquid's flow climbs slowly from #fixed(liquid-out.first() * 3.6, 0) to #fixed(liquid-out.last() * 3.6, 0) kmol/h.

The triangle below the plots is a warning, not an error. The liquid begins to boil as it goes through its valve, which chokes it: a lower pressure after the valve would let no more through.
#sure("the liquid valve is choked", run.valves.find(v => v.name == "liquid_valve").choked.all(c => c))
#sure("the pressure is back within ten minutes", close-to(drum.P.at(run.times.position(t => t == 900)), 40e5, 0.1e5))
#sure("the level hardly moves", calc.max(..drum.level) < 0.53 and calc.min(..drum.level) > 0.49)

Drag the line across the plots, and the results pane and the Streams table show that moment. #ui[Show the steady solution] puts them back.

=== In the file

#from-file(part, starts: ("[unit.drum1", "[unit.liquid_valve", "[controller.level", "[dynamic."))

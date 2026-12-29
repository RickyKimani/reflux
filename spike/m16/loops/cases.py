"""The loops closed.py closes."""

BAR = 1e5


def run(close, cut, unit, HEAD):
    propane = HEAD.format(names='"propane"', model="PR")

    def fridge(q=None, flow=1.0, t=300.0, p=11 * BAR, cold=None, warm=None, up=None, down=None):
        return (propane + cut("loop", "liquid", "propane", flow, t, p)
                + unit("valve", "valve", inlet="liquid", out="cold", **(down or {"outlet_P": "2.5 bar"}))
                + unit("evaporator", "heater", inlet="cold", out="suction", **(cold or {"outlet_vapour_fraction": 1}))
                + unit("compressor", "compressor", inlet="suction", out="hot", **(up or {"outlet_P": "12 bar"}), efficiency=0.75)
                + unit("condenser", "heater", inlet="hot", out="back", **(warm or {"outlet_T": "30 degC"})))

    one = {"loop": ("liquid", "back")}
    say = ["back.T", "back.P", "evaporator.duty", "compressor.work"]
    close("The fridge, cut where T and P are set", fridge(), one, say)
    close("The same, begun 60 K and 9 bar off", fridge(t=360.0, p=3 * BAR), one, say)
    close("Its condenser given a duty in place of a T", fridge(warm={"duty": "-17 kW"}), one, say)
    close("Its flow found: what takes 10 kW from the cold side", fridge(), one, say + ["liquid.F"],
          spec=("evaporator.duty", 1e4, "feed.loop_start.flow"))
    close("Both duties fixed: the compressor's work must make up the difference, and that sets the energy", fridge(cold={"duty": "13 kW"}, warm={"duty": "-17 kW"}), one, say)
    close("Every pressure a difference: nothing sets its pressure",
          fridge(up={"delta_P": "9.5 bar"}, down={"delta_P": "9.5 bar"}), one, say)

    def hot_water(back):
        return (HEAD.format(names='"water"', model="PR") + cut("loop", "liquid", "water", 1.0, 320.0, 3 * BAR)
                + unit("pump", "pump", inlet="liquid", out="pushed", outlet_P="4 bar", efficiency=0.75)
                + unit("boiler", "heater", inlet="pushed", out="warm", duty="1 kW")
                + unit("radiator", "heater", inlet="warm", out="cooled", **back)
                + unit("pipe", "valve", inlet="cooled", out="back", outlet_P="3 bar"))

    say2 = ["back.T", "back.P", "pump.work", "radiator.duty"]
    close("Hot water round a radiator at a T", hot_water({"outlet_T": "320 K"}), one, say2)
    close("The same with both duties given, 1 kW in and 1 kW out", hot_water({"duty": "-1 kW"}), one, say2)

    gas = HEAD.format(names='"propane", "methane"', model="PR") + """
[feed.gas]
T = "20 degC"
P = "20 bar"
flow = "100 kmol/h"
mole_fractions = { methane = 1 }
"""
    chiller = lambda FLOW: (gas + cut("loop", "liquid", "propane", FLOW, 300.0, 11 * BAR)
               + unit("valve", "valve", inlet="liquid", out="cold", outlet_P="2.5 bar")
               + unit("chiller", "heat_exchanger", hot_in="gas", cold_in="cold", hot_out="chilled", cold_out="suction", hot_outlet_T="0 degC")
               + unit("compressor", "compressor", inlet="suction", out="hot", outlet_P="12 bar", efficiency=0.75)
               + unit("condenser", "heater", inlet="hot", out="back", outlet_T="30 degC"))
    close("A chiller: the cold side is a gas's exchanger", chiller(2.0), one, ["suction.T", "chilled.T", "compressor.work"])
    close("The chiller's flow found, for a dry suction, from too little propane", chiller(1.5), one, ["liquid.F", "suction.vf", "compressor.work"],
          spec=("suction.T", 260.0, "feed.loop_start.flow"))

    inner = (propane + cut("loop", "liquid", "propane", 1.0, 300.0, 11 * BAR)
             + unit("exchanger", "heat_exchanger", hot_in="liquid", cold_in="vapour", hot_out="cooled", cold_out="suction", UA="0.1 kW/K")
             + unit("valve", "valve", inlet="cooled", out="cold", outlet_P="2.5 bar")
             + unit("evaporator", "heater", inlet="cold", out="vapour", outlet_vapour_fraction=1)
             + unit("compressor", "compressor", inlet="suction", out="hot", outlet_P="12 bar", efficiency=0.75)
             + unit("condenser", "heater", inlet="hot", out="back", outlet_vapour_fraction=0))
    # Its own loop inside the loop, cut too: 0.13.0 starts that one empty, and refuses it.
    close("A fridge whose liquid warms its own suction, as one loop", inner, one, ["suction.T"])
    inner = (inner.replace('cold_in = "vapour"', 'cold_in = "vapour_in"') + cut("inner", "vapour_in", "propane", 1.0, 270.0, 2.5 * BAR))
    close("The same, cut at the vapour as well", inner, one | {"inner": ("vapour_in", "vapour")}, ["suction.T", "cooled.T", "evaporator.duty", "compressor.work"])

    two = (HEAD.format(names='"propane", "ethane"', model="PR")
           + cut("low", "ethane_liquid", "ethane", 1.0, 240.0, 14 * BAR) + cut("high", "propane_liquid", "propane", 2.0, 300.0, 11 * BAR)
           + unit("valve1", "valve", inlet="ethane_liquid", out="e1", outlet_P="1.5 bar")
           + unit("cold_room", "heater", inlet="e1", out="e2", outlet_vapour_fraction=1)
           + unit("comp1", "compressor", inlet="e2", out="e3", outlet_P="14 bar", efficiency=0.75)
           + unit("cascade", "heat_exchanger", hot_in="e3", cold_in="p1", hot_out="e4", cold_out="p2", hot_outlet_T="-35 degC")
           + unit("valve2", "valve", inlet="propane_liquid", out="p1", outlet_P="1.2 bar")
           + unit("comp2", "compressor", inlet="p2", out="p3", outlet_P="12 bar", efficiency=0.75)
           + unit("condenser", "heater", inlet="p3", out="p4", outlet_T="30 degC"))
    close("Two fridges in cascade", two, {"low": ("ethane_liquid", "e4"), "high": ("propane_liquid", "p4")},
          ["cold_room.duty", "e4.T", "p2.T", "comp1.work", "comp2.work"])

    for model in ("IF97", "IAPWS-95"):
        steam = (HEAD.format(names='"water"', model=model) + cut("loop", "condensate", "water", 50.0, 300.0, 20000.0)
                 + unit("pump", "pump", inlet="condensate", out="feedwater", outlet_P="8 MPa", efficiency=0.75)
                 + unit("boiler", "heater", inlet="feedwater", out="steam", outlet_T="773.15 K")
                 + unit("turbine", "expander", inlet="steam", out="exhaust", outlet_P="10 kPa", efficiency=0.85)
                 + unit("condenser", "heater", inlet="exhaust", out="back", outlet_T="318.15 K"))
        close(f"The steam cycle, {model}", steam, {"loop": ("condensate", "back")}, ["pump.work", "boiler.duty", "turbine.work", "condenser.duty"])
    close("The steam cycle to water just boiling", steam.replace('outlet_T = "318.15 K"', "outlet_vapour_fraction = 0"),
          {"loop": ("condensate", "back")}, ["back.T", "back.vf", "pump.work", "condenser.duty"])

import reflux

plant = reflux.read("plant.toml")
propane = 2  # the third component, counting from 0
for celsius in (-20, -30, -40):
    plant.set({"unit.heater1.outlet_T": celsius + 273.15})
    gas = plant.solve().streams["sales_gas"]
    print(celsius, "°C leaves", round(100 * gas.mole_fractions[propane], 2), "% propane")

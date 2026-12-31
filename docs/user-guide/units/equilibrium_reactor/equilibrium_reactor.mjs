export const runs = {
  cooler: [['T = "450 degC"', 'T = "400 degC"']],
  hotter: [['T = "450 degC"', 'T = "500 degC"']],
  adiabatic: [['T = "450 degC"', 'adiabatic = true']],
};
export const refused = {
  unknown: [['reactions = ["r1"]', 'reactions = ["r2"]']],
  unbalanced: [['N2 + 3 H2 = 2 NH3', 'N2 + H2 = 2 NH3']],
};

export const runs = {
  duty: [['outlet_T = "100 degC"', 'duty = "500 kW"']],
  boiling: [['outlet_T = "100 degC"', 'outlet_vapour_fraction = 0.5']],
  cooling: [['outlet_T = "100 degC"', 'duty = "-50 kW"']],
};
export const refused = {
  nothing: [['outlet_T = "100 degC"', 'outlet_T = ""']],
  drop: [['outlet_T = "100 degC"', 'outlet_T = "100 degC"\npressure_drop = "3 bar"']],
};

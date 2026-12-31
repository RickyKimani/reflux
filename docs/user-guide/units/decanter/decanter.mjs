export const runs = {
  one: [
    [
      'mole_fractions = { water = 0.6, "ethyl acetate" = 0.4 }',
      'mole_fractions = { water = 0.05, "ethyl acetate" = 0.95 }',
    ],
  ],
  nrtl: [['liquid = "UNIFAC-LLE"', 'liquid = "NRTL"']],
};
export const refused = {
  'too-high': [['heavy = "aqueous"', 'heavy = "aqueous"\nP = "3 bar"']],
  neither: [['heavy = "aqueous"\nT = "30 degC"', 'heavy = "aqueous"\nT = ""']],
};

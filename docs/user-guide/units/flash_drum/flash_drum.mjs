export const runs = { adiabatic: [['T = "20 degC"\nP = "10 bar"', 'duty = "0 W"\nP = "10 bar"']] };
export const refused = {
  'too-high': [['P = "10 bar"', 'P = "30 bar"']],
  neither: [['T = "20 degC"\nP = "10 bar"', 'T = ""\nP = "10 bar"']],
};

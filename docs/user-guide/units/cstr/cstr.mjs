export const runs = {
  larger: [['volume = "2 m^3"', 'volume = "8 m^3"']],
};
export const refused = {
  volume: [['volume = "2 m^3"', 'volume = ""']],
  rate: [
    [
      'law = "power_law"\nk = { k_ref = "0.072 s^-1", Ea = "82 kcal/mol", T_ref = "1000 K" }\norders = { C2H6 = 1 }\nK = "gibbs"\nbasis = "concentration"\nper = "volume"\n',
      '',
    ],
  ],
};

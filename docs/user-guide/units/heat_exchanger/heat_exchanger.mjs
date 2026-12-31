const given = 'hot_outlet_T = "50 degC"';
export const runs = {
  approach: [[given, 'min_approach = "10 K"']],
  size: [[given, 'UA = "10 kW/K"']],
  co: [[given, 'UA = "10 kW/K"\nflow = "co"']],
};
export const refused = {
  cross: [[given, 'hot_outlet_T = "20 degC"']],
  'co-cross': [[given, 'hot_outlet_T = "50 degC"\nflow = "co"']],
};

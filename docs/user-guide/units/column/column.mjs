const specs = 'specs = ["reflux_ratio = 2", "distillate.F = 50 kmol/h"]';
export const runs = {
  pure: [[specs, 'specs = ["distillate.x[benzene] = 0.99", "bottoms.x[toluene] = 0.99"]']],
};
export const refused = {
  few: [[specs, 'specs = ["reflux_ratio = 2"]']],
  many: [[specs, 'specs = ["reflux_ratio = 2", "distillate.F = 50 kmol/h", "boilup_ratio = 2"]']],
  much: [[specs, 'specs = ["reflux_ratio = 2", "distillate.F = 120 kmol/h"]']],
  stage: [['feeds = { feed = 11 }', 'feeds = { feed = 30 }']],
};

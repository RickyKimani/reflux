import { form } from '../../tools/window.mjs';

export const runs = {
  adiabatic: [['volume = "2 m^3"\nT = "1100 K"', 'volume = "2 m^3"\nadiabatic = true']],
};
export const refused = {
  volume: [['volume = "2 m^3"', 'volume = ""']],
  ergun: [['volume = "2 m^3"', 'volume = "2 m^3"\npressure_drop = "ergun"']],
};
export const picture = (app, part) => form(app, part, ['Catalyst', 'Integration']);

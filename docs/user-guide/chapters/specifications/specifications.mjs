import { open, of, row } from '../../tools/window.mjs';

export const named = 'gas';
export const refused = {
  reach: [['until = "sales_gas.y[propane] = 0.02"', 'until = "sales_gas.y[propane] = 0.001"']],
  outside: [['between = ["-60 degC", "10 degC"]', 'between = ["-60 degC", "-30 degC"]']],
  units: [['until = "sales_gas.y[propane] = 0.02"', 'until = "sales_gas.T = 240"']],
};
export const size = { width: 1240, height: 860 };
export async function picture(app, { file }) {
  const { page } = app;
  await open(app, file);
  await row(app, 'flowsheet.specs', 'spec.dry');
  const form = page.getByRole('dialog').first();
  await form.waitFor();
  await of(app, form, 'form');
}

import { of, middle, top, drawing } from '../../tools/window.mjs';

export const size = { width: 1240, height: 860 };

/** The first flowsheet, made by hand as the chapter's steps say. */
export async function picture(app, { steps }) {
  const { page } = app;
  await steps.newFlowsheet(app, [
    ['methane', 'Methane'],
    ['ethane', 'Ethane'],
    ['propane', 'Propane'],
    ['n-butane', 'N-butane'],
  ]);
  await top(app, 'components', page.getByRole('checkbox', { name: /^Remove/ }).last(), 60);
  await steps.celsiusAndBar(app);
  await steps.diagram(app);

  const cooler = await steps.drop(app, 'Heater or cooler', 'heater1', [0.4, 0.45]);
  await steps.type(app, cooler.getByRole('textbox', { name: /^Outlet a|^Outlet$/ }).first(), 'cold');
  await steps.type(app, steps.box(cooler, 'Outlet temperature'), '-20');
  await of(app, cooler, 'cooler');
  await steps.close(app, cooler);

  const feed = await steps.dropFeed(app, 'heater1');
  await steps.type(app, steps.box(feed, 'Name'), 'gas');
  await steps.type(app, steps.box(feed, 'Temperature'), '30');
  await steps.type(app, steps.box(feed, 'Pressure'), '40');
  await steps.type(app, steps.box(feed, 'Flow'), '1000');
  for (const [name, x] of [
    ['methane', '0.8'],
    ['ethane', '0.1'],
    ['propane', '0.06'],
    ['n-butane', '0.04'],
  ])
    await steps.type(app, steps.box(feed, name), x);
  await of(app, feed, 'feed');
  await steps.addFeed(app, feed);

  const drum = await steps.drop(app, 'Flash drum', 'drum1', [0.7, 0.45]);
  await drum.getByRole('combobox', { name: /^Inlet/ }).selectOption({ label: 'cold' });
  await app.still();
  await drum
    .getByRole('combobox')
    .filter({ has: page.locator('option', { hasText: 'Heat added' }) })
    .selectOption({ label: 'Heat added' });
  await steps.type(app, steps.box(drum, 'Heat added'), '0');
  await steps.type(app, drum.getByRole('textbox', { name: /^Vapour outlet/ }), 'sales_gas');
  await steps.type(app, drum.getByRole('textbox', { name: /^Liquid outlet/ }), 'liquid');
  await of(app, drum, 'drum');
  await steps.close(app, drum);
  await steps.layOut(app);
  await page.keyboard.press('F5');
  await app.solved();
  const sheet = await page.locator('.canvas').first().boundingBox();
  await page.mouse.click(sheet.x + sheet.width - 12, sheet.y + 12);
  await drawing(app);
}

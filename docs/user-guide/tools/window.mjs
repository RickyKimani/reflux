// What the guide's pictures share: a flowsheet opened in the application's
// window, and the parts of the window worth showing.

/** A file open in the window and solved, drawn afresh so that its picture is tidy. */
export async function open(app, file, solves = true) {
  const { page } = app;
  await page.evaluate(() => window.__reflux.setUnits('engineering')); // °C and bar, as the guide's tables are
  await page.evaluate((f) => window.__reflux.openPath(f), file.replaceAll('\\', '/'));
  await page.locator('.canvas [role=option]').first().waitFor();
  await app.still();
  if (solves) {
    await page.keyboard.press('F5');
    await app.solved();
  }
}

/** The drawing alone, everything on it. */
export const drawing = (app, name = 'drawing', pad = 16) =>
  app.picture(name, { around: app.page.locator('.canvas [role=option]'), pad });

/** A unit's or a feed's form, opened by a click on it. */
export async function openForm(app, unit, kind = 'unit') {
  await app.pick(`${kind}:${unit}`);
  const dialog = app.page.getByRole('dialog').first();
  await dialog.waitFor();
  await app.still();
  return dialog;
}

/** A dialog's picture: its own edges and nothing round them. */
export const of = (app, locator, name) => app.picture(name, { around: locator, pad: 0 });

/** A unit's own pictures: its place in the drawing, and its form with every fold in `unfold` open. */
export async function form(app, { file, solves }, unfold = []) {
  const { page } = app;
  await open(app, file, solves);
  await drawing(app);
  const id = await page.locator('.canvas [data-id^="unit:"]').first().getAttribute('data-id');
  const dialog = await openForm(app, id.slice(5));
  for (const label of unfold) {
    const fold = dialog.getByRole('button', { name: label, exact: true });
    if ((await fold.getAttribute('aria-expanded')) !== 'true') await fold.click();
    await app.still();
  }
  await of(app, dialog, 'form');
}

/** The simulation's section on its own: components, models, reactions or units. */
export async function section(app, steps, name) {
  await app.page.keyboard.press('Control+Shift+Comma');
  await steps.section(app, name).click();
  await app.page.waitForFunction(
    () => !/^reading/im.test(document.querySelector('section[aria-label=Documents]').innerText),
  );
  await app.still();
}

/** The document in the middle of the window, under its tabs. */
export const middle = (app) => app.page.locator('section[aria-label="Documents"]').first();

/** Its top part, down to `last` and `pad` below, where the rest is empty or more of the same. */
export async function top(app, name, last, pad = 12) {
  const all = await middle(app).boundingBox();
  const end = await last.boundingBox();
  await app.picture(name, { clip: { ...all, height: Math.min(all.height, end.y + end.height + pad - all.y) } });
}

/** A row of the tree by its id, `study.cooling`, its group unfolded first. */
export async function row(app, group, id) {
  const at = (name) => app.page.locator(`[role=treeitem][data-id="${name}"]`);
  await at(group).waitFor();
  if ((await at(group).getAttribute('aria-expanded')) !== 'true') {
    await at(group).locator('.chev').click();
  }
  await at(id).click();
  await app.still();
}

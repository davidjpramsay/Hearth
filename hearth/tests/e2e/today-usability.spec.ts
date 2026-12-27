import { expect, test, type Locator } from '@playwright/test';
import { checkCalendarRetry } from './calendarRecovery';
const home = '/api/v1/households/household_hearth_demo';
test.beforeEach(async ({ request }) => {
  expect((await request.post('/api/v1/demo/reset')).ok()).toBe(true);
});
test('TV keeps navigation and recovers an interrupted Calendar download', async ({ page }) => {
  await page.setViewportSize({ width: 1366, height: 768 });
  await checkCalendarRetry(page);
});
test('TV Today shows ordinary titles in full beside a portrait photo', async ({
  page,
  request,
}) => {
  await page.setViewportSize({ width: 1366, height: 768 });
  const album = await (await request.get(home + '/photos')).json();
  const portrait = album.photos.find(
    (photo: { orientation: string }) => photo.orientation === 'portrait',
  );
  await page.route('**/households/*/photos', (route) =>
    route.fulfill({
      json: {
        ...album,
        photos: [portrait],
        featuredPhotoId: portrait.id,
        collection: { ...album.collection, photoCount: 1 },
      },
    }),
  );
  await page.goto('/today');
  await expect(page.locator('.today-photo--portrait')).toBeVisible();
  await page.evaluate(() => document.fonts.ready);
  const fits = (node: Locator) =>
    node.evaluate(
      (el) =>
        el.clientWidth > 0 &&
        el.scrollWidth <= el.clientWidth + 1 &&
        el.scrollHeight <= el.clientHeight + 1,
    );
  for (const title of ['Pack school bag', 'School drop-off', 'Football training']) {
    const text = page.locator('.today-section strong').filter({ hasText: title });
    await expect(text).toHaveText(title);
    expect(await fits(text)).toBe(true);
  }
  const chore = page.getByRole('button', { name: 'Complete Pack school bag' });
  await expect(chore).toBeFocused();
  await page.keyboard.press('ArrowRight');
  await expectFocusBelowHeading(page.getByRole('button', { name: /School drop-off/ }));
  await page.keyboard.press('ArrowLeft');
  await expectFocusBelowHeading(chore);
});

async function expectFocusBelowHeading(row: Locator) {
  await expect(row).toBeVisible();
  await expect(row).toBeFocused();
  await expect(row).toHaveCSS('outline-style', 'solid');
  const clearance = await row.evaluate((element) => {
    const heading = element.closest('.today-section')?.querySelector('.section-heading');
    if (!heading) throw new Error('Missing Today section heading');
    const style = getComputedStyle(element);
    const outset = parseFloat(style.outlineWidth) + parseFloat(style.outlineOffset);
    return element.getBoundingClientRect().top - outset - heading.getBoundingClientRect().bottom;
  });
  expect(clearance, 'The focus outline must clear the section heading').toBeGreaterThanOrEqual(0);
}

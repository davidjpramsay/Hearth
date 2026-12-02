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
  await expect(page.getByRole('button', { name: 'Complete Pack school bag' })).toBeVisible();
});

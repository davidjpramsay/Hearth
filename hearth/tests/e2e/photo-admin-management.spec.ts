import AxeBuilder from '@axe-core/playwright';
import { expect, test } from '@playwright/test';

test.beforeEach(async ({ request }) => {
  expect((await request.post('http://127.0.0.1:4310/api/v1/demo/reset')).ok()).toBe(true);
});
test.afterEach(async ({ page }) => {
  await page.unrouteAll({ behavior: 'wait' });
});
for (const profile of [
  { name: 'phone', width: 390, height: 844 },
  { name: 'narrow phone', width: 320, height: 700 },
  { name: 'iPad', width: 820, height: 1180 },
  { name: 'desktop', width: 1366, height: 1024 },
])
  for (const theme of ['light', 'dark'] as const) {
    test(`photo management stays compact on ${profile.name} ${theme}`, async ({ page }, info) => {
      const errors: string[] = [];
      page.on('pageerror', (error) => errors.push(error.message));
      page.on('console', (message) => {
        if (message.type() === 'error') errors.push(message.text());
      });
      await page.setViewportSize({ width: profile.width, height: profile.height });
      await page.emulateMedia({ colorScheme: theme });
      await page.route('**/api/v1/households/*/photo-source', async (route) => {
        const response = await route.fetch();
        const source = await response.json();
        const original = source.photos[0];
        source.photos = Array.from({ length: 130 }, (_, i) => ({
          ...original,
          id: `photo_fixture_${i}`,
          alt: `Fictional family photo ${i + 1}${i === 1 ? ' from a long day outdoors with the whole family' : ''}`,
          hidden: i % 10 === 0,
          favourite: i % 3 === 0,
        }));
        source.indexedFileCount = source.managedPhotoCount = 130;
        source.collection.photoCount = source.visiblePhotoCount = 117;
        source.hiddenPhotoCount = 13;
        await route.fulfill({ response, json: source });
      });
      await page.goto('/admin/photos');
      await expect(page).toHaveTitle('Hearth');
      await expect(page.getByRole('heading', { name: 'Manage photos' })).toBeVisible();
      await expect(page.locator('vite-error-overlay')).toHaveCount(0);
      await expect(page.getByText(/MB per photo/)).toHaveCount(0);
      if (profile.name === 'phone' && theme === 'light')
        await page.screenshot({ path: info.outputPath('photo-library-settings.png') });
      const cards = page.locator('.photo-curation-card');
      await expect(cards).toHaveCount(48);
      await cards.first().scrollIntoViewIfNeeded();
      const first = (await cards.nth(0).boundingBox())!;
      const second = (await cards.nth(1).boundingBox())!;
      expect(Math.abs(first.y - second.y)).toBeLessThanOrEqual(1);
      expect(second.x).toBeGreaterThan(first.x + first.width);
      const firstActions = (await cards
        .nth(0)
        .locator('.photo-curation-card__actions')
        .boundingBox())!;
      const secondActions = (await cards
        .nth(1)
        .locator('.photo-curation-card__actions')
        .boundingBox())!;
      expect(
        Math.abs(firstActions.y + firstActions.height - secondActions.y - secondActions.height),
      ).toBeLessThanOrEqual(1);
      await expect(cards.first().locator('img')).toHaveCSS('object-fit', 'contain');
      for (const button of await cards.first().getByRole('button').all()) {
        const bounds = (await button.boundingBox())!;
        expect(bounds.height).toBeGreaterThanOrEqual(44);
        expect(bounds.x + bounds.width).toBeLessThanOrEqual(first.x + first.width);
      }
      expect(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth)).toBe(
        true,
      );
      await page.screenshot({ path: info.outputPath('photo-gallery.png') });
      await page.getByRole('button', { name: 'Next photos' }).click();
      await expect(cards.first()).toContainText('Fictional family photo 49');
      await page.getByRole('button', { name: 'Hidden', exact: true }).click();
      await expect(cards).toHaveCount(13);
      await page.getByRole('button', { name: 'All photos', exact: true }).click();
      await page.getByRole('button', { name: 'Select photos', exact: true }).click();
      await page.getByRole('button', { name: 'Select page', exact: true }).click();
      await expect(page.getByText('48 selected', { exact: true })).toBeVisible();
      await page.getByRole('button', { name: 'Next photos' }).click();
      await page.getByRole('button', { name: 'Select photo: Fictional family photo 49' }).click();
      await expect(page.getByText('49 selected', { exact: true })).toBeVisible();
      if (profile.name === 'phone') {
        const audit = await new AxeBuilder({ page }).analyze();
        expect(
          audit.violations.filter((item) => ['serious', 'critical'].includes(item.impact ?? '')),
        ).toEqual([]);
      }
      expect(errors).toEqual([]);
    });
  }

test('a fresh photo library needs no file picker and returns to iPhone sharing after navigation', async ({
  page,
}) => {
  await page.setViewportSize({ width: 390, height: 844 });
  await page.route('**/api/v1/households/*/photo-source', async (route) => {
    const response = await route.fetch();
    const source = await response.json();
    source.photos = [];
    source.indexedFileCount = source.managedPhotoCount = 0;
    source.collection.photoCount = source.visiblePhotoCount = 0;
    source.hiddenPhotoCount = 0;
    await route.fulfill({ response, json: source });
  });
  await page.goto('/admin/photos');
  await expect(page.getByText('No photos yet.')).toBeVisible();
  const favourites = page.getByRole('button', { name: 'iPhone Favourites' });
  await expect(favourites).toBeFocused();
  await expect(page.getByRole('button', { name: 'Choose photos' })).toHaveCount(0);
  await expect(page.locator('input[type=file]')).toHaveCount(0);
  await page.keyboard.press('Enter');
  await expect(page.getByLabel('Six letters from Hearth Companion')).toBeVisible();
  await page.keyboard.press('Enter');
  await expect(favourites).toHaveAttribute('aria-expanded', 'false');
  await page.getByRole('link', { name: 'View family photos' }).focus();
  await page.keyboard.press('ArrowUp');
  await expect(page.getByRole('button', { name: 'Select photos', exact: true })).toHaveCount(0);
  await expect(page.getByRole('group', { name: 'Filter photos' })).toHaveCount(0);
  await expect(page.locator('.photo-folder-options > summary')).toBeFocused();
  await page.keyboard.press('ArrowUp');
  await expect(favourites).toBeFocused();
  await expect(page.getByRole('region', { name: 'Photo uploads' })).toHaveCount(0);
});

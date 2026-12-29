import { expect, test } from '@playwright/test';

import { checkCalendarRetry } from './calendarRecovery';

const home = '/api/v1/households/household_hearth_demo';
const headers = { 'X-Hearth-Demo-Actor': 'member_maya', 'X-Hearth-Source': 'companion' };

test.beforeEach(async ({ request }) => {
  expect((await request.post('/api/v1/demo/reset')).ok()).toBe(true);
});

test.use({
  browserName: 'webkit',
  viewport: { width: 390, height: 844 },
  isMobile: true,
  hasTouch: true,
});
test('phone keeps photo approval separate, rejects expired codes and clears a cancelled draft', async ({
  page,
}) => {
  await page.goto('/admin/photos');
  const panel = page.getByRole('button', { name: 'iPhone Favourites' });
  await expect(panel).toHaveAttribute('aria-expanded', 'false');
  await panel.tap();
  const code = page.getByLabel('Six letters from Hearth Companion');
  const approve = page.getByRole('button', { name: 'Approve iPhone' });
  await code.fill('abc def');
  await expect(code).toHaveValue('ABCDEF');
  await expect(approve).toBeDisabled();
  await page.getByLabel('iPhone name').fill('My phone');
  await approve.tap();
  await expect(page.getByRole('alert')).toContainText('Check the six letters');
  await expect(approve).toBeEnabled();
  await panel.tap();
  await panel.tap();
  await expect(code).toHaveValue('');
  await expect(page.getByLabel('iPhone name')).toHaveValue('');
  await expect(approve).toBeDisabled();
  await expect(page.locator('input[type=file]')).toHaveCount(0);
  await expect(page.getByRole('button', { name: 'Select photos', exact: true })).toBeEnabled();
});

test('phone keeps navigation and recovers an interrupted Calendar download', async ({ page }) => {
  await checkCalendarRetry(page);
});
test('returning to Lists preserves the unsaved item through an interrupted runtime check', async ({
  page,
}) => {
  await page.goto('/lists');
  const field = page.getByPlaceholder('Add an item');
  await field.fill('School picnic');
  await page.route('**/api/v1/runtime', (route) =>
    route.fulfill({ status: 503, body: 'Temporarily unavailable' }),
  );
  await page.evaluate(() => window.dispatchEvent(new Event('pageshow')));
  const banner = page.getByRole('status').filter({ hasText: 'Connection interrupted' });
  await expect(banner).toBeVisible({ timeout: 12000 });
  await expect(field).toHaveValue('School picnic');
  let writes = 0;
  page.on('request', (request) => {
    if (request.method() === 'POST' && request.url().includes('/items')) writes++;
  });
  await field.press('Enter');
  await expect(page.getByText('Reconnect to Hearth before saving.')).toBeVisible();
  expect(writes).toBe(0);
  await page.unroute('**/api/v1/runtime');
  await banner.getByRole('button', { name: 'Try again' }).click();
  await expect(banner).toHaveCount(0);
  await expect(field).toHaveValue('School picnic');
});

test('a lost Add person reply can be retried once and Remove names the person for confirmation', async ({
  page,
}) => {
  const requests: string[] = [];
  await page.goto('/admin/people');
  const form = page.locator('form.admin-form--add-member');
  const name = form.getByLabel('Display name');
  await name.fill('River');
  await page.route('**/households/*/members', async (route) => {
    requests.push(route.request().postDataJSON().requestId as string);
    const response = await route.fetch();
    expect(response.ok()).toBe(true);
    if (requests.length === 1) await route.abort('failed');
    else await route.fulfill({ response });
  });
  await form.getByRole('button', { name: 'Add person' }).click();
  await expect(form.getByRole('button', { name: 'Retry previous addition' })).toBeVisible();
  await expect(name).toHaveValue('River');
  await form.getByRole('button', { name: 'Retry previous addition' }).click();
  await expect(name).toHaveValue('');
  expect(requests).toHaveLength(2);
  expect(requests[1]).toBe(requests[0]);
  const row = page
    .locator('form.member-editor')
    .filter({ has: page.getByText('River', { exact: true }) });
  await expect(row).toHaveCount(1);
  await row.getByRole('button', { name: 'Remove', exact: true }).click();
  await expect(row.getByRole('button', { name: 'Keep River' })).toBeFocused();
  await row.getByRole('button', { name: 'Keep River' }).click();
  await expect(row).toHaveCount(1);
  await expect(row.getByRole('button', { name: 'Remove', exact: true })).toBeFocused();
  await row.getByRole('button', { name: 'Remove', exact: true }).click();
  await row.getByRole('button', { name: 'Remove River' }).click();
  await expect(row).toHaveCount(0);
});

test('renaming preserves a reminder time and reopening Edit uses the latest saved details', async ({
  page,
  request,
}) => {
  const initial = {
    title: 'Library',
    dueLocalDate: '2026-08-04',
    dueAt: '2026-08-04T01:00:00.000Z',
    hasDueTime: true,
  };
  const response = await request.post(home + '/reminders', {
    headers,
    data: { ...initial, requestId: 'request_usability_create' },
  });
  expect(response.ok()).toBe(true);
  const { reminder } = await response.json();
  await page.goto('/reminders');
  const row = page
    .locator('article.reminder-row')
    .filter({ has: page.getByRole('heading', { name: /Library/ }) });
  const edit = page.locator('form.reminder-row--editing');
  const title = edit.getByLabel('Reminder title');
  await row.getByRole('button', { name: 'Edit' }).click();
  await title.fill('Library visit');
  await edit.getByRole('button', { name: 'Save' }).click();
  await expect(row).toContainText(/9:00\s*am/i);
  const updated = {
    ...initial,
    title: 'Library collection',
    dueLocalDate: '2026-08-07',
    dueAt: '2026-08-07T01:00:00.000Z',
  };
  expect(
    (
      await request.put(home + '/reminders/' + reminder.id, {
        headers,
        data: { ...updated, requestId: 'request_usability_remote_edit' },
      })
    ).ok(),
  ).toBe(true);
  await expect(row.getByRole('heading')).toHaveText(updated.title);
  await row.getByRole('button', { name: 'Edit' }).click();
  await expect(title).toHaveValue(updated.title);
  await expect(edit.getByLabel('Due date')).toHaveValue(updated.dueLocalDate);
  await title.fill('Discard this edit');
  await edit.getByRole('button', { name: 'Cancel' }).click();
  await row.getByRole('button', { name: 'Edit' }).click();
  await expect(title).toHaveValue(updated.title);
});

test('both device setup links fit on the initial More screen and HA shows each direction', async ({
  page,
}) => {
  await page.goto('/more');
  const menu = page.locator('.more-screen');
  for (const name of ['Phones & screens', 'Connections']) {
    await expect(menu.getByRole('link', { name, exact: true })).toBeInViewport({ ratio: 1 });
  }
  await menu.getByRole('link', { name: 'Connections', exact: true }).click();
  const ha = page.locator('[data-focus-id="connection-home-assistant"]');
  await expect(ha).toContainText('Home Assistant controls Hearth');
  await expect(ha).toContainText('Hearth runs home actions');
  expect(await page.evaluate(() => document.documentElement.scrollWidth)).toBeLessThanOrEqual(390);
});

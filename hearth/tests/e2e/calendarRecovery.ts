import { expect, type Page } from '@playwright/test';

export async function checkCalendarRetry(page: Page) {
  await page.goto('/today');
  await expect(page.getByRole('heading', { name: 'Today', exact: true })).toBeVisible();
  await page.route(
    /\/(?:assets\/AgendaScreen-[^/]+\.js|src\/screens\/AgendaScreen\.tsx)(?:\?.*)?$/,
    (route) => route.abort('failed'),
    { times: 1 },
  );
  const calendar = page
    .getByRole('link', { name: 'Calendar', exact: true })
    .filter({ visible: true })
    .first();
  await calendar.focus();
  await page.keyboard.press('Enter');
  await expect(page.getByRole('heading', { name: 'This page couldn’t open' })).toBeVisible();
  await expect(page.getByRole('link', { name: 'Return to Today' })).toBeVisible();
  await expect(calendar).toBeVisible();
  const retry = page.getByRole('button', { name: 'Try again' });
  await retry.focus();
  await page.keyboard.press('Enter');
  await expect(page.getByRole('heading', { name: 'Agenda', exact: true })).toBeVisible();
}

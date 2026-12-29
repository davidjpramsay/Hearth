import { randomBytes } from 'node:crypto';
import AxeBuilder from '@axe-core/playwright';
import { expect, test } from '@playwright/test';

const api = 'http://127.0.0.1:4310/api/v1';

for (const width of [320, 390, 1280]) {
  test(`iPhone Favourites approves and revokes one simulated phone at ${width}px`, async ({
    page,
    request,
  }, info) => {
    expect((await request.post(api + '/demo/reset')).ok()).toBe(true);
    const errors: string[] = [];
    page.on('pageerror', (error) => errors.push(error.message));
    page.on('console', (message) => {
      if (['warning', 'error'].includes(message.type())) errors.push(message.text());
    });
    const start = async (label: string) => {
      const headers = {
        authorization: 'HearthPhoto hp_' + randomBytes(32).toString('base64url'),
      };
      const pending = await request.post(api + '/photo-companion/pairings', {
        headers,
        data: { requestId: 'request_e2e_' + label },
      });
      expect(pending.ok()).toBe(true);
      return {
        code: (await pending.json()).code as string,
        session: () => request.get(api + '/photo-companion/session', { headers }),
      };
    };
    const first = await start('first');
    const second = await start('second');
    await page.setViewportSize({ width, height: width === 1280 ? 720 : 844 });
    await page.emulateMedia({ colorScheme: width === 320 ? 'dark' : 'light' });
    await page.goto('/more');
    await page.getByRole('link', { name: 'Manage photos' }).click();
    await expect(page.getByRole('heading', { name: 'Manage photos' })).toBeVisible();
    const panel = page.getByRole('button', { name: 'iPhone Favourites' });
    await expect(panel).toHaveAttribute('aria-expanded', 'false');
    await expect(page.locator('input[type=file]')).toHaveCount(0);
    await expect(page.getByRole('button', { name: 'Choose photos' })).toHaveCount(0);
    await expect(panel).toBeFocused();
    await page.keyboard.press('Enter');
    await expect(panel).toHaveAttribute('aria-expanded', 'true');
    const code = page.getByLabel('Six letters from Hearth Companion');
    await page.keyboard.press('ArrowDown');
    await expect(code).toBeFocused();
    const approve = page.getByRole('button', { name: 'Approve iPhone' });
    const label = page.getByLabel('iPhone name');
    await expect(approve).toBeDisabled();
    await code.fill(first.code.toLowerCase());
    await expect(code).toHaveValue(first.code);
    await page.keyboard.press('Tab');
    await expect(label).toBeFocused();
    await label.fill('First phone');
    await page.keyboard.press('Tab');
    await expect(approve).toBeFocused();
    await page.keyboard.press('Enter');
    await expect(page.getByText(/First phone approved/)).toBeVisible();
    await expect(code).toHaveValue('');
    expect(await (await first.session()).json()).toEqual({ state: 'connected' });
    expect(await (await second.session()).json()).toEqual({ state: 'waiting' });
    await code.fill(second.code);
    await label.fill('Second phone');
    await approve.click();
    await expect(page.getByText(/Second phone approved/)).toBeVisible();
    await expect(page.locator('.photo-phones__device')).toHaveCount(2);
    await expect(page.locator('vite-error-overlay')).toHaveCount(0);
    await expect(page.locator('body')).not.toContainText('HearthPhoto hp_');
    await expect
      .poll(() => page.evaluate(() => document.documentElement.scrollWidth <= innerWidth))
      .toBe(true);
    await page.locator('.photo-phones').scrollIntoViewIfNeeded();
    await page.screenshot({ path: info.outputPath(`photo-companions-${width}.png`) });
    const audit = await new AxeBuilder({ page }).include('.photo-phones').analyze();
    expect(
      audit.violations.filter((issue) => ['critical', 'serious'].includes(issue.impact ?? '')),
    ).toEqual([]);
    const remove = page.getByRole('button', { name: 'Disconnect First phone' });
    await remove.click();
    await page.getByRole('button', { name: 'Keep connected' }).click();
    expect((await first.session()).ok()).toBe(true);
    await remove.click();
    await page.getByRole('button', { name: 'Disconnect iPhone' }).click();
    await expect(panel).toBeFocused();
    await expect(page.locator('.photo-phones__device')).toHaveCount(1);
    expect((await first.session()).status()).toBe(401);
    expect(await (await second.session()).json()).toEqual({ state: 'connected' });
    await page.keyboard.press('Enter');
    await expect(panel).toHaveAttribute('aria-expanded', 'false');
    expect(errors).toEqual([]);
  });
}

import { test, expect } from '@playwright/test'

test.describe('Dashboard', () => {
  test('should load the home page', async ({ page }) => {
    await page.goto('/')
    await expect(page).toHaveTitle(/Feynman Home Dashboard/)
    await expect(page.getByRole('heading', { name: 'Dashboard' })).toBeVisible()
  })

  test('should keep an added widget after a reload', async ({ page }) => {
    await page.goto('/')
    await page.getByRole('button', { name: 'Add Widget' }).click()
    await page.getByRole('button', { name: /^Clock/ }).click()

    const clock = page.locator('[data-widget-type="clock"]')
    await expect(clock).toBeVisible()
    await page.reload()
    await expect(clock).toBeVisible()
  })

  test('should fit a phone screen without sideways scrolling', async ({
    page,
  }) => {
    await page.setViewportSize({ width: 375, height: 667 })
    await page.goto('/')
    await page.getByRole('button', { name: 'Add Widget' }).click()
    await page.getByRole('button', { name: /^Clock/ }).click()
    await expect(page.locator('[data-widget-type="clock"]')).toBeVisible()

    const addButton = await page
      .getByRole('button', { name: 'Add widget to dashboard' })
      .boundingBox()
    expect(addButton!.x + addButton!.width).toBeLessThanOrEqual(375)
    expect(
      await page.evaluate(() => document.documentElement.scrollWidth)
    ).toBeLessThanOrEqual(375)
  })
})

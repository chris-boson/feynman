import { test, expect } from '@playwright/test'

test.describe('Energy page', () => {
  test('loads at /', async ({ page }) => {
    await page.goto('/')
    await expect(page).toHaveTitle(/Feynman/)
  })

  test('fits a phone screen without horizontal scroll', async ({ page }) => {
    await page.setViewportSize({ width: 375, height: 667 })
    await page.goto('/')
    const overflow = await page.evaluate(() => document.documentElement.scrollWidth - window.innerWidth)
    expect(overflow).toBeLessThanOrEqual(0)
  })

  test('has history controls large enough to tap on a phone', async ({ page }) => {
    await page.setViewportSize({ width: 375, height: 667 })
    await page.goto('/')
    const controls = page.getByRole('region', { name: 'History' }).locator('button')
    await expect(controls).toHaveCount(6)
    for (const button of await controls.all()) {
      const box = await button.boundingBox()
      expect(box!.height).toBeGreaterThanOrEqual(38)
      expect(box!.width).toBeGreaterThanOrEqual(38)
    }
  })
})

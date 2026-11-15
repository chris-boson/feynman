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
})

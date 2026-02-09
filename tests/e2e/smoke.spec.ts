import { test, expect } from '@playwright/test'

test.describe('Dashboard', () => {
  test('should load the home page', async ({ page }) => {
    await page.goto('/')
    await expect(page).toHaveTitle(/Feynman Home Dashboard/)
  })

  test('should display the dashboard heading', async ({ page }) => {
    await page.goto('/')
    await expect(
      page.getByRole('heading', { name: 'Feynman Home Dashboard' })
    ).toBeVisible()
  })

  test('should be responsive on mobile viewport', async ({ page }) => {
    await page.setViewportSize({ width: 375, height: 667 })
    await page.goto('/')
    await expect(
      page.getByRole('heading', { name: 'Feynman Home Dashboard' })
    ).toBeVisible()
  })
})

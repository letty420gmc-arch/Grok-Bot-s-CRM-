import { expect, test } from "@playwright/test";
import { expectNoHorizontalOverflow, isMobile, PAGES, watchErrors } from "./helpers";

test.describe("Spanish", () => {
  test("the EN / ES switch changes the page and is remembered", async ({ page }, info) => {
    await page.goto("/");
    await expect(page.locator("html")).toHaveAttribute("lang", "en");
    if (isMobile(info)) await page.getByRole("button", { name: "Open menu" }).click();
    await page.getByRole("radio", { name: "Español" }).filter({ visible: true }).click();
    await expect(page.getByRole("heading", { name: /Buen[oa]s/ })).toBeVisible();
    await page.goto("/deals");
    await expect(page.locator("html")).toHaveAttribute("lang", "es");
    await expect(page.getByRole("heading", { name: "Tratos" })).toBeVisible();
  });

  test("a link from Squad World brings its language along", async ({ page }) => {
    await page.goto("/pipeline?view=table&lang=es");
    await expect(page).toHaveURL(/\/pipeline\?view=table$/);
    await expect(page.getByRole("heading", { name: "Embudo" })).toBeVisible();
  });

  test.describe("for a browser set to Spanish", () => {
    test.use({ locale: "es-BO" });
    test("every page fits and has no errors", async ({ page }) => {
      test.slow();
      const errors = watchErrors(page);
      for (const { path } of PAGES) {
        await page.goto(path);
        await expect(page.locator("html")).toHaveAttribute("lang", "es");
        await expectNoHorizontalOverflow(page);
      }
      expect(errors).toEqual([]);
    });
  });
});

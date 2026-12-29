import { expect, test } from "@playwright/test";
import { isMobile } from "./helpers";

const WORLD = "https://squad-world.marvz-studio.workers.dev";

test.describe("links to Squad World (the 3D view)", () => {
  test("sidebar and top bar open the agency office", async ({ page }, info) => {
    await page.goto("/");
    if (isMobile(info)) await page.getByRole("button", { name: "Open menu" }).click();
    const nav = page.getByTestId("world-link-nav").filter({ visible: true }).first();
    await expect(nav).toHaveAttribute("href", `${WORLD}/?office=agency&lang=en`);
    await expect(nav).toHaveAttribute("target", "_blank");
    if (!isMobile(info)) await expect(page.getByTestId("world-link-top")).toHaveAttribute("href", `${WORLD}/?office=agency&lang=en`);
  });

  test("overview opens the CRM view in 3D", async ({ page }) => {
    await page.goto("/");
    await expect(page.getByTestId("world-link-page")).toHaveAttribute("href", `${WORLD}/?office=agency&view=stats&lang=en`);
  });

  test("activity for one agent opens that agent in 3D", async ({ page }) => {
    await page.goto("/activity?agent=hunter");
    const link = page.getByTestId("world-link-page");
    await expect(link).toHaveAttribute("href", `${WORLD}/?office=agency&agent=hunter&lang=en`);
    await expect(link).toContainText("Watch Hunter in 3D");
  });

  test("gigs page opens the Job Hunting Office", async ({ page }) => {
    await page.goto("/gigs");
    await expect(page.getByTestId("world-link-page")).toHaveAttribute("href", `${WORLD}/?office=gigs&lang=en`);
  });
});

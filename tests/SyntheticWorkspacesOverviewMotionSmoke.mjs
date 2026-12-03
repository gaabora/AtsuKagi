import assert from 'node:assert/strict';
import { createRequire } from 'node:module';
import { fileURLToPath } from 'node:url';
import { makeFixturePage } from '../plugins/SyntheticWorkspaces/ui-v2/dev.ts';

// Use a fresh headless context for each motion preference. The sample never reaches the network or Haribol.
const require = createRequire(import.meta.url);
const { chromium } = require(process.env.HARIBOL_PLAYWRIGHT_DIR || 'playwright-core');
const view = new URL('../plugins/SyntheticWorkspaces/ui-v2/', import.meta.url);
const resource = filename => Bun.file(new URL(filename, view));
const compiled = await Bun.build({ entrypoints: [fileURLToPath(new URL('dev-fixture.ts', view))], target: 'browser', format: 'iife' });
assert.ok(compiled.success, 'Compile the sample host');
const serve = makeFixturePage(await resource('overview.html').text(), await compiled.outputs[0].text(), resource);
const browser = await chromium.launch({ headless: true, executablePath: process.env.HARIBOL_CHROMIUM_PATH });

try {
  for (const preference of ['no-preference', 'reduce']) {
    const context = await browser.newContext({ reducedMotion: preference, viewport: { width: 1200, height: 900 }, serviceWorkers: 'block' });
    try {
      await context.route('**/*', async route => {
        const url = new URL(route.request().url());
        if (url.origin !== 'http://127.0.0.1:3002') return route.abort();
        const response = serve(new Request(url));
        await route.fulfill({ status: response.status, headers: Object.fromEntries(response.headers), body: await response.text() });
      });
      const page = await context.newPage();
      const pageErrors = [];
      page.on('pageerror', error => pageErrors.push(error.message));
      await page.goto('http://127.0.0.1:3002/?tiles=on');
      const target = page.locator('[data-cell="preview-e"]');
      const column = target.locator('[data-runtime-record-id="sample-project"]');
      const source = page.locator('[data-cell="preview-nw"] [data-runtime-record-id="sample-notes"]');
      await target.locator('.tile-divider').waitFor();
      const area = await target.boundingBox();
      const divider = await target.locator('.tile-divider').boundingBox();
      const midY = divider.y + divider.height / 2;
      await page.mouse.move(divider.x + divider.width / 2, midY);
      await page.mouse.down();
      await page.mouse.move(area.x + area.width * .82, midY, { steps: 4 });
      await page.mouse.up();
      await page.waitForFunction(() => window.WorkspaceOverviewFixture.snapshot().workspaces.find(space => space.id === 'preview-e').tilePreview.root.share > 790);
      const before = await page.evaluate(() => ({
        state: window.WorkspaceOverviewFixture.snapshot(), count: window.WorkspaceOverviewFixture.commands().length
      }));
      const original = await source.boundingBox();
      const narrow = await column.boundingBox();
      await page.evaluate(() => {
        const originalAnimate = Element.prototype.animate;
        window.sampleGhostMotions = [];
        Element.prototype.animate = function (...args) {
          const animation = originalAnimate.apply(this, args);
          if (this.hasAttribute('data-ghost')) window.sampleGhostMotions.push(animation.effect.getTiming().duration);
          return animation;
        };
      });
      await page.mouse.move(original.x + original.width / 2, original.y + original.height / 2);
      await page.mouse.down();
      await page.mouse.move(narrow.x + narrow.width - 4, narrow.y + narrow.height / 2, { steps: 8 });
      const blocked = target.locator('.tile-target.tile-blocked');
      await blocked.waitFor();
      assert.equal(await blocked.getAttribute('data-tile-edge'), 'right');
      const cssMotion = await blocked.evaluate(cue => getComputedStyle(cue).transitionDuration.split(',').some(duration => parseFloat(duration) > 0));
      assert.equal(cssMotion, preference !== 'reduce', 'The preview cue must respect the browser motion preference');
      await page.mouse.up();
      await page.locator('[data-ghost]').waitFor({ state: 'detached' });
      await page.getByText('A window does not fit in the tile.', { exact: true }).waitFor();
      const after = await page.evaluate(() => ({
        state: window.WorkspaceOverviewFixture.snapshot(), count: window.WorkspaceOverviewFixture.commands().length, motions: window.sampleGhostMotions
      }));
      assert.deepEqual(after.state, before.state, 'The refusal must keep the previous draft and window frames');
      assert.equal(after.count, before.count, 'An invalid tile must not send a command');
      assert.deepEqual(await source.boundingBox(), original, 'The card must return to the same visible frame');
      assert.equal(after.motions.length, preference === 'reduce' ? 0 : 1, 'Only normal motion can animate the return');
      if (after.motions.length) assert.ok(after.motions[0] > 0);
      assert.deepEqual(pageErrors, []);
      console.log('PASS: refused tile, unchanged draft and frame; motion=' + preference + ', return animations=' + after.motions.length);
    } finally { await context.close(); }
  }
} finally { await browser.close(); }

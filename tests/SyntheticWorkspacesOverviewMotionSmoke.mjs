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
      await page.addInitScript(() => {
        const animate = Element.prototype.animate;
        window.sampleThumbnailMotions = [];
        Element.prototype.animate = function (frames, options) {
          if (this.classList.contains('window-thumbnail')) window.sampleThumbnailMotions.push({ frames, duration: options.duration });
          return animate.call(this, frames, options);
        };
      });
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
      await page.locator('.window-thumbnail').first().waitFor();
      const arrivals = await page.evaluate(() => window.sampleThumbnailMotions);
      if (preference === 'reduce') assert.deepEqual(arrivals, []);
      else {
        assert.ok(arrivals.length > 0);
        assert.deepEqual(arrivals[0], { frames: [{ opacity: 0 }, { opacity: 1 }], duration: 150 });
      }
      const dispatched = await page.evaluate(() => {
        let started = false;
        chrome.webview.hostObjects.SwitchWorkspace = input => new Promise(resolve => {
          started = true;
          window.refuseSwitch = () => resolve({
            requestId: JSON.parse(input).requestId, ok: false,
            modelRevision: window.WorkspaceOverviewFixture.snapshot().modelRevision,
            error: { message: 'Test switch refused' }
          });
        });
        document.querySelector('[data-cell="preview-e"] .workspace-target').click();
        return started;
      });
      assert.equal(dispatched, true, 'The fade must not defer transport to another frame or timer');
      assert.equal(await page.locator('.exit-shade').count(), 0, 'The installed page must not draw a second transition layer');
      await page.evaluate(() => window.refuseSwitch());
      await page.getByText('Test switch refused', { exact: true }).waitFor();
      assert.deepEqual(await page.evaluate(() => window.WorkspaceOverviewFixture.snapshot()), after.state, 'A refused switch must keep the overview and draft');
      await page.evaluate(() => {
        window.sampleWarmImage = document.querySelector('[data-runtime-record-id="sample-editor"] .window-thumbnail');
        window.sampleWarmBefore = window.WorkspaceOverview.getThumbnailStats().decoded;
        document.querySelector('#close-button').click();
      });
      await page.waitForFunction(() => !window.WorkspaceOverviewFixture.snapshot().isOpen);
      await page.waitForFunction(() => !document.querySelector('.window-thumbnail'));
      const motionCount = await page.evaluate(() => {
        window.WorkspaceOverviewFixture.reopen();
        return window.sampleThumbnailMotions.length;
      });
      await page.waitForFunction(() => {
        const current = document.querySelector('[data-runtime-record-id="sample-editor"] .window-thumbnail');
        return current && current === window.sampleWarmImage;
      });
      assert.equal(await page.evaluate(() => window.WorkspaceOverview.getThumbnailStats().decoded), await page.evaluate(() => window.sampleWarmBefore));
      assert.equal(await page.evaluate(() => window.sampleThumbnailMotions.length), motionCount);
      const notes = page.locator('[data-cell="preview-nw"]');
      await notes.hover();
      await notes.getByRole('button', { name: 'Settings for Notes' }).click();
      const options = notes.locator('.workspace-options');
      await options.getByRole('textbox', { name: 'Name' }).fill('Browser notes');
      await options.getByLabel('Color', { exact: true }).fill('#325c8b');
      await options.getByRole('button', { name: 'Save' }).click();
      await page.waitForFunction(() => window.WorkspaceOverviewFixture.snapshot().workspaces.find(space => space.id === 'preview-nw').color === '#325C8B');
      await options.getByRole('button', { name: 'Tiles', exact: true }).click();
      await page.waitForFunction(() => window.WorkspaceOverviewFixture.snapshot().draftCount > 0);
      await page.keyboard.press('Escape');
      await options.waitFor({ state: 'detached' });
      assert.equal(await page.evaluate(() => window.WorkspaceOverviewFixture.snapshot().isOpen), true);
      const style = await page.locator('.window-rect.active-window').first().evaluate(card => ({
        outer: getComputedStyle(card, '::after').top,
        width: getComputedStyle(card, '::after').borderTopWidth,
        clip: getComputedStyle(card.querySelector('.window-content')).overflow
      }));
      assert.deepEqual(style, { outer: '-2px', width: '3px', clip: 'hidden' });
      const zoom = await page.evaluate(() => {
        const receiver = window.WorkspaceOverview;
        const state = window.WorkspaceOverviewFixture.snapshot();
        const frame = receiver.prepareExitMotion('preview-n', 150, []);
        const element = document.getElementById('workspace-grid');
        const moving = element.getAnimations().length;
        const transformed = element.style.transform.includes('scale(3)');
        receiver.resetZoom();
        return { frame: /^\d+x\d+:[A-Za-z0-9+/]+=*$/.test(frame), transformed, moving, reset: !element.style.transform };
      });
      assert.deepEqual(zoom, { frame: true, transformed: true, moving: preference === 'reduce' ? 0 : 1, reset: true });
      assert.deepEqual(pageErrors, []);
      console.log('PASS: refused tile, unchanged draft and frame; motion=' + preference + ', return animations=' + after.motions.length);
      console.log('PASS: cold and warm previews, outer focus ring, zoom map, immediate switch dispatch, refused switch; motion=' + preference);
      console.log('PASS: per-workspace menu saves appearance, stages tiling and closes without switching; motion=' + preference);
    } finally { await context.close(); }
  }
} finally { await browser.close(); }

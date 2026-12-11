// Rasterise an SVG to PNG at a given square size using headless Chromium.
// usage: node render.cjs <jobs.json>   jobs = [{svg, out, size}]
const { chromium } = require('playwright');
const fs = require('fs');
const path = require('path');
(async () => {
  const jobs = JSON.parse(fs.readFileSync(process.argv[2], 'utf8'));
  const browser = await chromium.launch();
  const page = await browser.newPage();
  for (const j of jobs) {
    const svg = fs.readFileSync(j.svg, 'utf8');
    await page.setViewportSize({ width: j.size, height: j.size });
    await page.setContent(
      `<html><body style="margin:0;background:transparent">` +
      `<img style="display:block;width:${j.size}px;height:${j.size}px" src="data:image/svg+xml;base64,${Buffer.from(svg).toString('base64')}"></body></html>`);
    fs.mkdirSync(path.dirname(j.out), { recursive: true });
    await page.screenshot({ path: j.out, omitBackground: true, clip: { x: 0, y: 0, width: j.size, height: j.size } });
  }
  await browser.close();
})();

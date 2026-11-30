// Renders linkedin-graphic.html to a 1080x1350 image at 2x (2160x2700); run from this folder.
const { chromium } = require(require('child_process').execSync('npm root -g').toString().trim() + '/playwright');
(async () => {
  const b = await chromium.launch({ executablePath: '/opt/pw-browsers/chromium' });
  const p = await (await b.newContext({ viewport: { width: 1080, height: 1350 }, deviceScaleFactor: 2 })).newPage();
  await p.goto('file://' + process.cwd() + '/linkedin-graphic.html', { waitUntil: 'networkidle' });
  await p.evaluate(() => document.fonts.ready); await p.waitForTimeout(600);
  console.log(await p.evaluate(() => { const r = document.querySelector('dl').getBoundingClientRect(), s = document.querySelector('.stamp').getBoundingClientRect(), f = document.querySelector('.foot').getBoundingClientRect(); return 'details end ' + Math.round(r.bottom) + ' | stamp top ' + Math.round(s.top) + ' | footer top ' + Math.round(f.top); }));
  await (await p.$('#art')).screenshot({ path: 'Opening-Statement-2027-LinkedIn.png' });
  await b.close();
})();

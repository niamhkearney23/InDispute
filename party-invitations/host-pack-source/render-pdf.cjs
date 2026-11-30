// Renders host-pack.html to host-pack.pdf (A4) with the system Chromium; run from this folder.
const { chromium } = require(require('child_process').execSync('npm root -g').toString().trim() + '/playwright');
(async () => {
  const b = await chromium.launch({ executablePath: '/opt/pw-browsers/chromium' });
  const p = await (await b.newContext()).newPage();
  await p.goto('file://' + process.cwd() + '/host-pack.html', { waitUntil: 'networkidle' });
  await p.evaluate(() => document.fonts.ready); await p.waitForTimeout(500);
  console.log(await p.evaluate(() => [...document.querySelectorAll('.page')].map((pg, i) => {
    const foot = pg.querySelector('.foot').getBoundingClientRect().top; let max = 0;
    pg.querySelectorAll('*').forEach(el => { if (el.closest('.foot')) return; const r = el.getBoundingClientRect(); if (r.height) max = Math.max(max, r.bottom); });
    return 'page ' + (i + 1) + ': content ends ' + Math.round(foot - max) + 'px above footer';
  }).join('\n')));
  await p.pdf({ path: 'host-pack.pdf', format: 'A4', printBackground: true, preferCSSPageSize: true });
  await b.close();
})();

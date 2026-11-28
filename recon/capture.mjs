import { chromium } from 'playwright';
import fs from 'fs';
const base = process.argv[2];
const out = 'recon/out';
fs.mkdirSync(out + '/bodies', { recursive: true });
const browser = await chromium.launch();
const ctx = await browser.newContext({ locale: 'es-ES', userAgent: 'Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1' });
const page = await ctx.newPage();
const log = [];
let n = 0;
page.on('response', async (r) => {
  const url = r.url(); const ct = r.headers()['content-type'] || '';
  const entry = { url, status: r.status(), ct, method: r.request().method(), type: r.request().resourceType() };
  log.push(entry);
  if (/json|javascript|text\/plain|xml|csv/.test(ct) || /\.(json|js|xml|csv)(\?|$)/.test(url)) {
    try { const b = await r.body(); const f = `${String(n++).padStart(3,'0')}_` + url.replace(/^https?:\/\//,'').replace(/[^a-zA-Z0-9._-]/g,'_').slice(0,150); fs.writeFileSync(`${out}/bodies/${f}`, b); entry.saved = f; } catch (e) {}
  }
});
async function visit(u) {
  try { await page.goto(u, { waitUntil: 'networkidle', timeout: 60000 }); } catch (e) { log.push({ visitError: u, e: String(e) }); }
  await page.waitForTimeout(4000);
}
await visit(base);
fs.writeFileSync(`${out}/home.html`, await page.content());
fs.writeFileSync(`${out}/home.txt`, await page.innerText('body').catch(() => ''));
const links = await page.$$eval('a[href]', as => [...new Set(as.map(a => a.href))]);
fs.writeFileSync(`${out}/links.json`, JSON.stringify(links, null, 1));
const internal = links.filter(l => l.startsWith(base)).slice(0, 25);
for (const l of internal) await visit(l);
await page.screenshot({ path: `${out}/last.png`, fullPage: true }).catch(()=>{});
fs.writeFileSync(`${out}/network.json`, JSON.stringify(log, null, 1));
await browser.close();

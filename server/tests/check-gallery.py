"""Open the same offline gallery the recipient gets. No external origin or saved browser data."""
from pathlib import Path
import json
from playwright.sync_api import sync_playwright

ROOT=Path(__file__).resolve().parents[1]
folder=ROOT/'evidence/assistant-next'
target=folder/'index.html'
(ROOT.parent/'.cache').mkdir(parents=True,exist_ok=True)
with sync_playwright() as pw:
    browser=pw.chromium.launch(channel='msedge')
    try:
        for width in (1280,390,320):
            ctx=browser.new_context(viewport={'width':width,'height':840},offline=True)
            ui=ctx.new_page()
            errors=[]
            ui.on('pageerror',lambda err:errors.append(str(err)))
            ui.goto(target.as_uri())
            ui.evaluate('document.fonts.ready')
            for i in range(4):
                ui.locator('#modes button').nth(i).click()
                ui.evaluate("""async()=>{await Promise.all([...document.querySelectorAll('.image img')].map(i=>{i.loading='eager';return i.decode()}))}""")
                assert ui.evaluate("document.documentElement.scrollWidth<=innerWidth")
                assert ui.locator('figure').count()>=8
                if i < 2:
                    originals={p.name for p in folder.glob(("windows-" if i==0 else "android-")+"*.png")}
                    shown=ui.locator(".image img").evaluate_all("nodes=>nodes.map(img=>img.getAttribute('src'))")
                    assert len(shown)==len(set(shown)) and set(shown)==originals, (i,originals.symmetric_difference(shown))
                first=ui.locator('.image img').first.get_attribute('src')
                if i==(0 if width>600 else 1) and width!=320:
                    ui.screenshot(path=str(ROOT.parent/'.cache'/('assistant-gallery-'+str(width)+'.png')))
                ui.locator('.image').first.click()
                assert ui.locator('#large').get_attribute('src')==first
                ui.keyboard.press('ArrowRight')
                assert ui.locator('#large').get_attribute('src')!=first
                ui.keyboard.press('ArrowLeft')
                assert ui.locator('#large').get_attribute('src')==first
                ui.keyboard.press('Escape')
                assert not ui.locator('#viewer').is_visible()
                for path in ui.locator('header a:not([href^="#"]), aside a').evaluate_all('a=>a.map(e=>e.getAttribute("href"))'):
                    assert (folder/path).resolve().is_file(),path
            ui.goto((folder/"compare.html").as_uri())
            ui.evaluate("Promise.all([...document.images].map(i=>i.decode()))")
            assert ui.locator("section").count()==6 and ui.locator("figure img").count()==12
            pairs=ui.locator("figure a").evaluate_all('a=>a.map(t=>t.getAttribute("href"))')
            assert len(set(pairs))==12 and all(old=="audit-first/"+new for old,new in zip(pairs[::2],pairs[1::2]))
            assert ui.evaluate("document.documentElement.scrollWidth<=innerWidth")
            for ref in ui.locator("a[href]").evaluate_all('a=>a.map(t=>t.getAttribute("href"))'):
                if not ref.startswith("#"):assert (folder/ref).resolve().is_file(),ref
            assert not errors,errors
            print('PASS',width,'all four views, native inventory, six comparison pairs, pictures, local links, keys, width')
            ctx.close()
    finally:browser.close()
for path in folder.rglob('*.json'):json.loads(path.read_text(encoding='utf-8'))
assert all(p.stat().st_size for p in folder.rglob('*') if p.is_file())
print('PASS no empty evidence or invalid JSON')

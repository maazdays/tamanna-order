#!/usr/bin/env python3
"""TCM Fresh automated tests.

Run from the repo root:   python3 tests/run_tests.py
Only some tests:           python3 tests/run_tests.py cart search
Needs: pip install playwright && playwright install chromium

The database is never touched: every Supabase call is answered with
tests/catalog.json (menu) or empty data, so tests are safe to run anytime.
Exit code 0 = all passed, 1 = something broke.
"""
import asyncio, json, os, sys, threading, time, functools, http.server, socketserver, traceback
from playwright.async_api import async_playwright

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CAT = json.load(open(os.path.join(ROOT, 'tests', 'catalog.json')))
PORT = int(os.environ.get('TCM_TEST_PORT', '8765'))
BASE = f'http://localhost:{PORT}'
CHROME = os.environ.get('CHROME_PATH') or ('/usr/bin/google-chrome' if os.path.exists('/usr/bin/google-chrome') else None)
VIEWS = {'phone': (390, 844, True), 'tablet': (820, 1180, True), 'desktop': (1440, 900, False)}
RESULTS = []

def serve():
    class Quiet(http.server.SimpleHTTPRequestHandler):
        def log_message(self, *a): pass
    h = functools.partial(Quiet, directory=ROOT)
    socketserver.TCPServer.allow_reuse_address = True
    srv = socketserver.ThreadingTCPServer(('127.0.0.1', PORT), h)
    threading.Thread(target=srv.serve_forever, daemon=True).start()
    return srv

sys.path.insert(0, os.path.join(ROOT, 'tests'))
import mockdata as M

class Page:
    def __init__(self, browser, view, role=None):
        self.browser, self.view, self.role = browser, view, role
    async def __aenter__(self):
        w, h, touch = VIEWS[self.view]
        self.ctx = await self.browser.new_context(viewport={'width': w, 'height': h}, has_touch=touch, is_mobile=touch)
        self.errors = []
        if self.role:
            uid = M.OWNER if self.role == 'owner' else M.R1
            await self.ctx.add_init_script("localStorage.setItem('sb-%s-auth-token', %s);" % (M.REF, json.dumps(M.session(uid, 'owner@test.app' if self.role == 'owner' else '9000000001@staff.tamanna.app'))))
        async def supa(route):
            u = route.request.url
            if self.role:
                body = M.route_body(u, route.request.method, self.role, CAT)
            else:
                body = json.dumps(CAT) if 'rpc/catalog' in u else ('null' if '/rpc/' in u else '[]')
            await route.fulfill(status=200, content_type='application/json', body=body)
        await self.ctx.route('**/*supabase.co/**', supa)
        await self.ctx.route(lambda u: not u.startswith(BASE) and 'supabase.co' not in u, lambda r: r.abort())
        self.pg = await self.ctx.new_page()
        self.pg.on('pageerror', lambda e: self.errors.append(str(e)[:200]))
        return self
    async def __aexit__(self, *a):
        await self.ctx.close()
    async def open(self, path='/', wait=2200):
        await self.pg.goto(BASE + path)
        await self.pg.wait_for_timeout(wait)
    async def js(self, code):
        return await self.pg.evaluate(code)

def check(name, ok, detail=''):
    if not ok:
        raise AssertionError(f'{name} {detail}'.strip())

TESTS = {}
def test(name, views=('phone', 'tablet', 'desktop'), role=None):
    def deco(fn):
        TESTS[name] = (fn, views, role)
        return fn
    return deco

# ---------------- customer site ----------------
@test('loads')
async def t_loads(p):
    t0 = time.time(); await p.open('/', wait=0)
    await p.pg.wait_for_function("!document.documentElement.classList.contains('ldg')", timeout=6000)
    check('loader took too long', time.time() - t0 < 6)
    await p.pg.wait_for_timeout(1500)
    n = await p.js("document.querySelectorAll('#items .item,#mutton .item,#eggs .item,#addons .item').length")
    check('menu items shown', n >= 50, f'(got {n})')
    check('no horizontal scroll', await p.js('document.documentElement.scrollWidth-innerWidth') <= 1)
    broken = await p.js("[...document.images].filter(i=>i.complete&&i.src&&i.naturalWidth===0).map(i=>i.src.split('/').pop())")
    check('no broken images', not broken, str(broken[:5]))

@test('bestsellers_visible')
async def t_best(p):
    await p.open()
    await p.js("scrollTo(0,3000)"); await p.pg.wait_for_timeout(800); await p.js("scrollTo(0,0)"); await p.pg.wait_for_timeout(500)
    await p.js("document.getElementById('bsrow').scrollIntoView()"); await p.pg.wait_for_timeout(900)
    ops = await p.js("[...document.querySelectorAll('#bsrow .item')].map(e=>+getComputedStyle(e).opacity)")
    check('bestseller cards exist', len(ops) >= 3, f'({len(ops)})')
    check('every bestseller card is visible', all(o > 0.9 for o in ops), str(ops))
    await p.js("document.getElementById('bsrow').scrollLeft=9999"); await p.pg.wait_for_timeout(600)
    ops2 = await p.js("[...document.querySelectorAll('#bsrow .item')].map(e=>+getComputedStyle(e).opacity)")
    check('visible after swiping the row', all(o > 0.9 for o in ops2), str(ops2))

@test('rows_see_all')
async def t_rows(p):
    await p.open()
    for box in ['items', 'mutton', 'eggs', 'addons']:
        check(f'See all for {box}', await p.js(f"!!document.querySelector('.seeall2[data-cp={box}]')"))
    await p.js("document.querySelector('.seeall2[data-cp=mutton]').click()"); await p.pg.wait_for_timeout(700)
    n = await p.js("document.querySelectorAll('.catpg:not([hidden]) #mutton .item').length")
    check('category page shows mutton', n >= 10, f'(got {n})')
    await p.js("document.querySelector('.bnav [data-nav=home]').click()"); await p.pg.wait_for_timeout(600)
    check('category page closes', await p.js("!document.querySelector('.catpg:not([hidden])')"))
    check('mutton row back on home', await p.js("!!document.querySelector('main #mutton .item')"))

@test('cart')
async def t_cart(p):
    await p.open()
    first = "document.querySelector('main #items .item')"
    await p.js(f"{first}.querySelector('.addb').click()"); await p.pg.wait_for_timeout(300)
    q = await p.js(f"{first}.querySelector('.step output, .step .q, .step b')?.textContent||''")
    check('first add is 500 g', '500' in q or '0.5' in q, f'(shows {q!r})')
    check('cart bar appears', await p.js("!document.querySelector('.bar').classList.contains('empty')"))
    await p.js(f"{first}.querySelector('.step [data-p]').click()"); await p.pg.wait_for_timeout(300)
    q2 = await p.js(f"{first}.querySelector('.step output, .step .q, .step b')?.textContent||''")
    check('second + is 1 kg', '1' in q2 and 'kg' in q2, f'(shows {q2!r})')
    for i in range(12):
        await p.js(f"(()=>{{const b={first}.querySelector('.step [data-p]');if(b)b.click()}})()"); await p.pg.wait_for_timeout(60)
    check('5 kg cap opens bulk sheet', await p.js("!!document.querySelector('#bulksh:not([hidden])')"))
    await p.js("(()=>{const k=document.querySelector('#bulksh [data-close], #bulksh .keep, #bulksh button:last-child');if(k)k.click()})()")

@test('search')
async def t_search(p):
    await p.open()
    await p.js("(()=>{const q=document.getElementById('q');q.value='keema';q.dispatchEvent(new Event('input',{bubbles:true}))})()")
    await p.pg.wait_for_timeout(700)
    vis = await p.js("[...document.querySelectorAll('main .item')].filter(e=>e.offsetParent&&!e.closest('.bsrow')).map(e=>e.querySelector('.n').textContent)")
    check('search finds keema', len(vis) >= 2 and all('eema' in v for v in vis), str(vis[:6]))
    await p.js("(()=>{const q=document.getElementById('q');q.value='';q.dispatchEvent(new Event('input',{bubbles:true}))})()")
    await p.pg.wait_for_timeout(500)
    check('clearing search restores rows', await p.js("!document.body.classList.contains('searching')"))

@test('pages')
async def t_pages(p):
    await p.open()
    for nav in ['offers', 'orders', 'account', 'cats']:
        await p.js(f"document.querySelector('.bnav [data-nav={nav}]').click()"); await p.pg.wait_for_timeout(500)
        opened = await p.js("!!document.querySelector('.pgx:not([hidden]),.catpg:not([hidden])')")
        check(f'{nav} page opens', opened)
        await p.js("document.querySelector('.bnav [data-nav=home]').click()"); await p.pg.wait_for_timeout(500)
        check(f'{nav} page closes', await p.js("!document.querySelector('.pgx:not([hidden]),.catpg:not([hidden])')"))
    await p.js('scrollTo(0,600)'); await p.pg.wait_for_timeout(200)
    check('page still scrolls after pages', await p.js('scrollY') > 100)

@test('product_sheet')
async def t_pd(p):
    await p.open()
    await p.js("document.querySelector('main #items .item img.pimg').click()"); await p.pg.wait_for_timeout(600)
    check('product details open', await p.js("!!document.querySelector('.pd:not([hidden])') && document.body.classList.contains('pdopen')"))
    await p.pg.keyboard.press('Escape'); await p.pg.wait_for_timeout(500)
    check('product details close', await p.js("!document.body.classList.contains('pdopen')"))

@test('checkout_needs_location')
async def t_co(p):
    await p.open()
    await p.js("document.querySelector('main #items .item .addb').click()"); await p.pg.wait_for_timeout(300)
    await p.js("document.getElementById('send').click()"); await p.pg.wait_for_timeout(700)
    check('asks for location before checkout', await p.js("!!document.querySelector('#locsheet:not([hidden])') || document.body.classList.contains('co')"))

@test('out_of_stock_notify')
async def t_oos(p):
    await p.open()
    check('out-of-stock item shows Notify me', await p.js("!!document.querySelector('.item [data-ntf]')"))

@test('desktop_header', views=('desktop',))
async def t_dk(p):
    await p.open()
    check('desktop header visible', await p.js("!!document.querySelector('.dknav') && getComputedStyle(document.querySelector('.dknav')).display!=='none'"))
    check('bottom nav hidden on desktop', await p.js("getComputedStyle(document.querySelector('.bnav')).display==='none'"))
    await p.js("document.querySelector('main #items .item .addb').click()"); await p.pg.wait_for_timeout(500)
    check('cart count shows 1', (await p.js("document.getElementById('dkbdg').textContent")) == '1')

@test('phone_layout', views=('phone',))
async def t_ph(p):
    await p.open()
    check('bottom nav visible on phone', await p.js("getComputedStyle(document.querySelector('.bnav')).display!=='none'"))
    check('desktop header hidden on phone', await p.js("getComputedStyle(document.querySelector('.dknav')).display==='none'"))

@test('language')
async def t_lang(p):
    await p.open()
    grab = "[...document.querySelectorAll('main h2, main button, main p')].map(e=>e.textContent.trim())"
    before = await p.js(grab)
    await p.js("document.querySelector('[data-lang=kn]').click()"); await p.pg.wait_for_timeout(900)
    after = await p.js(grab)
    changed = sum(1 for a, b in zip(before, after) if a != b)
    check('Kannada changes page text', changed > 20, f'(only {changed} changed)')
    await p.js("document.querySelector('[data-lang=en]').click()"); await p.pg.wait_for_timeout(700)
    back = await p.js(grab)
    check('English comes back', sum(1 for a, b in zip(before, back) if a != b) < 5)

# ---------------- other apps ----------------
@test('store_app', views=('phone', 'desktop'))
async def t_store(p):
    await p.open('/admin/')
    check('store app shows login form', await p.js("!!document.getElementById('em')?.offsetParent && !!document.getElementById('pw')?.offsetParent"))

@test('rider_app', views=('phone',))
async def t_rider(p):
    await p.open('/partner/')
    check('rider app shows login form', await p.js("[...document.querySelectorAll('input')].some(i=>i.offsetParent)"))

@test('pay_page', views=('phone',))
async def t_pay(p):
    await p.open('/pay/')
    check('pay page renders', await p.js("document.body.innerText.trim().length>10"))


@test('store_dashboard', views=('phone', 'desktop'), role='owner')
async def t_store_dash(p):
    await p.open('/admin/', wait=2600)
    await p.pg.add_style_tag(content='#ringbox{display:none!important}')
    check('orders board shows 4 stages', await p.js("document.querySelectorAll('.board .col').length") >= 4)
    check('tickets rendered', await p.js("document.querySelectorAll('.tk').length") >= 8)
    check('riders strip shows riders', 'Salman' in (await p.js("document.querySelector('.rstrip')?.innerText||''")))
    await p.js("document.querySelector('[data-pk]').click()"); await p.pg.wait_for_timeout(300)
    check('packing tick works', await p.js("document.querySelectorAll('[data-pk].ok').length") >= 1)
    await p.js("document.querySelector('[data-pk].ok').click()"); await p.pg.wait_for_timeout(300)
    for t in ['rates', 'riders', 'prep', 'customers', 'reviews', 'team', 'reports', 'settings', 'orders']:
        await p.js(f"document.querySelector('#tabs [data-t={t}]')?.click()"); await p.pg.wait_for_timeout(600)
        check(f'{t} tab shows content', await p.js("document.getElementById('app').innerText.trim().length") > 20)
    check('auto-refresh pattern intact', await p.js("fetch(location.pathname).then(r=>r.text()).then(t=>/var BUILD='([^']+)'/.test(t))"))

@test('rider_dashboard', views=('phone',), role='partner')
async def t_rider_dash(p):
    await p.open('/partner/', wait=2600)
    txt = await p.js("document.body.innerText")
    check('rider sees the current order first', 'now' in txt.lower() and ('Deliver to customer' in txt or 'Pick up' in txt or 'accept' in txt.lower()))
    check('rider has bottom tabs', await p.js("document.querySelectorAll('#rtabs [data-tab]').length") == 3)
    await p.js("document.querySelector('#rtabs [data-tab=earn]').click()"); await p.pg.wait_for_timeout(400)
    check('rider sees stats in My numbers', 'Delivered' in await p.js("document.querySelector('.tabp[data-tabp=earn]').innerText"))
    await p.js("document.querySelector('#rtabs [data-tab=ord]').click()"); await p.pg.wait_for_timeout(300)
    check('rider sees orders to deliver', await p.js("document.body.innerText.includes('T0201-')"))
    check('call and navigate buttons', 'Call customer' in txt and 'Navigate' in txt)

async def main(only):
    srv = serve()
    fails = 0
    async with async_playwright() as pw:
        kw = {'args': ['--no-sandbox']}
        if CHROME: kw['executable_path'] = CHROME
        browser = await pw.chromium.launch(**kw)
        for name, (fn, views, role) in TESTS.items():
            if only and name not in only: continue
            for v in views:
                t0 = time.time()
                try:
                    async with Page(browser, v, role) as p:
                        await fn(p)
                        if p.errors: raise AssertionError('JavaScript error: ' + p.errors[0])
                    print(f'PASS  {name:24} {v:8} {time.time()-t0:4.1f}s', flush=True)
                except Exception as e:
                    fails += 1
                    msg = str(e).splitlines()[0][:200] if str(e) else traceback.format_exc().splitlines()[-1]
                    print(f'FAIL  {name:24} {v:8} {msg}', flush=True)
        await browser.close()
    srv.shutdown()
    print(f'\n{"ALL PASSED" if not fails else str(fails)+" FAILED"}')
    return 1 if fails else 0

if __name__ == '__main__':
    sys.exit(asyncio.run(main(set(sys.argv[1:]))))

#!/usr/bin/env python3
"""Static GitHub-project-path E2E; only uses synthetic local documents."""
from pathlib import Path
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
import threading, os, sys
from playwright.sync_api import sync_playwright, expect

ROOT=Path(__file__).resolve().parents[2]
class Static(SimpleHTTPRequestHandler):
    def __init__(self,*args,**kwargs): super().__init__(*args,directory=str(ROOT/'docs'),**kwargs)
    def do_GET(self):
        if not self.path.startswith('/json-studio/'):
            self.send_error(404);return
        self.path=self.path.removeprefix('/json-studio') or '/'
        return super().do_GET()
    def log_message(self,*args):pass

engine=os.environ.get('ENGINE','chromium')
server=ThreadingHTTPServer(('127.0.0.1',0),Static)
threading.Thread(target=server.serve_forever,daemon=True).start()
url=f'http://127.0.0.1:{server.server_port}/json-studio/'
qa=ROOT/'build'/'web-qa';qa.mkdir(parents=True,exist_ok=True)
with sync_playwright() as p:
    browser=getattr(p,engine).launch()
    ctx=browser.new_context(viewport={'width':1280,'height':900},locale='en-US',accept_downloads=True)
    if engine=='chromium':ctx.grant_permissions(['clipboard-read','clipboard-write'])
    page=ctx.new_page();errors=[];requests=[]
    page.on('pageerror',lambda e:errors.append(str(e)))
    page.on('request',lambda r:requests.append(r.url))
    ctx.route('**/*',lambda route:route.continue_() if route.request.url.startswith(url) else route.abort())
    def menu_click(id):
        page.locator('.command-menu summary').click()
        page.locator('#'+id).click()
    page.goto(url);expect(page.locator('#source')).to_have_value('');expect(page.locator('#result')).to_have_text('');expect(page.locator('#searchbar')).to_be_hidden();expect(page.locator('#copy')).to_be_disabled();expect(page.locator('#download')).to_be_disabled();expect(page.locator('#status')).to_have_text('Ready')
    assert page.locator('.intro,.top,.toolbar').count()==0
    assert page.locator('.statusbar').count()==1 and page.locator('.pane-header').count()==2
    assert page.locator('.source-pane .pane-header strong').inner_text()=='Original text'
    assert page.locator('#source-gutter pre').inner_text()=='1'
    assert page.locator('#read').get_attribute('aria-pressed')=='true'
    assert page.evaluate('document.documentElement.scrollHeight <= innerHeight + 1')
    assert page.locator('.source-pane .pane-header').bounding_box()['y']==page.locator('.result-pane .pane-header').bounding_box()['y']
    page.screenshot(path=str(qa/f'{engine}-empty-desktop.png'))
    page.locator('#theme').select_option('dark');page.screenshot(path=str(qa/f'{engine}-dark-empty-desktop.png'))
    page.locator('#theme').select_option('system')
    menu_click('example');expect(page.locator('#valid')).to_have_text('Valid JSON');expect(page.locator('#copy')).to_be_enabled();assert page.locator('.tab-name').count()==1

    assert page.locator('#result').inner_text().count('"label"')==2
    assert '900719925474099312345' in page.locator('#result').inner_text()
    page.screenshot(path=str(qa/f'{engine}-desktop.png'))
    initial=len(requests)
    # Check read mode and folds, preserving raw source and full export.
    original=page.locator('#source').input_value();page.locator('#read').click();expect(page.locator('#read')).to_have_attribute('aria-pressed','true')
    page.locator('.string-more').last.click();assert 'Read mode displays string content' in page.locator('#result').inner_text()
    assert page.locator('#source').input_value()==original
    menu_click('fold');assert page.locator('#result .node-toggle').first.get_attribute('aria-expanded')=='false'
    menu_click('expand');assert page.locator('#result .node-toggle').first.get_attribute('aria-expanded')=='true'
    # Lossless formatting and export; duplicate and precision tokens unchanged.
    exact='{"a":900719925474099312345678,"a":-0,"b":1.2300E+99,"escaped":"a\\u0062\\/","unsafe":"<img src=x onerror=alert(1)>"}'
    page.locator('#source').fill(exact);expect(page.locator('#valid')).to_have_text('Valid JSON')
    assert page.locator('#result img').count()==0
    menu_click('format');pretty=page.locator('#source').input_value();assert pretty.count('"a"')==2 and '1.2300E+99' in pretty and 'a\\u0062\\/' in pretty
    menu_click('minify');assert page.locator('#source').input_value()==exact
    page.keyboard.press('Meta+Shift+F');assert '\n' in page.locator('#source').input_value()
    page.keyboard.press('Meta+Shift+M');assert page.locator('#source').input_value()==exact
    with page.expect_download() as event:page.locator('#download').click()
    dl=event.value;out=Path(dl.path()).read_text();assert out.count('"a"')==2 and '900719925474099312345678' in out and 'a\\u0062\\/' in out
    if engine=='chromium':
        page.locator('#copy').click();expect(page.locator('#status')).to_have_text('Copied full result');assert '900719925474099312345678' in page.evaluate('navigator.clipboard.readText()')
    # Find and syntax error location.
    menu_click('find-toggle');expect(page.locator('#searchbar')).to_be_visible();page.locator('#search').fill('"a"');page.locator('#previous').click();assert page.locator('#source').evaluate('(e)=>e.selectionStart')==exact.find('"a"',4)
    page.locator('#next').click();assert page.locator('#source').evaluate('(e)=>e.selectionStart')==1;page.locator('#find-close').click();expect(page.locator('#searchbar')).to_be_hidden()
    page.locator('#source').fill('{\n  "x": [1,]\n}');expect(page.locator('#valid')).to_have_text('Invalid');page.locator('#locate').click();assert page.locator('#source').evaluate('(e)=>e.selectionStart')==12;assert not page.locator('#format').is_enabled()
    # File import is local with a separate tab; JSONL exports one record per line.
    linefile=qa/'synthetic-private-name.jsonl';linefile.write_text('{"a":1e+5,"a":-0}\n{"b":"你好"}\n')
    page.locator('#file').set_input_files(str(linefile));expect(page.locator('#valid')).to_have_text('Valid JSONL');assert page.locator('.tab-name').count()==2
    with page.expect_download() as event:page.locator('#download').click()
    assert Path(event.value.path()).read_text()=='{"a":1e+5,"a":-0}\n{"b":"你好"}'
    with page.expect_download() as event:menu_click('save')
    assert Path(event.value.path()).read_text()==linefile.read_text()
    page.locator('#tabs .tab-name').first.click();expect(page.locator('#valid')).to_have_text('Invalid')
    page.locator('#tabs .tab-name').last.click();expect(page.locator('#valid')).to_have_text('Valid JSONL')
    page.locator('#new').click();expect(page.locator('#valid')).to_have_text('');assert page.locator('#source').input_value()==''
    # Paged preview only; the actual export must include records beyond the page.
    large='['+','.join(str(i) for i in range(300))+']'
    page.locator('#source').fill(large);expect(page.locator('#valid')).to_have_text('Valid JSON')
    assert page.locator('#result .load-more').count()==1
    page.locator('#result .load-more').first.click();assert page.locator('#result').inner_text().find('239')>=0
    with page.expect_download() as event:page.locator('#download').click()
    import json
    assert json.loads(Path(event.value.path()).read_text())==list(range(300))
    page.locator('#source').fill('{"content":"IN_MEMORY_ONLY_MARKER"}');expect(page.locator('#valid')).to_have_text('Valid JSON')
    page.locator('#theme').select_option('dark');menu_click('lang');expect(page.locator('.source-pane .pane-header strong')).to_have_text('原始文本');assert page.locator('#source').input_value()=='{"content":"IN_MEMORY_ONLY_MARKER"}'
    page.screenshot(path=str(qa/f'{engine}-zh-dark.png'))
    storage=page.evaluate('Object.fromEntries(Object.entries(localStorage))');assert set(storage)<= {'jsonstudio-web-lang','jsonstudio-web-theme'};assert 'IN_MEMORY_ONLY_MARKER' not in str(storage) and 'synthetic-private-name' not in str(storage)
    assert page.evaluate('sessionStorage.length')==0
    assert len(requests)==initial,requests
    assert all(r.startswith(url) for r in requests),requests
    assert not errors,errors
    page.set_viewport_size({'width':390,'height':844});page.screenshot(path=str(qa/f'{engine}-mobile.png'),full_page=True)
    assert page.evaluate('document.documentElement.scrollWidth<=innerWidth')
    # Real reload: file names and source are not persisted, preferences survive.
    page.on('dialog',lambda dialog:dialog.accept());page.reload();expect(page.locator('#source')).to_have_value('');expect(page.locator('#result')).to_have_text('');expect(page.locator('#searchbar')).to_be_hidden();assert page.locator('.tab-name').count()==1;page.screenshot(path=str(qa/f'{engine}-empty-mobile.png'),full_page=True)
    assert not errors,errors;ctx.close();browser.close()
server.shutdown();print(f'{engine}: desktop/mobile static path, lossless editing, read/fold, search/error navigation, file import, exports, memory privacy and no network requests passed')

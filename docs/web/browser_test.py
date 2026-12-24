#!/usr/bin/env python3
"""Static GitHub-project-path E2E; only uses synthetic local documents."""
from pathlib import Path
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
import threading, os, sys, time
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
if engine not in ('chromium','webkit'): raise ValueError('ENGINE must be chromium or webkit')
live=os.environ.get('JSON_STUDIO_LIVE')=='1'
server=None
if live:
    url='https://yuchengpersonal.github.io/json-studio/'
else:
    server=ThreadingHTTPServer(('127.0.0.1',0),Static)
    threading.Thread(target=server.serve_forever,daemon=True).start()
    url=f'http://127.0.0.1:{server.server_port}/json-studio/'
qa=ROOT/'build'/'web-qa'
if live:qa=qa/'live'
qa.mkdir(parents=True,exist_ok=True)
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
    # The reported issue: chevron and plus must share the exact visual center,
    # dimensions, hit area and top edge across viewport sizes and engines.
    def assert_toolbar():
        a=page.locator('#new').bounding_box();b=page.locator('.command-menu summary').bounding_box()
        assert abs(a['y']-b['y'])<0.5 and abs(a['height']-b['height'])<0.5 and abs(a['width']-b['width'])<0.5,(a,b)
        for control in ['#new','.command-menu summary']:
            box=page.locator(control).bounding_box();icon=page.locator(control+' svg').bounding_box()
            assert abs((box['x']+box['width']/2)-(icon['x']+icon['width']/2))<0.5
            assert abs((box['y']+box['height']/2)-(icon['y']+icon['height']/2))<0.5
            path=page.locator(control+' svg path').evaluate('(p)=>{const r=p.getBBox();return [r.x+r.width/2,r.y+r.height/2]}');assert path==[10,10],path
        page.locator('.command-menu summary').click()
        panel=page.locator('.menu-panel').bounding_box(); viewport=page.viewport_size
        assert panel['x']>=0 and panel['y']>=b['y']+b['height'] and panel['x']+panel['width']<=viewport['width']+1 and panel['y']+panel['height']<=viewport['height']+1,panel
        page.keyboard.press('Escape');expect(page.locator('.menu-panel')).to_be_hidden()
        assert page.locator('.command-menu summary').evaluate('(e)=>document.activeElement===e')
    for size in [{'width':2048,'height':1114},{'width':1280,'height':900},{'width':820,'height':260},{'width':390,'height':844},{'width':280,'height':420}]:
        page.set_viewport_size(size);assert_toolbar();assert page.evaluate('document.documentElement.scrollWidth <= innerWidth')
    page.set_viewport_size({'width':1280,'height':900})
    page.screenshot(path=str(qa/f'{engine}-empty-desktop.png'))
    page.locator('#theme').select_option('dark');page.screenshot(path=str(qa/f'{engine}-dark-empty-desktop.png'))
    page.locator('.command-menu summary').click();page.screenshot(path=str(qa/f'{engine}-dark-open-menu.png'));page.keyboard.press('Escape')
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
    # Copy/export must not reset manually expanded text or tree state.
    if engine=='chromium':
        page.locator('#copy').click();expect(page.locator('#status')).to_have_text('Copied full result')
        assert page.locator('.string-more').last.get_attribute('aria-expanded')=='true'
    with page.expect_download() as event:page.locator('#download').click()
    assert page.locator('.string-more').last.get_attribute('aria-expanded')=='true'
    # Individual tree toggles remain usable with keyboard and raw JSON view.
    root_toggle=page.locator('#result .node-toggle').first;root_toggle.click();assert root_toggle.get_attribute('aria-expanded')=='false'
    root_toggle.press('Space');assert root_toggle.get_attribute('aria-expanded')=='true'
    page.locator('#pretty').click();expect(page.locator('#pretty')).to_have_attribute('aria-pressed','true')
    assert page.locator('#source').input_value()==original and '900719925474099312345' in page.locator('#result').inner_text()
    page.locator('#read').click()
    menu_click('fold');assert page.locator('#result .node-toggle').first.get_attribute('aria-expanded')=='false'
    menu_click('expand');assert page.locator('#result .node-toggle').first.get_attribute('aria-expanded')=='true'
    # Closing tokens belong to the container's own depth, not its child depth.
    # Measure rendered glyph positions (not just indentation CSS or DOM text).
    def assert_brackets(expected=None):
        pairs=page.locator('#result').evaluate("""root=>Array.from(root.querySelectorAll('.result-node')).flatMap(node=>{
            const header=node.firstElementChild;
            const toggle=header.querySelector('.node-toggle[aria-expanded="true"]');
            if(!toggle || !header.getClientRects().length)return [];
            const tail=Array.from(node.querySelectorAll('.node-line')).filter(row=>row.getClientRects().length).pop();
            const first=header.querySelector('.node-content').firstElementChild;
            const last=tail.lastElementChild;
            const x=el=>{const r=document.createRange();r.selectNodeContents(el);return r.getClientRects()[0].x};
            return [{start:x(first),end:x(last),opening:header.querySelector('.node-content').textContent,closing:last.textContent}];
        })""")
        if expected is not None:assert len(pairs)==expected,pairs
        assert pairs
        for pair in pairs:
            assert pair['closing'][0]==('}' if pair['opening'].endswith('{') else ']'),pair
            assert abs(pair['start']-pair['end'])<0.5,pair
    fixture='{"id":"resp_01","choices":[{"message":{"role":"assistant","content":"Hello"}},[],{}],"usage":{"total_tokens":114}}'
    page.locator('#source').fill(fixture);expect(page.locator('#valid')).to_have_text('Valid JSON')
    for size in [{'width':2048,'height':1114},{'width':390,'height':844}]:
        page.set_viewport_size(size)
        for indent in ['2','4']:
            page.locator('.command-menu summary').click();page.locator('#indent').select_option(indent);page.keyboard.press('Escape')
            for mode in ['pretty','read']:
                page.locator('#'+mode).click();menu_click('expand');assert_brackets(5)
                # Collapse only the choices branch and then expand again.
                toggle=page.locator('.node-line').filter(has_text='"choices"').locator('.node-toggle')
                toggle.click();assert_brackets(2)
                toggle.click();assert_brackets(5)
                menu_click('fold');assert page.locator('#result .node-line:visible').count()==1
                menu_click('expand');assert_brackets(5)
    page.set_viewport_size({'width':2048,'height':1114});page.locator('#theme').select_option('dark');page.locator('#pretty').click()
    page.locator('.command-menu summary').click();page.locator('#indent').select_option('2');page.keyboard.press('Escape')
    page.screenshot(path=str(qa/f'{engine}-aligned-brackets.png'))
    page.set_viewport_size({'width':1280,'height':900});page.locator('#theme').select_option('system');page.locator('#read').click()
    page.locator('#source').fill('{"a":[1,2]}\n[{"b":true}]');expect(page.locator('#valid')).to_have_text('Valid JSONL');menu_click('expand');assert_brackets(4)
    page.locator('#source').fill(original);expect(page.locator('#valid')).to_have_text('Valid JSON')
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
    # Native-compatible bytes: no replacement characters, no silent BOM/CRLF loss.
    bom=qa/'synthetic-bom.json';bom_bytes=b'\xef\xbb\xbf{\r\n  "n": 900719925474099312345, "n": -0\r\n}\r\n';bom.write_bytes(bom_bytes)
    malformed=qa/'synthetic-invalid-utf8.json';malformed.write_bytes(b'{"s":"\xff"}')
    page.locator('#file').set_input_files(str(bom));expect(page.locator('#valid')).to_have_text('Valid JSON')
    with page.expect_download() as event:menu_click('save')
    assert Path(event.value.path()).read_bytes()==bom_bytes
    with page.expect_download() as event:page.locator('#download').click()
    formatted=Path(event.value.path()).read_bytes();assert not formatted.startswith(b'\xef\xbb\xbf') and b'\r' not in formatted and b'900719925474099312345' in formatted
    source_before=page.locator('#source').input_value();tab_count=page.locator('.tab-name').count()
    page.locator('#file').set_input_files(str(malformed));expect(page.locator('#status')).to_contain_text('not valid UTF-8')
    assert page.locator('#source').input_value()==source_before and page.locator('.tab-name').count()==tab_count
    # Ordinary edits keep a uniform imported CRLF convention.
    page.locator('#source').fill(source_before.replace('-0','-1'));expect(page.locator('#valid')).to_have_text('Valid JSON')
    with page.expect_download() as event:menu_click('save')
    assert Path(event.value.path()).read_bytes()==bom_bytes.replace(b'-0',b'-1')
    assert bom.read_bytes()==bom_bytes and malformed.read_bytes()==b'{"s":"\xff"}'
    # A find hit below the viewport is revealed; switching tabs restores the scroll and caret.
    page.locator('#new').click(); multiline='[\n'+',\n'.join('"row-%04d"'%i for i in range(250))+'\n]'
    page.locator('#source').fill(multiline);expect(page.locator('#valid')).to_have_text('Valid JSON')
    menu_click('find-toggle');page.locator('#search').fill('row-0220');page.locator('#next').click()
    selected=page.locator('#source').evaluate('(e)=>({start:e.selectionStart,top:e.scrollTop})')
    assert selected['start']==multiline.index('row-0220') and selected['top']>3000,selected
    old=page.locator('.tab.selected .tab-name').inner_text();page.locator('#new').click();assert page.locator('#source').input_value()==''
    page.locator('.tab-name').filter(has_text=old).click()
    restored=page.locator('#source').evaluate('(e)=>({start:e.selectionStart,top:e.scrollTop})')
    assert restored['start']==selected['start'] and abs(restored['top']-selected['top'])<5,(restored,selected)
    page.locator('#find-close').click();page.locator('#new').click()
    # Drop outside the source editor must not navigate away from the workspace.
    page.evaluate('''()=>{const data=new DataTransfer();data.items.add(new File(['{"drop":true}'],'drop-fixture.json',{type:'application/json'}));document.querySelector('#result').dispatchEvent(new DragEvent('drop',{dataTransfer:data,bubbles:true,cancelable:true}))}''')
    expect(page.locator('#source')).to_have_value('{"drop":true}');expect(page.locator('#valid')).to_have_text('Valid JSON')
    assert page.url==url
    # Empty named files are valid raw documents and can be saved unchanged.
    emptyfile=qa/'empty-fixture.json';emptyfile.write_bytes(b'')
    page.locator('#file').set_input_files(str(emptyfile));expect(page.locator('.tab.selected .tab-name')).to_have_text('empty-fixture.json')
    with page.expect_download() as event:menu_click('save')
    assert Path(event.value.path()).read_bytes()==b''
    page.locator('#new').click()
    # A delayed clipboard result cannot enter a different tab.
    if engine=='chromium':
        page.evaluate('''()=>{window.delayedPaste=null;Object.defineProperty(navigator.clipboard,'readText',{configurable:true,value:()=>new Promise(resolve=>window.delayedPaste=resolve)})}''')
        page.locator('#paste').click();page.locator('#new').click();page.evaluate("window.delayedPaste('{\"paste\":true}')")
        expect(page.locator('#status')).to_contain_text('document changed');expect(page.locator('#source')).to_have_value('')
        page.evaluate("delete navigator.clipboard.readText")
        await_clip='{"paste":true}';page.evaluate('(s)=>navigator.clipboard.writeText(s)',await_clip);page.locator('#paste').click()
        expect(page.locator('#source')).to_have_value(await_clip);expect(page.locator('#valid')).to_have_text('Valid JSON')
        page.locator('#new').click()
    # Paged preview only; the actual export must include records beyond the page.
    large='['+','.join(str(i) for i in range(300))+']'
    page.locator('#source').fill(large);expect(page.locator('#valid')).to_have_text('Valid JSON')
    assert page.locator('#result .load-more').count()==1
    assert_brackets(1)
    page.locator('#result .load-more').first.click();assert page.locator('#result').inner_text().find('239')>=0;assert_brackets(1)
    with page.expect_download() as event:page.locator('#download').click()
    import json
    assert json.loads(Path(event.value.path()).read_text())==list(range(300))
    page.evaluate('''()=>{const s=document.querySelector('#source');s.value='{"replacement":1}';s.dispatchEvent(new Event('input',{bubbles:true}));document.querySelector('#result .load-more').click()}''')
    expect(page.locator('#result')).to_contain_text('replacement');expect(page.locator('#valid')).to_have_text('Valid JSON')
    # Large data stays paged but copies/export preserve every exact numeric token.
    many='\n'.join('{"index":%d,"n":900719925474099312345678}'%i for i in range(10000))
    manyfile=qa/'synthetic-large.jsonl';manyfile.write_text(many);started=time.monotonic();page.locator('#file').set_input_files(str(manyfile));expect(page.locator('#valid')).to_have_text('Valid JSONL',timeout=15000);print(f'{engine}: 10k JSONL import and preview {time.monotonic()-started:.2f}s',flush=True)
    assert page.locator('#result .record-label').count()==80
    assert page.locator('#result .note').count()==1
    with page.expect_download() as event:page.locator('#download').click()
    assert Path(event.value.path()).read_text()==many
    # Dirty-tab close requires confirmation; cancel leaves the document and data intact.
    page.locator('#source').press('End');page.locator('#source').press('Space');expect(page.locator('#valid')).to_have_text('Valid JSONL');dirty_text=page.locator('#source').input_value();assert dirty_text!=many
    active_name=page.locator('.tab.selected .tab-name').inner_text()
    page.once('dialog',lambda d:d.dismiss());page.locator('.tab.selected .tab-close').click()
    assert page.locator('.tab.selected .tab-name').inner_text()==active_name and page.locator('#source').input_value()==dirty_text
    page.once('dialog',lambda d:d.accept());page.locator('.tab.selected .tab-close').click()
    assert page.locator('.tab.selected .tab-name').inner_text()!=active_name
    page.locator('#new').click()
    page.locator('#source').fill('{"content":"IN_MEMORY_ONLY_MARKER"}');expect(page.locator('#valid')).to_have_text('Valid JSON')
    page.locator('#theme').select_option('dark');menu_click('lang');expect(page.locator('.source-pane .pane-header strong')).to_have_text('原始文本');assert page.locator('#source').input_value()=='{"content":"IN_MEMORY_ONLY_MARKER"}'
    page.screenshot(path=str(qa/f'{engine}-zh-dark.png'))
    # Screenshot and alignment at the owner's exact desktop frame in Chinese.
    page.set_viewport_size({'width':2048,'height':1114});assert_toolbar();page.set_viewport_size({'width':1280,'height':900})
    storage=page.evaluate('Object.fromEntries(Object.entries(localStorage))');assert set(storage)<= {'jsonstudio-web-lang','jsonstudio-web-theme'};assert 'IN_MEMORY_ONLY_MARKER' not in str(storage) and 'synthetic-private-name' not in str(storage)
    assert page.evaluate('sessionStorage.length')==0
    assert len(requests)==initial,requests
    assert all(r.startswith(url) for r in requests),requests
    assert not errors,errors
    page.set_viewport_size({'width':390,'height':844});assert_toolbar();page.screenshot(path=str(qa/f'{engine}-mobile.png'),full_page=True)
    assert page.evaluate('document.documentElement.scrollWidth<=innerWidth')
    # Real reload: file names and source are not persisted, preferences survive.
    page.on('dialog',lambda dialog:dialog.accept());page.reload();expect(page.locator('#source')).to_have_value('');expect(page.locator('#result')).to_have_text('');expect(page.locator('#searchbar')).to_be_hidden();assert page.locator('.tab-name').count()==1;page.screenshot(path=str(qa/f'{engine}-empty-mobile.png'),full_page=True)
    page.set_viewport_size({'width':2048,'height':1114});page.mouse.move(300,300);page.screenshot(path=str(qa/f'{engine}-zh-dark-2048.png'))
    assert not errors,errors;ctx.close()
    # Native-handle integration: browser UI itself cannot be automated in a
    # headless process. Supply File handles through the real picker entry point.
    picker=browser.new_context(viewport={'width':1280,'height':900},locale='en-US')
    picker.add_init_script('''window.pickerCalls=[];window.pickerResult="success";
      Object.defineProperty(window,"showOpenFilePicker",{configurable:true,value:async options=>{
        pickerCalls.push(options);
        if(pickerResult==="cancel")throw new DOMException("Canceled","AbortError");
        if(pickerResult==="denied")throw new DOMException("Denied","NotAllowedError");
        return [{getFile:async()=>new File(['{"native":true,"n":900719925474099312345}'],'native.json',{type:'application/json'})},
                {getFile:async()=>new File(['{"second":true}'],'second.json',{type:'application/json'})}];
      }});''')
    picker.route('**/*',lambda route:route.continue_() if route.request.url.startswith(url) and route.request.method=='GET' else route.abort())
    pg=picker.new_page();picker_errors=[];picker_requests=[];pg.on('pageerror',lambda e:picker_errors.append(str(e)));pg.on('request',lambda r:picker_requests.append(r.url))
    pg.goto(url,wait_until='networkidle');initial_picker_requests=len(picker_requests)
    pg.locator('#open').click();expect(pg.locator('#source')).to_have_value('{"second":true}');assert pg.locator('.tab-name').count()==2
    options=pg.evaluate('pickerCalls[0]');assert options['multiple'] is True and 'mode' not in options
    pg.evaluate("pickerResult='cancel'");pg.locator('#open').click();expect(pg.locator('#open')).to_be_enabled();assert pg.locator('.tab-name').count()==2
    pg.evaluate("pickerResult='denied'");pg.locator('#open').click();expect(pg.locator('#status')).to_contain_text('System picker unavailable');assert pg.locator('.tab-name').count()==2
    # Explicit fallback is reachable without adding a permanent toolbar item.
    pg.locator('.command-menu summary').click();expect(pg.locator('#open-compat')).to_be_visible()
    with pg.expect_file_chooser() as chooser:pg.locator('#open-compat').click()
    expect(pg.locator('#status')).to_contain_text('Local only')
    chooser.value.set_files({'name':'compat.json','mimeType':'application/json','buffer':b'{"compatible":true}'})
    expect(pg.locator('#source')).to_have_value('{"compatible":true}');assert len(picker_requests)==initial_picker_requests and not picker_errors
    picker.close()
    # Unsupported browsers take the old picker in one click (no new modal).
    compat=browser.new_context(locale='en-US')
    compat.add_init_script('Object.defineProperty(window,"showOpenFilePicker",{configurable:true,value:undefined})')
    pg=compat.new_page();pg.goto(url)
    with pg.expect_file_chooser() as chooser:pg.locator('#open').click()
    expect(pg.locator('#status')).to_contain_text('Local only')
    chooser.value.set_files({'name':'fallback.json','mimeType':'application/json','buffer':b'{"fallback":true}'})
    expect(pg.locator('#valid')).to_have_text('Valid JSON');expect(pg.locator('#source')).to_have_value('{"fallback":true}')
    pg.locator('.command-menu summary').click();expect(pg.locator('#open-compat')).to_be_hidden()
    compat.close();browser.close();print(f'{engine}: native read-only file handles, cancel/denial, and actual compatibility selection PASS',flush=True)
if server:server.shutdown()
print(f'{engine}: desktop/mobile static path, lossless editing, read/fold, search/error navigation, file import, exports, memory privacy and no network requests passed')

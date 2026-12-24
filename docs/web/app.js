/* JSON Studio Web — all user document content stays in memory on this page. */
(function(){'use strict';
const C=window.JSONStudioCore,$=id=>document.getElementById(id),source=$('source'),result=$('result');
const words={en:{open:'Open file',openCompat:'Compatible file picker',localPicker:'Local only; the browser may say “Upload”.',pickerFailed:'System picker unavailable. Use Compatible file picker.',example:'Example',format:'Format',minify:'Minify',clear:'Clear',download:'Export',source:'Original text',paste:'Paste',save:'Save source',drop:'Drop JSON / JSONL here',copy:'Copy JSON',json:'JSON',read:'Read',fold:'Collapse all',expand:'Expand all',find:'Find',locate:'Go to error',valid:'Valid',invalid:'Invalid',error:'Invalid JSON',matches:'matches',untitled:'Untitled',copied:'Copied full result',copyFail:'Clipboard unavailable. Use Export instead.',pasteFail:'Paste into the source editor with Ctrl/Cmd+V.',downloaded:'Download prepared',cleared:'Source cleared',formatDone:'Whitespace formatted; values and escapes preserved.',minified:'Minified; values and escapes preserved.',jsonlFormat:'JSONL keeps one compact record per line.',record:'Record',item:'items',showMore:'Show more',showLess:'Show less',previewLimit:'Large result: collapsed sections and paged children keep the preview responsive. Export includes the complete document.',loadMore:'Show more items',noMatches:'No matches',closeConfirm:'Close this unsaved document?',clearConfirm:'Clear the source text?',fileFail:'Could not open the file.',invalidUtf8:'File is not valid UTF-8.',pasteChanged:'The document changed while accessing the clipboard. Paste again.',tooLarge:'File exceeds 20 MiB.',sourcePlaceholder:'Paste JSON / JSONL, or drop a file',findPlaceholder:'Find in source…',spaces:'spaces',theme:'Theme',newDoc:'New document',previous:'Previous match',next:'Next match',parseMode:'Parse mode',indentation:'Indentation',closeSearch:'Close search',sourceLabel:'JSON source',documents:'Documents',view:'View',close:'Close tab',dirty:'Unsaved changes'},zh:{open:'打开文件',openCompat:'兼容方式打开',localPicker:'“上传”仅为浏览器提示，文件仍在本地。',pickerFailed:'系统选择失败，可使用兼容方式打开。',example:'示例',format:'格式化',minify:'压缩',clear:'清空',download:'导出',source:'原始文本',paste:'粘贴',save:'保存原文',drop:'将 JSON / JSONL 文件拖到这里',copy:'复制 JSON',json:'JSON',read:'阅读',fold:'全部折叠',expand:'全部展开',find:'查找',locate:'定位错误',valid:'有效',invalid:'无效',error:'JSON 语法无效',matches:'处匹配',untitled:'未命名',copied:'已复制完整结果',copyFail:'剪贴板不可用，请使用导出。',pasteFail:'请在原文编辑区按 Ctrl/Cmd+V 粘贴。',downloaded:'已准备下载',cleared:'已清空原文',formatDone:'格式化完成，保留值与转义写法。',minified:'压缩完成，保留值与转义写法。',jsonlFormat:'JSONL 每行保留一条紧凑记录。',record:'记录',item:'项',showMore:'展开全文',showLess:'折叠文本',previewLimit:'文档较大，预览折叠部分结构并分段加载。导出始终包含完整文档。',loadMore:'加载更多',noMatches:'没有匹配结果',closeConfirm:'关闭此尚未保存的文档？',clearConfirm:'确定清空原文？',fileFail:'无法打开文件。',invalidUtf8:'文件不是有效的 UTF-8 编码。',pasteChanged:'读取剪贴板期间文档已改变，请重新粘贴。',tooLarge:'文件超过 20 MiB。',sourcePlaceholder:'粘贴 JSON / JSONL，或拖入文件',findPlaceholder:'在原文中查找…',spaces:'空格',theme:'主题',newDoc:'新建文档',previous:'上一个匹配',next:'下一个匹配',parseMode:'解析模式',indentation:'缩进',closeSearch:'关闭查找',sourceLabel:'JSON 原文',documents:'文档',view:'视图',close:'关闭标签',dirty:'尚未保存'}};
const sample=`{
  "project": "Atlas Notes",
  "status": "ready",
  "revision": 900719925474099312345,
  "measurement": 1.2300e-7,
  "tags": ["local", "offline", "demo"],
  "metadata": {
    "language": "中文 / English",
    "enabled": true,
    "updated": null
  },
  "description": "# Welcome to JSON Studio\\n\\nThis synthetic sample contains multiline text, Unicode and long numbers.\\n\\nRead mode displays string content without changing its original escapes. Format and minify retain exact numeric spelling and object key order.",
  "label": "first occurrence",
  "label": "second occurrence"
}`;
function setting(key,def){try{return localStorage.getItem('jsonstudio-web-'+key)||def}catch(_){return def}}function pref(key,value){try{localStorage.setItem('jsonstudio-web-'+key,value)}catch(_){}}
let lang=setting('lang',navigator.language.toLowerCase().startsWith('zh')?'zh':'en');if(!words[lang])lang='en';let theme=setting('theme','system');if(!['system','light','dark'].includes(theme))theme='system';let docs=[],active=null,serial=0,view='read',foldMode='default',analysis=null,parseError=null,timer=null,renderBudget=0,searchToken='',searchResults=[],matchIndex=-1,renderEpoch=0;
const t=key=>words[lang][key]||words.en[key]||key;
function el(tag,cls,text){const n=document.createElement(tag);if(cls)n.className=cls;if(text!=null)n.textContent=text;return n}
function status(msg){$('status').title=msg||'';$('status').textContent=msg||(!current()?.text?(lang==='zh'?'就绪':'Ready'):'')}
function current(){return docs.find(d=>d.id===active)}
function newlineStyle(text){return text.includes('\r\n')&&!text.replace(/\r\n/g,'').match(/[\r\n]/)?'\r\n':text.includes('\r')&&!text.includes('\n')?'\r':'\n'}
function make(text='',name='',mode='auto',dirty=false){return {id:++serial,text,newline:newlineStyle(text),named:!!name,name:name||`${t('untitled')}${serial===1?'':`-${serial}`}`,mode,dirty,selection:[0,0],scroll:[0,0]}}
function add(text='',name='',mode='auto',dirty=false){const doc=make(text,name,mode,dirty);docs.push(doc);select(doc.id);return doc}
function select(id){if(active===id)return;const focusEditor=active!==null&&!!document.activeElement?.closest('.tabbar,.source-area');if(active!==null){const old=current();if(old){old.selection=[source.selectionStart,source.selectionEnd];old.scroll=[source.scrollLeft,source.scrollTop]}};active=id;const d=current();source.value=d.text;$('mode').value=d.mode==='auto'?'auto':d.mode.toUpperCase();foldMode='default';renderTabs();if(focusEditor)source.focus({preventScroll:true});source.setSelectionRange(...d.selection);source.scrollLeft=d.scroll[0];source.scrollTop=d.scroll[1];status('');update();}
function renderTabs(){const host=$('tabs');host.replaceChildren();for(const d of docs){const container=el('div','tab'+(active===d.id?' selected':''));const button=el('button','tab-name',d.name+(d.dirty?' •':''));button.setAttribute('role','tab');button.setAttribute('aria-selected',String(d.id===active));button.title=d.name+(d.dirty?' — '+t('dirty'):'');button.addEventListener('click',()=>select(d.id));const close=el('button','tab-close','×');close.setAttribute('aria-label',`${t('close')} ${d.name}`);close.addEventListener('click',()=>{if(d.dirty&&!confirm(t('closeConfirm')))return;const index=docs.indexOf(d);docs.splice(index,1);if(!docs.length){active=null;add();return}if(active===d.id){active=null;select(docs[Math.max(0,index-1)].id)}else renderTabs()});container.append(button,close);host.append(container)}const selected=host.querySelector('.selected');if(selected){const tab=selected.getBoundingClientRect(),bar=host.getBoundingClientRect();if(tab.left<bar.left)host.scrollLeft+=tab.left-bar.left;else if(tab.right>bar.right)host.scrollLeft+=tab.right-bar.right}}
function setText(value,dirty=true){const d=current();d.text=value;d.newline=newlineStyle(value);d.dirty=dirty;source.value=value;renderTabs();update()}
function formatNumber(n){return n.toLocaleString(lang==='zh'?'zh-CN':'en-US')}
function update(){clearTimeout(timer);timer=null;result.dataset.indent=$('indent').value;const d=current();if(!d)return;analysis=null;parseError=null;const mode=d.mode;updateGutter();updateCursor();
if(d.text.trim()){try{analysis=C.parse(d.text,mode)}catch(err){parseError=err}}renderResult();updateSearch(true);if(!d.text)status('');else if($('status').textContent==='Ready'||$('status').textContent==='就绪')status('');}
let gutterValue=null,gutterCount=1;
function updateGutter(){const value=source.value;if(value!==gutterValue){gutterValue=value;gutterCount=1;for(let i=0;i<value.length;i++)if(value.charCodeAt(i)===10)gutterCount++}const lh=parseFloat(getComputedStyle(source).lineHeight)||21;const first=Math.floor(source.scrollTop/lh);const count=Math.ceil(source.clientHeight/lh)+2;const text=[];for(let i=first+1;i<=Math.min(gutterCount,first+count);i++)text.push(i);const pre=$('source-gutter').firstElementChild;pre.textContent=text.join('\n');pre.style.transform='translateY(-'+(source.scrollTop%lh)+'px)'}
function updateCursor(){const offset=source.selectionStart;const before=source.value.slice(0,offset);let lines=1;for(let i=0;i<before.length;i++)if(before.charCodeAt(i)===10)lines++;$('cursor-info').textContent=lines+':'+(offset-before.lastIndexOf('\n'))}
source.addEventListener('scroll',updateGutter);source.addEventListener('select',updateCursor);source.addEventListener('keyup',updateCursor);source.addEventListener('click',updateCursor);window.addEventListener('resize',updateGutter);
function schedule(){const d=current();d.text=d.newline==='\n'?source.value:source.value.replace(/\n/g,d.newline);updateGutter();updateCursor();if(!d.dirty){d.dirty=true;renderTabs()}status('');clearTimeout(timer);renderEpoch++;analysis=null;parseError=null;syncControls();timer=setTimeout(update,180)}
function syncControls(){const valid=$('valid');valid.className='pane-badge'+(analysis?' ok':parseError?' error':'');valid.textContent=analysis?`${t('valid')} ${analysis.mode.toUpperCase()}`:parseError?t('invalid'):'';valid.hidden=!analysis&&!parseError;for(const id of ['format','minify','copy','download','fold','expand'])$(id).disabled=!analysis;$('save').disabled=!(current()?.text||current()?.named||current()?.dirty);$('clear').disabled=!current()?.text;$('read').disabled=!analysis;$('pretty').disabled=!analysis;$('locate').hidden=!parseError;$('result-info').textContent=analysis?`${formatNumber(analysis.nodes)} ${lang==='zh'?'节点':'nodes'}${analysis.mode==='jsonl'?` · ${formatNumber(analysis.records.length)} ${t('record')}`:''}`:parseError?`${lang==='zh'?'第':'Line '}${parseError.line}${lang==='zh'?' 行，第':', col '}${parseError.column}${lang==='zh'?' 列':''}`:''}
function span(text,cls=''){return el('span',cls,text)}
function renderNode(n,prefix='',comma=false,depth=0,epoch=renderEpoch){const outer=el('div','result-node'),line=el('div','node-line'),content=el('span','node-content');outer.append(line);renderBudget--;
  const structure=n.kind==='object'||n.kind==='array',object=n.kind==='object',opening=object?'{':'[',closing=object?'}':']';
  const addPrefix=()=>{if(prefix){const key=span(prefix,'key');content.append(key,span(': '))}};
  if(structure&&n.children.length){const toggle=el('button','node-toggle');const children=el('div','node-children');outer.append(children);line.append(toggle,content);let expanded=false,loaded=0,more=null;
    const drawHeader=()=>{content.replaceChildren();addPrefix();content.append(span(opening));if(!expanded)content.append(span(` … ${n.children.length} ${t('item')} `,'preview'),span(closing),span(comma?',':''));toggle.textContent=expanded?'▾':'▸';toggle.setAttribute('aria-expanded',String(expanded));toggle.setAttribute('aria-label',expanded?(lang==='zh'?'折叠结构':'Collapse structure'):(lang==='zh'?'展开结构':'Expand structure'));};
    // The closing line has the same depth as its header, never the child container.
    const tail=el('div','node-line');tail.append(el('span','node-spacer'),span(closing+(comma?',':''),'node-content'));outer.append(tail);
    function appendBatch(manual=false){if(epoch!==renderEpoch)return;if(more){more.remove();more=null}const end=Math.min(n.children.length,loaded+120);while(loaded<end&&(manual||renderBudget>0)){const item=n.children[loaded],index=loaded++;children.append(renderNode(object?item.value:item,object?item.key.raw:'',index<n.children.length-1,depth+1,epoch));}
      if(loaded<n.children.length){more=el('button','load-more',`${t('loadMore')} (${n.children.length-loaded})`);more.addEventListener('click',()=>appendBatch(true));children.append(more)}}
    function setExpanded(on,manual=false){expanded=on;children.hidden=tail.hidden=!on;if(on&&loaded===0)appendBatch(manual);drawHeader()}
    toggle.addEventListener('click',()=>setExpanded(!expanded,true));const initialize=foldMode!=='collapsed'&&renderBudget>0&&(foldMode==='expanded'||depth<(analysis.nodes>5000?2:4));setExpanded(initialize);return outer;}
  line.append(el('span','node-spacer'),content);addPrefix();
  if(structure){content.append(span(opening+closing));if(comma)content.append(span(','));return outer}
  const display=n.kind==='string'&&view==='read'?n.value:n.raw;const long=n.kind==='string'&&(display.length>200||display.split('\n').length>4);const value=span(display,n.kind);content.append(value);let expanded=!long;
  if(long){const btn=el('button','string-more',t('showMore'));function switchText(on){expanded=on;const lines=display.split('\n');const clipped=lines.slice(0,4).join('\n');value.textContent=on?display:clipped.slice(0,196)+'…';btn.textContent=t(on?'showLess':'showMore');btn.setAttribute('aria-expanded',String(on))}switchText(foldMode==='expanded'&&renderBudget>0&&display.length<10000);btn.addEventListener('click',()=>switchText(!expanded));content.append(btn)}if(comma)content.append(span(','));return outer;
}
function renderResult(){renderEpoch++;result.replaceChildren();syncControls();if(!analysis){if(!parseError){if($('status').textContent===words.en.invalid||$('status').textContent===words.zh.invalid)status('');return}const empty=el('div','empty error');empty.append(el('strong','',t('error')),el('div','',`${parseError.message} · ${lang==='zh'?'第':'Line '}${parseError.line}${lang==='zh'?' 行，第':', column '}${parseError.column}${lang==='zh'?' 列':''}`));result.append(empty);status(t('invalid'));return}
  if($('status').textContent===words.en.invalid||$('status').textContent===words.zh.invalid)status('');renderBudget=5000;const epoch=renderEpoch;if(analysis.nodes>5000)result.append(el('div','note',t('previewLimit')));let idx=0;const holder=el('div');result.append(holder);let more=null;
  function appendRecords(manual=false){if(epoch!==renderEpoch)return;if(more){more.remove();more=null}const end=Math.min(analysis.records.length,idx+80);while(idx<end&&(manual||renderBudget>0)){const index=idx++;if(analysis.mode==='jsonl')holder.append(el('div','record-label',`${t('record')} ${index+1}`));holder.append(renderNode(analysis.records[index],'',false,0,epoch))}if(idx<analysis.records.length){more=el('button','load-more',`${t('loadMore')} (${analysis.records.length-idx})`);more.addEventListener('click',()=>appendRecords(true));holder.append(more)}}appendRecords();}
function parseNow(){if(timer!==null)update();return analysis}
function getSerialized(pretty){if(!parseNow())return null;return C.serialize(analysis,{pretty,indent:Number($('indent').value)})}
function downloadText(text,name){const blob=new Blob([text],{type:'application/octet-stream'}),url=URL.createObjectURL(blob),a=el('a');a.href=url;a.download=name;document.body.append(a);a.click();a.remove();setTimeout(()=>URL.revokeObjectURL(url),1000);status(t('downloaded'));}
function openInBlankOrAdd(text,name,mode='auto'){const d=current();if(d&&!d.dirty&&!d.named&&!d.text){d.text=text;d.newline=newlineStyle(text);d.named=true;d.name=name;d.mode=mode;d.selection=[0,0];d.scroll=[0,0];active=null;select(d.id);return d}return add(text,name,mode,false)}
async function openFiles(files){
  const failures=[];
  for(const file of Array.from(files)){
    if(file.size>C.MAX_INPUT){failures.push(t('tooLarge')+' '+file.name);continue}
    let bytes;try{bytes=await file.arrayBuffer()}catch(_){failures.push(t('fileFail')+' '+file.name);continue}
    let text;try{text=new TextDecoder('utf-8',{fatal:true,ignoreBOM:true}).decode(bytes)}catch(_){failures.push(t('invalidUtf8')+' '+file.name);continue}
    const mode=/\.(jsonl|ndjson)$/i.test(file.name)?'jsonl':'auto';openInBlankOrAdd(text,file.name,mode)
  }
  if(failures.length)status(failures.join(' · '))
}
// Prefer the system's read-only chooser when it is available. The fallback
// grants access to File objects, never uploads them. No handles are retained.
const nativeFilePicker=()=>isSecureContext&&window===window.top&&typeof window.showOpenFilePicker==='function';
let pickerPending=false;
function openLegacyFiles(){status(t('localPicker'));$('file').click()}
async function chooseLocalFiles(compatible=false){
  if(pickerPending)return;
  if(compatible||!nativeFilePicker()){openLegacyFiles();return}
  pickerPending=true;$('open').disabled=true;$('open-compat').disabled=true;
  try{
    const handles=await window.showOpenFilePicker({multiple:true,types:[{description:'JSON / JSONL',accept:{'application/json':['.json'],'application/x-ndjson':['.jsonl','.ndjson'],'text/plain':['.txt']}}]});
    const files=[];let failed=false;
    for(let i=0;i<handles.length;i+=16){
      const batch=await Promise.allSettled(handles.slice(i,i+16).map(handle=>handle.getFile()));
      for(const entry of batch){if(entry.status==='fulfilled')files.push(entry.value);else failed=true}
    }
    await openFiles(files);
    if(failed)status(t('fileFail'));
  }catch(err){
    // Cancel and permission denial must never trigger a second picker.
    if(err?.name!=='AbortError')status(t('pickerFailed'));
  }finally{pickerPending=false;$('open').disabled=false;$('open-compat').disabled=false}
}
function updateSearch(reset=false){const query=$('search').value,val=source.value;if(reset||query!==searchToken){searchToken=query;searchResults=[];matchIndex=-1;if(query){const escaped=query.replace(/[.*+?^${}()|[\]\\]/g,'\\$&');const matcher=new RegExp(escaped,'gi');let m;while((m=matcher.exec(val))&&searchResults.length<100000){searchResults.push([m.index,m.index+m[0].length])}}}$('matches').textContent=query?(searchResults.length?`${matchIndex>=0?matchIndex+1:0}/${formatNumber(searchResults.length)} ${t('matches')}`:t('noMatches')):'';$('previous').disabled=!searchResults.length;$('next').disabled=!searchResults.length}
function toggleFind(show){const bar=$('searchbar');bar.hidden=!show;$('find-toggle').setAttribute('aria-expanded',String(show));if(show){$('search').focus();$('search').select()}else{ $('search').value='';updateSearch(true);source.focus()}}
function revealSelection(start,end){
  source.focus();source.setSelectionRange(start,end);
  if(!matchMedia('(max-width:700px)').matches){
    const before=source.value.slice(0,start),line=(before.match(/\n/g)||[]).length;const height=parseFloat(getComputedStyle(source).lineHeight)||21,top=line*height;
    if(top<source.scrollTop||top+height>source.scrollTop+source.clientHeight-24)source.scrollTop=Math.max(0,top-source.clientHeight/2);
    // On desktop the source is unwrapped, so reveal long-line matches too.
    const ctx=document.createElement('canvas').getContext('2d');if(ctx){ctx.font=getComputedStyle(source).font;const left=ctx.measureText(before.slice(before.lastIndexOf('\n')+1)).width;if(left<source.scrollLeft||left>source.scrollLeft+source.clientWidth-32)source.scrollLeft=Math.max(0,left-source.clientWidth/2)}
  }
  updateGutter();updateCursor()
}
function searchStep(delta){updateSearch();if(!searchResults.length)return;matchIndex=matchIndex<0?(delta<0?searchResults.length-1:0):(matchIndex+delta+searchResults.length)%searchResults.length;revealSelection(...searchResults[matchIndex]);updateSearch()}
function localization(){document.documentElement.lang=lang==='zh'?'zh-CN':'en';document.querySelectorAll('[data-i18n]').forEach(e=>e.textContent=t(e.dataset.i18n));$('lang').textContent=lang==='en'?'中文':'EN';$('lang').setAttribute('aria-label',lang==='en'?'切换为简体中文':'Switch to English');source.placeholder=t('sourcePlaceholder');$('open').title=nativeFilePicker()?t('open'):t('localPicker');$('open-compat').title=t('localPicker');$('search').placeholder=t('findPlaceholder');for(const [id,key] of Object.entries({theme:'theme',new:'newDoc',previous:'previous',next:'next',indent:'indentation',source:'sourceLabel','find-close':'closeSearch'})){$(id).setAttribute('aria-label',t(key));$(id).title=t(key)}$('mode').options[0].textContent=lang==='zh'?'自动':'Auto';$('theme').options[0].textContent=lang==='zh'?'跟随系统':'System';$('theme').options[1].textContent=lang==='zh'?'白天':'Light';$('theme').options[2].textContent=lang==='zh'?'夜间':'Dark';document.querySelector('.command-menu summary').title=lang==='zh'?'更多操作':'More actions';document.querySelector('.command-menu summary').setAttribute('aria-label',lang==='zh'?'更多操作':'More actions');$('indent').options[0].textContent=`2 ${t('spaces')}`;$('indent').options[1].textContent=`4 ${t('spaces')}`;renderTabs();update()}
function applyTheme(){if(theme==='system')delete document.documentElement.dataset.theme;else document.documentElement.dataset.theme=theme;$('theme').value=theme;$('theme').title=`${t('theme')}: ${theme}`;}
$('lang').addEventListener('click',()=>{lang=lang==='en'?'zh':'en';pref('lang',lang);localization();applyTheme()});$('theme').addEventListener('change',()=>{theme=$('theme').value;pref('theme',theme);applyTheme()});
$('new').addEventListener('click',()=> {add();source.focus()});
$('open-compat').hidden=!nativeFilePicker();
$('open').addEventListener('click',()=>chooseLocalFiles());
$('open-compat').addEventListener('click',()=>chooseLocalFiles(true));
$('file').addEventListener('change',async e=>{const files=Array.from(e.target.files);e.target.value='';await openFiles(files)});
$('file').addEventListener('cancel',()=>{if($('status').textContent===t('localPicker'))status('')});
$('example').addEventListener('click',()=>openInBlankOrAdd(sample,'example.json','auto'));$('format').addEventListener('click',()=>{const s=getSerialized(true);if(s===null)return;const isJsonl=analysis.mode==='jsonl';setText(s);status(t(isJsonl?'jsonlFormat':'formatDone'))});$('minify').addEventListener('click',()=>{const s=getSerialized(false);if(s===null)return;setText(s);status(t('minified'))});$('clear').addEventListener('click',()=>{if(current().text&&!confirm(t('clearConfirm')))return;setText('');status(t('cleared'))});
$('mode').addEventListener('change',()=>{current().mode=$('mode').value.toLowerCase();update()});$('indent').addEventListener('change',update);$('download').addEventListener('click',()=>{const serialized=getSerialized(true);if(serialized===null)return;const ext=analysis.mode==='jsonl'?'.jsonl':'.json';downloadText(serialized,current().name.replace(/\.(jsonl?|ndjson|txt)$/i,'')+'-formatted'+ext)});$('save').addEventListener('click',()=>{const d=current();downloadText(d.text,/\.[a-z0-9]+$/i.test(d.name)?d.name:d.name+'.json');d.dirty=false;renderTabs()});
$('copy').addEventListener('click',async()=>{const s=getSerialized(true);if(s===null)return;try{await navigator.clipboard.writeText(s);status(t('copied'))}catch(_){status(t('copyFail'))}});$('paste').addEventListener('click',async()=>{
  const doc=current(),before=source.value,start=source.selectionStart,end=source.selectionEnd;
  try{const txt=await navigator.clipboard.readText();if(!txt)return;if(current()!==doc||source.value!==before||source.selectionStart!==start||source.selectionEnd!==end){status(t('pasteChanged'));return}source.setRangeText(txt,start,end,'end');schedule();source.focus()}catch(_){if(current()===doc)source.focus();status(t('pasteFail'))}
});

$('pretty').addEventListener('click',()=>{view='json';$('pretty').setAttribute('aria-pressed','true');$('read').setAttribute('aria-pressed','false');renderResult()});$('read').addEventListener('click',()=>{view='read';$('pretty').setAttribute('aria-pressed','false');$('read').setAttribute('aria-pressed','true');renderResult()});$('fold').addEventListener('click',()=>{foldMode='collapsed';renderResult()});$('expand').addEventListener('click',()=>{foldMode='expanded';renderResult()});
$('find-toggle').addEventListener('click',()=>toggleFind($('searchbar').hidden));$('find-close').addEventListener('click',()=>toggleFind(false));
source.addEventListener('input',schedule);source.addEventListener('keydown',e=>{if(e.key==='Tab'&&!e.shiftKey){e.preventDefault();source.setRangeText(' '.repeat(Number($('indent').value)),source.selectionStart,source.selectionEnd,'end');schedule()}});$('search').addEventListener('input',()=>updateSearch(true));$('search').addEventListener('keydown',e=>{if(e.key==='Enter'){e.preventDefault();searchStep(e.shiftKey?-1:1)}});$('previous').addEventListener('click',()=>searchStep(-1));$('next').addEventListener('click',()=>searchStep(1));$('locate').addEventListener('click',()=>{if(!parseError)return;const offset=current().text.slice(0,parseError.offset).replace(/\r\n?/g,'\n').length;revealSelection(offset,Math.min(source.value.length,offset+1))});
let dragDepth=0;const area=source.parentElement;area.addEventListener('dragenter',e=>{if(!Array.from(e.dataTransfer.types).includes('Files'))return;e.preventDefault();dragDepth++;$('drop').hidden=false});area.addEventListener('dragover',e=>{if(Array.from(e.dataTransfer.types).includes('Files'))e.preventDefault()});area.addEventListener('dragleave',()=>{if(--dragDepth<=0){dragDepth=0;$('drop').hidden=true}});area.addEventListener('drop',e=>{if(!e.dataTransfer.files.length)return;e.preventDefault();dragDepth=0;$('drop').hidden=true;openFiles(e.dataTransfer.files)});
window.addEventListener('dragover',e=>{if(Array.from(e.dataTransfer.types).includes('Files'))e.preventDefault()});window.addEventListener('drop',e=>{if(!e.defaultPrevented&&e.dataTransfer.files.length){e.preventDefault();openFiles(e.dataTransfer.files)}});
window.addEventListener('beforeunload',e=>{if(docs.some(d=>d.dirty)){e.preventDefault();e.returnValue=''}});document.addEventListener('keydown',e=>{if((e.ctrlKey||e.metaKey)&&e.key.toLowerCase()==='s'){e.preventDefault();$(e.shiftKey?'download':'save').click()}if((e.ctrlKey||e.metaKey)&&e.key.toLowerCase()==='f'){e.preventDefault();if(e.shiftKey)$('format').click();else toggleFind(true)}if(e.key==='Escape'&&!$('searchbar').hidden){e.preventDefault();toggleFind(false)}});
const menu=document.querySelector('.command-menu');menu.querySelectorAll('button').forEach(button=>button.addEventListener('click',()=>{menu.open=false;if(document.activeElement===button||document.activeElement===document.body)menu.querySelector('summary').focus()}));document.addEventListener('click',e=>{if(!menu.contains(e.target))menu.open=false});document.addEventListener('keydown',e=>{if(e.key==='Escape'&&menu.open){menu.open=false;menu.querySelector('summary').focus()}if((e.ctrlKey||e.metaKey)&&e.key.toLowerCase()==='o'){e.preventDefault();$('open').click()}if((e.ctrlKey||e.metaKey)&&e.shiftKey&&e.key.toLowerCase()==='m'){e.preventDefault();$('minify').click()}});
add();localization();applyTheme();
})();

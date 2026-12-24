/* JSON Studio Web — MIT. Lossless syntax tree; never round-trips through JS objects. */
(function(root){
  'use strict';
  const MAX_INPUT=20*1024*1024, MAX_NODES=500000, MAX_DEPTH=256;
  const encoder=new TextEncoder();
  class SyntaxFailure extends Error {
    constructor(message, source, offset){super(message);this.name='SyntaxFailure';this.offset=offset;
      const prefix=source.slice(0,offset);this.line=(prefix.match(/\r\n|\r|\n/g)||[]).length+1;this.column=offset-Math.max(prefix.lastIndexOf('\n'),prefix.lastIndexOf('\r'));}
  }
  function parse(source,mode='auto') {
    if(typeof source!=='string')throw new TypeError('Expected text');
    if(source.length>MAX_INPUT || encoder.encode(source).length>MAX_INPUT)throw new SyntaxFailure('Input exceeds 20 MiB',source,0);
    let nodes=0;
    function one(start,end){let i=start;
      function fail(message,at=i){throw new SyntaxFailure(message,source,at)}
      function ws(){while(i<end && (' \t\r\n'.includes(source[i])))i++}
      function node(kind,props){if(++nodes>MAX_NODES)fail('Document exceeds 500,000 nodes');return {kind,...props}}
      function str(){let begin=i;if(source[i++]!=='"')fail('Expected string',begin);
        while(i<end){const c=source[i++];if(c==='"'){const raw=source.slice(begin,i);return node('string',{raw,value:JSON.parse(raw),start:begin,end:i})}
          if(c==='\\'){if(i>=end)fail('Unterminated string escape');const e=source[i++];if(e==='u'){for(let j=0;j<4;j++){if(i>=end||!/[0-9a-fA-F]/.test(source[i]))fail('Invalid Unicode escape');i++}}
            else if(!'"\\/bfnrt'.includes(e))fail('Invalid string escape',i-1)}else if(c.charCodeAt(0)<32)fail('Unescaped control character',i-1);}
        fail('Unterminated string',begin)}
      function val(depth){ws();const begin=i,c=source[i];if(depth>MAX_DEPTH)fail('Nesting exceeds 256 levels');if(i>=end)fail('Expected a JSON value');
        if(c==='"')return str();
        if(c==='{'||c==='['){let children=[],close=c==='{'?'}':']';i++;ws();if(source[i]!==close){while(true){ws();if(c==='{'){if(source[i]!=='"')fail('Expected quoted object key');let key=str();ws();if(source[i++]!==':')fail('Expected colon after object key',i-1);children.push({key,value:val(depth+1)})}else children.push(val(depth+1));ws();if(source[i]===close)break;if(source[i++]!==',')fail('Expected comma or closing delimiter',Math.min(i-1,end));ws();if(source[i]===close)fail('Trailing comma is not valid JSON');}}
          if(source[i]!==close)fail('Unclosed structure');i++;return node(c==='{'?'object':'array',{children,start:begin,end:i})}
        for(const raw of ['true','false','null'])if(source.startsWith(raw,i)&&i+raw.length<=end){i+=raw.length;return node(raw==='null'?'null':'boolean',{raw,start:begin,end:i})}
        if(c==='-'||(/[0-9]/.test(c||''))){let re=/-?(?:0|[1-9][0-9]*)(?:\.[0-9]+)?(?:[eE][+-]?[0-9]+)?/y;re.lastIndex=i;let match=re.exec(source);if(!match||re.lastIndex>end)fail('Invalid number');i=re.lastIndex;return node('number',{raw:match[0],start:begin,end:i})}
        fail('Unexpected token');}
      ws();const root=val(0);ws();if(i!==end)fail('Unexpected text after JSON value');return root;
    }
    const begin=source.charCodeAt(0)===0xfeff?1:0;
    function jsonl(){nodes=0;const records=[];let offset=begin;
      const breaks=/\r\n|\r|\n/g;breaks.lastIndex=begin;let boundary;while((boundary=breaks.exec(source))){if(source.slice(offset,boundary.index).trim())records.push(one(offset,boundary.index));offset=breaks.lastIndex}if(source.slice(offset).trim())records.push(one(offset,source.length));
      if(!records.length)throw new SyntaxFailure('Expected at least one JSONL record',source,begin);return {mode:'jsonl',records,nodes};}
    if(mode==='jsonl')return jsonl();
    try{const value=one(begin,source.length);return {mode:'json',records:[value],nodes}}catch(error){if(mode==='json')throw error;
      if(/[\r\n]/.test(source.slice(begin).trim())){try{const result=jsonl();if(result.records.length>=2)return result}catch(_){}}
      throw error;}
  }
  function serialize(document,{pretty=true,indent=2}={}) {
    indent=Math.max(0,Math.min(8,Number(indent)||0));const output=[];
    function write(n,depth,spaces){if(n.kind!=='object'&&n.kind!=='array'){output.push(n.raw);return}
      const object=n.kind==='object',open=object?'{':'[',close=object?'}':']';output.push(open);
      for(let i=0;i<n.children.length;i++){if(i)output.push(',');if(spaces)output.push('\n',' '.repeat((depth+1)*indent));const child=n.children[i];if(object){output.push(child.key.raw,spaces?': ':':');write(child.value,depth+1,spaces)}else write(child,depth+1,spaces)}
      if(spaces&&n.children.length)output.push('\n',' '.repeat(depth*indent));output.push(close);
    }
    for(let i=0;i<document.records.length;i++){if(i)output.push('\n');write(document.records[i],0,pretty&&document.mode==='json')}
    return output.join('');
  }
  const api={parse,serialize,SyntaxFailure,MAX_INPUT,MAX_NODES,MAX_DEPTH};
  if(typeof module!=='undefined'&&module.exports)module.exports=api;else root.JSONStudioCore=api;
})(typeof globalThis!=='undefined'?globalThis:this);

"use strict";
// 评审稿只操作随附的示例图片。所有坐标使用图像像素。
const $ = id => document.getElementById(id);
const paper = $("paper"), ctx = paper.getContext("2d"), photo = $("source");
const W = 960, H = 416, FULL = 1380;
const cream = "#f5efdf", ink = "#272c27", orange = "#ff754c";
const font = '-apple-system,"PingFang SC",sans-serif';
const mono = '"SF Mono",Menlo,monospace';
const english = "Earth rises above the lunar horizon.";
const chinese = "地球从月球的地平线上升起。";
const descriptions = {
  pick: ["截图前取色","移动鼠标查看示例像素，⌘C 复制色值，或直接拖出截图选区。"],
  idle: ["示例桌面","点击「截图前取色」可开始下一次截图。"],
  normal: ["普通截图","直接在选区上标注，点勾复制成图。"],
  scroll: ["滚动截取","在正文内向下滚动，点「复制」进入长图编辑器。"],
  long: ["长图编辑","缩放查看细节，点右侧缩略图可定位。"],
  translate: ["文字翻译","切换原位或对照模式，原位译文框支持移动和调宽。"],
  style: ["卡片外观","调整背景、留白和阴影，查看成图效果。"],
  ocr: ["提取文字","示例识别结果可选中、复制。"]
};
const tools = [
  ["select","选择","M4 3 L18 13 L11 14 L8 20 Z"],
  ["shape","选区","M8 3 H3 V8 M15 3 H20 V8 M3 15 V20 H8 M20 15 V20 H15"],
  ["frame","画框","M3 5 H20 V18 H3 Z"],
  ["arrow","箭头","M4 19 L19 4 M10 4 H19 V13"],
  ["text","文字","M3 5 H20 M11.5 5 V19 M8 19 H15"],
  ["pen","画笔","M3 19 L5 13 L15 3 L20 8 L10 18 Z M13 5 L18 10"],
  ["mosaic","马赛克","M3 3 H19 V19 H3 Z M8 3 V19 M14 3 V19 M3 8 H19 M3 14 H19"],
  ["ocr","提字","M3 7 V3 H8 M15 3 H20 V7 M3 15 V19 H8 M15 19 H20 V15 M7 9 H16 M7 13 H14"],
  ["translate","翻译","M2 6 H13 M8 3 V6 M4 8 Q6 13 11 15 M11 6 Q10 12 3 16 M13 20 L17 10 L21 20 M15 16 H19"],
  ["style","外观","M3 4 H17 V16 H3 Z M7 19 H20 V8"],
  ["scroll","滚动","M4 4 H12 M4 9 H10 M4 14 H9 M16 3 V19 M12 15 L16 19 L20 15"],
  ["pin","钉图","M12 2 L21 11 L18 12 L16 11 L12 16 L10 15 L4 21 L3 20 L9 14 L7 12 L12 8 L11 6 Z"],
  ["save","保存","M11 2 V14 M6 9 L11 14 L16 9 M3 14 V20 H19 V14"],
  ["cancel","取消","M5 5 L18 18 M18 5 L5 18"],
  ["done","复制","M3 12 L9 18 L20 5"]
];
let captureArea = null;
let view, tool, marks, selected, dragging, zoom, lastScroll, longHeight, baseHeight;
let compare, shape, lasso, frameOn, inset, bg, shadow, stamp, stampPos, stampAlpha, stampScale;
let translationBox, editTranslation, ocrRange, inPlace, timer;
const store = (key, value) => { try { localStorage.setItem("mpt-preview-"+key, value); } catch {} };
const recall = (key, def) => { try { return localStorage.getItem("mpt-preview-"+key) || def; } catch { return def; } };
function reset() {
  captureArea = null;
  tool="select"; selected=-1; dragging=null; zoom=100; lastScroll=H; longHeight=FULL;
  compare=false; inPlace=false; shape="矩形"; lasso=[]; frameOn=false; inset=34; bg="#c4d2ad"; shadow=true; stamp=false;
  stampPos=recall("position","右下"); stampAlpha=Number(recall("opacity","80")); stampScale=Number(recall("scale","100")); ocrRange="整图";
  translationBox={x:32,y:258,w:354,h:65}; editTranslation=true;
  marks=[{kind:"arrow",x:850,y:99,u:767,v:152,color:orange,scope:"all"}];
  switchView("normal");
}
function msg(text) {
  $("toast").textContent=text; $("toast").style.display="block"; clearTimeout(timer);
  timer=setTimeout(()=>{$("toast").style.display="none";},2350);
}
function text(c,string,x,y,size,color=ink,family=font,weight="400") {
  c.fillStyle=color; c.font=weight+" "+size+"px "+family; c.fillText(string,x,y);
}
function line(c,x,y,u,v,col,width=1) {
  c.beginPath(); c.strokeStyle=col; c.lineWidth=width;c.moveTo(x,y);c.lineTo(u,v);c.stroke();
}
function paragraph(c, str, x,y,w, step) {
  let row="";
  for(const char of str) {
    if(row && c.measureText(row+char).width>w){ c.fillText(row,x,y); row=""; y+=step; }
    row+=char;
  }
  c.fillText(row,x,y);
}
function article(c,height, translated) {
  c.fillStyle=cream; c.fillRect(0,0,W,height);
  c.drawImage(photo,0,190,1280,1050,425,0,535,H);
  line(c,30,42,59,42,"#718358",3); text(c,"月球影像档案",70,47,13,"#5c6858",font,"600");
  text(c,"Earthrise",25,149,85,ink,"Georgia,serif","italic");
  text(c,"地出",32,212,46,ink,font,"600");
  line(c,32,243,387,243,"#b7b6a8");
  if(!translated) {
    text(c,"Earth rises above",32,282,24,ink,"Georgia,serif");
    text(c,"the lunar horizon.",32,310,24,ink,"Georgia,serif");
  }
  text(c,"APOLLO 8",32,377,12,ink,mono,"600");
  text(c,"1968.12.24",259,377,12,"#62665c",mono);
  c.fillStyle="#0009";c.fillRect(444,373,140,22);
  text(c,"AS08-14-2383",454,389,12,"#f3f0df",mono);
  if(height<=H)return;
  c.fillStyle=cream;c.fillRect(0,H,W,height-H);
  text(c,"摄影笔记",40,469,13,"#667856",font,"600");
  text(c,"一次回望",38,546,60,ink,font,"600");
  text(c,"1968 年 12 月 24 日，威廉·安德斯从阿波罗 8 号拍下了地出。",42,603,21);
  text(c,"灰色的月面与远处的地球，落在同一个画面里。",42,640,21);
  line(c,42,679,918,679,"#b8b8ab");
  text(c,"月球地平线",42,737,29,ink,font,"600");
  c.drawImage(photo,0,826,1280,418,42,771,876,286);
  text(c,"月面局部　/　AS08-14-2383",42,1090,14,"#62665a",mono);
  line(c,42,1127,918,1127,"#b8b8ab");
  text(c,"影像记录",40,1190,34,ink,font,"600");
  [["任务","阿波罗 8 号"],["摄影","Bill Anders"],["照片来源","NASA"]].forEach(([k,v],i)=>{
    text(c,k,42,1241+i*36,16,"#697067");text(c,v,235,1241+i*36,18,ink);
  });
}
function shapePath(c,height){
  c.beginPath();
  if(shape==="自由" && lasso.length>2){
    c.moveTo(...lasso[0]);lasso.slice(1).forEach(p=>c.lineTo(...p));c.closePath();
  } else if(shape==="圆角") {
    const rect=captureArea || {x:0,y:0,width:W,height};
    const visibleHeight=view==="scroll" || view==="long" ? height-rect.y : rect.height;
    c.roundRect(rect.x,rect.y,rect.width,visibleHeight,32);
  }
  else c.rect(0,0,W,height);
}
function drawMark(c,m) {
  c.save(); c.strokeStyle=m.color||orange; c.fillStyle=m.color||orange; c.lineWidth=4;c.lineCap="round";c.lineJoin="round";
  if(m.kind==="arrow"){
    line(c,m.x,m.y,m.u,m.v,m.color,4);
    const a=Math.atan2(m.v-m.y,m.u-m.x);
    c.beginPath();c.moveTo(m.u-16*Math.cos(a-.48),m.v-16*Math.sin(a-.48));c.lineTo(m.u,m.v);c.lineTo(m.u-16*Math.cos(a+.48),m.v-16*Math.sin(a+.48));c.stroke();
  } else if(m.kind==="frame") c.strokeRect(m.x,m.y,m.u-m.x,m.v-m.y);
  else if(m.kind==="text") text(c,m.label,m.x,m.y,22,m.color,font,"600");
  else if(m.kind==="pen"){
    c.beginPath();m.pts.forEach(([x,y],i)=>i?c.lineTo(x,y):c.moveTo(x,y));c.stroke();
  } else if(m.kind==="mosaic"){
    const coords=new Set();
    for(const [x,y] of m.pts) for(let i=-1;i<=1;i++)for(let j=-1;j<=1;j++){
      const cx=Math.floor(x/10)+i,cy=Math.floor(y/10)+j;coords.add(cx+","+cy);
    }
    for(const key of coords){
      const [x,y]=key.split(",").map(Number).map(n=>n*10);
      if(x<0||y<0||x+10>W||y+10>baseHeight)continue;
      const d=c.getImageData(x,y,10,10).data;let r=0,g=0,b=0;
      for(let i=0;i<d.length;i+=4){r+=d[i];g+=d[i+1];b+=d[i+2];}
      c.fillStyle="rgb("+Math.round(r/100)+" "+Math.round(g/100)+" "+Math.round(b/100)+")";c.fillRect(x,y,10,10);
    }
  }
  c.restore();
}
function drawTranslation(c, editing){
  const b=translationBox;
  c.fillStyle=cream;c.fillRect(b.x,b.y,b.w,b.h);
  c.font="500 "+Math.min(23,Math.max(15,Math.floor(b.w/12)))+"px "+font;c.fillStyle=ink;
  paragraph(c,chinese,b.x+5,b.y+25,b.w-11,25);
  if(editing){
    c.strokeStyle="#526e3e";c.lineWidth=1.8;c.setLineDash([6,4]);c.strokeRect(b.x,b.y,b.w,b.h);c.setLineDash([]);
    c.fillStyle="#67854f";c.fillRect(b.x+b.w-5,b.y+b.h/2-5,10,10);
  }
}
function paint(editing=true) {
  if (view === "pick" || view === "idle") {
    paper.width = W; paper.height = H;
    article(ctx, H, false);
    return;
  }
  baseHeight=view==="long"?longHeight:view==="scroll"?FULL:H;
  const pad=frameOn?inset:0;
  const backing=document.createElement("canvas");backing.width=W;backing.height=baseHeight;
  const b=backing.getContext("2d",{willReadFrequently:true});
  b.save();shapePath(b,baseHeight);b.clip();article(b,baseHeight,inPlace);
  if(inPlace)drawTranslation(b,editing && view==="translate" && editTranslation);
  marks.forEach((m,i)=>{
    if(m.scope==="long" && baseHeight===H)return;
    drawMark(b,m);
    if(editing && selected===i && ["arrow","frame"].includes(m.kind)){
      for(const [x,y] of [[m.x,m.y],[m.u,m.v]]){b.fillStyle=cream;b.beginPath();b.arc(x,y,4.5,0,2*Math.PI);b.fill();b.strokeStyle=orange;b.lineWidth=2;b.stroke();}
    }
  });
  b.restore();
  if(dragging?.kind==="lasso" && lasso.length){
    b.strokeStyle="#9cdb63";b.lineWidth=3;b.beginPath();lasso.forEach(([x,y],i)=>i?b.lineTo(x,y):b.moveTo(x,y));b.stroke();
  }
  const crop = captureArea || {x:0, y:0, width:W, height:baseHeight};
  const height = view==="scroll" || view==="long" ? baseHeight-crop.y : crop.height;
  paper.width=crop.width+pad*2;paper.height=height+pad*2;
  ctx.clearRect(0,0,paper.width,paper.height);
  if(frameOn){ctx.fillStyle=bg;ctx.fillRect(0,0,paper.width,paper.height);}
  ctx.save();
  if(frameOn && shadow){ctx.shadowColor="#1325165c";ctx.shadowBlur=24;ctx.shadowOffsetY=10;}
  ctx.drawImage(backing,crop.x,crop.y,crop.width,height,pad,pad,crop.width,height);ctx.restore();
  if(stamp){
    const factor=stampScale/100;
    const x=stampPos==="左下"?pad+18:pad+crop.width-18-88*factor, y=pad+height-14-22*factor;
    ctx.save();ctx.globalAlpha=stampAlpha/100;ctx.fillStyle="#19201c";ctx.translate(x,y);ctx.scale(factor,factor);ctx.fillRect(0,0,88,22);text(ctx,"◉  ORBIT",8,15,11,"white",mono);ctx.restore();
  }
  $("dimension").textContent=paper.width+" × "+paper.height+" px";$("sizeInfo").textContent=$("dimension").textContent;
  if(view==="long") updateMap(true);
}
function setToolbar(){
  const bar=$("toolbar");bar.replaceChildren();
  if(view==="pick" || view==="idle")return;
  if(view==="scroll"){
    const info=document.createElement("span");info.id="scrollCount";info.style.padding="0 10px";bar.append(info);
    button(bar,"复制",()=>{longHeight=lastScroll+(captureArea?.y||0);switchView("long");},"cta");
    button(bar,"× 取消",()=>switchView("normal"));updateScroll();return;
  }
  for(const [name,label,path] of tools){
    if(view==="long" && ["shape","scroll"].includes(name))continue;
    if(["ocr","pin","done"].includes(name)){const sep=document.createElement("i");sep.className="separator";bar.append(sep);}
    const bt=document.createElement("button");bt.type="button";bt.dataset.action=name;
    bt.title=label;bt.setAttribute("aria-label",label);
    if(tool===name || view===name)bt.classList.add("on");
    if(name==="done")bt.classList.add("cta");
    const icon=document.createElement("canvas");icon.width=44;icon.height=44;bt.append(icon);
    const sm=document.createElement("small");sm.textContent=name==="done" && view==="long"?"复制整图":label;bt.append(sm);bar.append(bt);
    const c=icon.getContext("2d");c.scale(2,2);c.strokeStyle=getComputedStyle(bt).color;c.lineWidth=1.65;c.lineJoin="round";c.lineCap="round";c.stroke(new Path2D(path));
    bt.onclick=()=>action(name);
  }
}
function button(parent,label,fn,cls=""){
  const el=document.createElement("button");el.type="button";el.textContent=label;el.className=cls;el.onclick=fn;parent.append(el);return el;
}
function choose(name){
  tool=name;selected=-1;setToolbar();const box=$("context");box.replaceChildren();box.hidden=false;
  if(name==="shape"){
    for(const s of ["矩形","圆角","自由"]) button(box,s,()=>{shape=s;lasso=[];tool=s==="自由"?"lasso":"select";paint();if(s==="自由")msg("沿要保留的内容画一圈");});
  } else if(name==="text"){
    const label=document.createElement("label");label.textContent="标注文字　";const inp=document.createElement("input");inp.id="markText";inp.value="观察这里";label.append(inp);box.append(label);
    box.append(document.createTextNode("点击图片放置"));
  } else if(["arrow","pen","frame","mosaic"].includes(name)){
    box.append(document.createTextNode(name==="mosaic"?"在图片上涂抹马赛克":"在图片上拖动绘制"));
  } else box.hidden=true;
}

function action(name){
  if(name==="pin")return pinImage();
  if(name==="done")return copyImage();
  if(name==="cancel"){reset();msg("已取消本次编辑，回到初始示例");return;}
  if(name==="save"){const now=new Date();$("filename").value="截图-"+[now.getFullYear(),now.getMonth()+1,now.getDate()].map(n=>String(n).padStart(2,"0")).join("-")+"-"+[now.getHours(),now.getMinutes(),now.getSeconds()].map(n=>String(n).padStart(2,"0")).join("")+".png";$("saveDialog").showModal();return;}
  if(["scroll","translate","ocr","style"].includes(name)){
    if(view==="long" && name!=="scroll"){showLongPanel(name);return;}
    switchView(name);return;
  }
  choose(name);
}
function panelMarkup(name) {
  if(name==="long")return '<h3>长图导航</h3><div class="map" id="map"><canvas id="thumb"></canvas><i class="mapmark" id="mapmark"></i></div>';
  if(name==="style")return '<h2>卡片外观</h2><h3>背景颜色</h3><div class="palette" id="palette"></div><div class="row"><label for="margin">四周留白</label><output id="marginValue"></output></div><input id="margin" type="range" min="8" max="78"><p><label><input id="shadow" type="checkbox"> 柔和阴影</label></p><hr><h3>Logo 水印</h3><label><input id="stamp" type="checkbox"> 添加示例 Logo</label><p class="row"><label for="stampPos">位置</label><select id="stampPos"><option>右下</option><option>左下</option></select></p><label for="logoSize">大小</label><input id="logoSize" type="range" min="50" max="180"><label for="opacity">透明度</label><input id="opacity" type="range" min="10" max="100">';
  if(name==="translate")return '<h2>文字翻译</h2><div class="segments" id="modes"></div><h3>英语　→　简体中文</h3>'+(compare?'<h3>原文</h3><p>'+english+'</p><button class="smallbtn" id="copyOrig">复制原文</button><h3>译文</h3><p>'+chinese+'</p><button class="smallbtn" id="copyTrans">复制译文</button>':'<p>'+chinese+'</p><h3>原位排版</h3><p>拖动译文框可以移动文字，拖右侧方块可以调宽。</p>');
  return '<h2>提取文字</h2><div class="segments" id="ranges"></div><h3>示例识别结果</h3><p id="ocrText"></p><button class="smallbtn" id="copyOcr">复制文字</button>';
}
function inspector(name) {
  const a=$("inspector");a.hidden=!name;if(!name)return;
  a.innerHTML=panelMarkup(name);
  if(name==="style"){
    const colors=["#c4d2ad","#d6c0a7","#bccedc","#d3bed1","#efece1"];
    for(const color of colors){const item=button($("palette"),"",()=>{bg=color;paint();inspector("style");},"swatch"+(bg===color?" on":""));item.style.background=color;item.setAttribute("aria-label","背景 "+color);}
    $("margin").value=inset;$("marginValue").textContent=inset+" px";$("shadow").checked=shadow;$("stamp").checked=stamp;
    $("margin").oninput=e=>{inset=+e.target.value;$("marginValue").textContent=inset+" px";paint();};
    $("shadow").onchange=e=>{shadow=e.target.checked;paint();};$("stamp").onchange=e=>{stamp=e.target.checked;paint();};
    $("stampPos").value=stampPos;$("stampPos").onchange=e=>{stampPos=e.target.value;store("position",stampPos);paint();};
    $("logoSize").value=stampScale;$("logoSize").oninput=e=>{stampScale=+e.target.value;store("scale",String(stampScale));paint();};
    $("opacity").value=stampAlpha;$("opacity").oninput=e=>{stampAlpha=+e.target.value;store("opacity",String(stampAlpha));paint();};
  } else if(name==="translate"){
    [["原位",false],["对照",true]].forEach(([label,val])=>button($("modes"),label,()=>{compare=val;inPlace=!val;inspector(name);paint();},compare===val?"on":""));
    if(compare){$("copyOrig").onclick=()=>copyText(english);$("copyTrans").onclick=()=>copyText(chinese);}
  } else if(name==="ocr"){
    ["整图","框选示例句"].forEach(label=>button($("ranges"),label,()=>{ocrRange=label;inspector(name);},ocrRange===label?"on":""));
    $("ocrText").textContent=ocrRange==="整图"?"月球影像档案　Earthrise　地出　"+english+"　APOLLO 8　1968.12.24":english;
    $("copyOcr").onclick=()=>copyText($("ocrText").textContent);
  } else if(name==="long"){
    $("map").onclick=e=>{const r=$("map").getBoundingClientRect();const p=$("port");p.scrollTop=(e.clientY-r.top)/r.height*p.scrollHeight-p.clientHeight/2;};
  }
}
function showLongPanel(name){
  if(name==="style")frameOn=true;
  if(name==="translate"){compare=false;inPlace=true;}
  inspector(name);paint();const box=$("context");box.hidden=false;box.replaceChildren();button(box,"返回长图导航",()=>{inspector("long");paint();box.hidden=true;});
}
function switchView(next){
  $("toast").style.display="none";
  clearSampling();
  view=next;tool="select";selected=-1;dragging=null;
  if(next==="scroll"){lastScroll=captureArea?.height||H;frameOn=false;}
  if(next==="translate"){compare=false;inPlace=true;}
  if(next==="style")frameOn=true;
  $("stage").className=next==="long"?"editor":next==="scroll"?"rolling":next==="pick"||next==="idle"?"uncropped":"";
  $("context").hidden=true;$("port").scrollTop=0;$("port").scrollLeft=0;zoom=100;
  $("selection").style.maxWidth="";
  $("selection").style.width=next==="long"?"90%":"";
  $("scale").textContent="100%";
  document.querySelectorAll("nav button").forEach(b=>{const active=b.dataset.view===(next==="scroll"||next==="ocr"?"normal":next);b.classList.toggle("active",active);b.setAttribute("aria-pressed",active);});
  $("sceneName").textContent=descriptions[next][0];$("hint").textContent=descriptions[next][1];
  inspector(["long","style","translate","ocr"].includes(next)?next:null);paint();setToolbar();
  if(next==="long")zoomTo(Math.min(75,fitPercent()));
}
function updateMap(redraw=false){
  if(!$("thumb"))return;
  const p=$("port");
  if(redraw){const t=$("thumb");t.width=176;t.height=176*paper.height/paper.width;t.getContext("2d").drawImage(paper,0,0,t.width,t.height);}
  $("mapmark").style.top=100*p.scrollTop/Math.max(1,p.scrollHeight)+"%";
  $("mapmark").style.height=Math.min(100,100*p.clientHeight/Math.max(1,p.scrollHeight))+"%";
}
function updateScroll(){
  if(!$("scrollCount"))return;
  const p=$("port"), ratio=paper.height/paper.getBoundingClientRect().height;
  lastScroll=Math.min(paper.height,Math.max(lastScroll,Math.ceil((p.scrollTop+p.clientHeight)*ratio)));
  $("scrollCount").textContent="滚动截取　"+paper.width+" × "+lastScroll+" px";
}
$("port").onscroll=()=>{if(view==="long")updateMap();if(view==="scroll")updateScroll();};
function fitPercent(){return Math.floor(100*($("port").clientWidth-32)/paper.width);}
function zoomTo(z){zoom=Math.max(15,Math.min(225,z));$("selection").style.width=(paper.width*zoom/100)+"px";$("scale").textContent=zoom+"%";requestAnimationFrame(()=>updateMap());}
$("larger").onclick=()=>zoomTo(zoom+25);$("smaller").onclick=()=>zoomTo(zoom-25);$("fit").onclick=()=>zoomTo(fitPercent());
function point(e){const r=paper.getBoundingClientRect(),pad=frameOn?inset:0;return [(e.clientX-r.left)*paper.width/r.width-pad+(captureArea?.x||0),(e.clientY-r.top)*paper.height/r.height-pad+(captureArea?.y||0)];}
function hit(m,x,y){
  if(m.kind==="text")return x>=m.x-6&&x<m.x+m.label.length*23&&Math.abs(y-m.y)<28;
  if(m.pts)return m.pts.some(([a,b])=>Math.hypot(a-x,b-y)<18);
  if(m.kind==="frame")return x>=Math.min(m.x,m.u)-6&&x<=Math.max(m.x,m.u)+6&&y>=Math.min(m.y,m.v)-6&&y<=Math.max(m.y,m.v)+6;
  const dx=m.u-m.x,dy=m.v-m.y,t=Math.max(0,Math.min(1,((x-m.x)*dx+(y-m.y)*dy)/(dx*dx+dy*dy||1)));
  return Math.hypot(x-m.x-t*dx,y-m.y-t*dy)<16;
}
paper.onpointerdown=e=>{
  if(view==="pick")return beginCrop(e);
  if(view==="scroll"||view==="idle")return;
  const [x,y]=point(e);paper.setPointerCapture(e.pointerId);
  if(tool==="lasso"){lasso=[[x,y]];dragging={kind:"lasso"};return;}
  const b=translationBox;
  if(inPlace && tool==="select" && x>=b.x-6&&x<=b.x+b.w+8&&y>=b.y&&y<=b.y+b.h){
    dragging={kind:x>b.x+b.w-12?"resize":"translate",x,y};return;
  }
  if(tool==="select"){
    selected=marks.findLastIndex(m=>hit(m,x,y));
    if(selected>=0){const m=marks[selected];const tip=(m.kind==="arrow"||m.kind==="frame")&&Math.hypot(x-m.u,y-m.v)<16;dragging={kind:tip?"tip":"move",x,y};}paint();return;
  }
  if(!["frame","arrow","pen","mosaic","text"].includes(tool))return;
  const m={kind:tool,x,y,u:x,v:y,color:orange,scope:view==="long"?"long":"all"};
  if(tool==="pen"||tool==="mosaic")m.pts=[[x,y]];
  if(tool==="text")m.label=$("markText")?.value||"标注";
  marks.push(m);selected=marks.length-1;dragging={kind:"draw",x,y};paint();
};
paper.onpointermove=e=>{
  if(view==="pick")return updateSampling(e);
  if(!dragging)return;
  const d=dragging,[x,y]=point(e),dx=x-d.x,dy=y-d.y,m=marks[selected];
  if(d.kind==="lasso")lasso.push([x,y]);
  else if(d.kind==="translate"){translationBox.x+=dx;translationBox.y+=dy;}
  else if(d.kind==="resize")translationBox.w=Math.max(100,translationBox.w+dx);
  else if(d.kind==="move"){m.x+=dx;m.y+=dy;m.u+=dx;m.v+=dy;if(m.pts)m.pts=m.pts.map(([a,b])=>[a+dx,b+dy]);}
  else if(d.kind==="tip"){m.u=x;m.v=y;}
  else if(d.kind==="draw"){m.u=x;m.v=y;if(m.pts)m.pts.push([x,y]);}
  d.x=x;d.y=y;paint();
};
paper.ondblclick=e=>{
  const [x,y]=point(e), mark=marks.findLast(m=>m.kind==="text" && hit(m,x,y));
  if(!mark)return;
  choose("text");const field=$("markText");field.value=mark.label;field.focus();field.select();
  field.oninput=()=>{mark.label=field.value;paint();};
};
paper.onpointercancel=()=>{ if(view==="pick")clearSampling();dragging=null;paint(); };
paper.onpointerup=e=>{if(view==="pick")return finishCrop(e);if(dragging?.kind==="lasso")tool="select";dragging=null;paint();};
async function copyText(value){try{await navigator.clipboard.writeText(value);msg("文字已复制");}catch{msg("请选中文字并按 ⌘C 复制");}}
function png(){paint(false);const data=paper.toDataURL("image/png");paint();return data;}
async function copyImage(){
  try{const blob=await (await fetch(png())).blob();await navigator.clipboard.write([new ClipboardItem({"image/png":blob})]);msg("示例图片已复制");}
  catch{msg("浏览器未允许复制图片，可点「保存」导出示例 PNG");}
}
$("saveDialog").onclose=()=>{if($("saveDialog").returnValue!=="save")return;const a=document.createElement("a");a.href=png();a.download=($("filename").value.trim()||"截图").replace(/\.png$/i,"")+".png";a.click();};
let sampleHex = null;
let cropStart = null;

function clearSampling() {
  sampleHex = null;
  cropStart = null;
  $("colorLoupe").hidden = true;
  $("pickBox").hidden = true;
}

function samplePoint(e) {
  const rect = paper.getBoundingClientRect();
  const x = Math.floor((e.clientX - rect.left) * W / rect.width);
  const y = Math.floor((e.clientY - rect.top) * H / rect.height);
  return {x:Math.max(0,Math.min(W-1,x)), y:Math.max(0,Math.min(H-1,y))};
}

function updateSampling(e) {
  const {x,y} = samplePoint(e);
  if (cropStart) {
    const box = $("pickBox");
    const rect = paper.getBoundingClientRect();
    const endX = Math.max(rect.left, Math.min(e.clientX,rect.right));
    const endY = Math.max(rect.top, Math.min(e.clientY,rect.bottom));
    Object.assign(box.style, {
      left:Math.min(cropStart.clientX,endX)+"px", top:Math.min(cropStart.clientY,endY)+"px",
      width:Math.abs(cropStart.clientX-endX)+"px", height:Math.abs(cropStart.clientY-endY)+"px"
    });
    box.hidden = false;
    return;
  }
  const channels = ctx.getImageData(x,y,1,1).data.slice(0,3);
  sampleHex = "#" + Array.from(channels, n=>n.toString(16).padStart(2,"0")).join("").toUpperCase();
  const zoom = $("pixels").getContext("2d");
  zoom.clearRect(0,0,77,77);
  zoom.imageSmoothingEnabled = false;
  zoom.drawImage(paper,x-5,y-5,11,11,0,0,77,77);
  zoom.strokeStyle = "#fff";zoom.strokeRect(34.5,34.5,8,8);
  zoom.strokeStyle = "#151a15";zoom.strokeRect(35.5,35.5,6,6);
  $("hex").textContent=sampleHex;
  const loupe=$("colorLoupe");
  loupe.hidden=false;
  loupe.style.left=(e.clientX+loupe.offsetWidth+18<innerWidth?e.clientX+14:e.clientX-loupe.offsetWidth-10)+"px";
  loupe.style.top=(e.clientY+loupe.offsetHeight+18<innerHeight?e.clientY+14:e.clientY-loupe.offsetHeight-10)+"px";
}

function beginCrop(e) {
  if(e.button!==0)return;
  cropStart={...samplePoint(e),clientX:e.clientX,clientY:e.clientY};
  sampleHex=null;
  $("colorLoupe").hidden=true;
  paper.setPointerCapture(e.pointerId);
}

function finishCrop(e) {
  if(!cropStart)return;
  const end=samplePoint(e);
  const width=Math.abs(end.x-cropStart.x)+1, height=Math.abs(end.y-cropStart.y)+1;
  if(width<3 || height<3){clearSampling();updateSampling(e);return;}
  const area={x:Math.min(end.x,cropStart.x),y:Math.min(end.y,cropStart.y),width,height};
  reset();
  marks=[];
  captureArea=area;
  $("selection").style.maxWidth=area.width+"px";
  paint();
}

paper.addEventListener("pointerleave",()=>{if(view==="pick" && !cropStart)clearSampling();});
window.addEventListener("blur",()=>{if(view==="pick")clearSampling();});
document.addEventListener("copy",e=>{
  if(view!=="pick" || !sampleHex || cropStart || !e.clipboardData)return;
  const hex=sampleHex;
  e.clipboardData.setData("text/plain",hex);
  e.preventDefault();
  switchView("idle");
  msg("已复制 "+hex+"，可按 ⌘V 粘贴");
});
document.addEventListener("keydown",async e=>{
  if(view!=="pick")return;
  if(e.key==="Escape"){e.preventDefault();switchView("idle");return;}
  if(!e.metaKey || e.shiftKey || e.altKey || e.key.toLowerCase()!=="c" || !sampleHex || cropStart)return;
  // 支持原生浏览器的复制事件，也支持尚无文字选区时的快捷键。
  if(!navigator.clipboard?.writeText)return;
  e.preventDefault();
  if(e.repeat)return;
  const hex=sampleHex;
  try {
    await navigator.clipboard.writeText(hex);
    if(view==="pick")switchView("idle");
    msg("已复制 "+hex+"，可按 ⌘V 粘贴");
  } catch {
    msg("浏览器未允许写入剪贴板，当前色值为 "+hex);
  }
});

function positionPin(panel,left,top) {
  panel.style.left=Math.max(0,Math.min(innerWidth-panel.offsetWidth,left))+"px";
  panel.style.top=Math.max(0,Math.min(innerHeight-panel.offsetHeight,top))+"px";
}

function pinImage() {
  const src=png();
  const count=$("pins").childElementCount;
  const panel=document.createElement("section");
  panel.className="desktop-pin";
  panel.setAttribute("aria-label","桌面钉图");
  const bar=document.createElement("header");
  const label=document.createElement("span");
  label.textContent="桌面钉图";
  bar.append(label);
  const close=button(bar,"×",()=>panel.remove());
  close.setAttribute("aria-label","关闭钉图");
  const img=document.createElement("img");
  img.src=src;img.alt="已钉住的截图";img.draggable=false;
  panel.append(bar,img);$("pins").append(panel);
  const place=()=>positionPin(panel,innerWidth-panel.offsetWidth-30-18*(count%5),100+18*(count%5));
  place();img.onload=place;
  let offset=null;
  panel.onpointerdown=e=>{
    if(e.target===close || e.button!==0)return;
    const bounds=panel.getBoundingClientRect();
    offset={x:e.clientX-bounds.left,y:e.clientY-bounds.top};
    $("pins").append(panel);
    panel.setPointerCapture(e.pointerId);
  };
  panel.onpointermove=e=>{if(offset)positionPin(panel,e.clientX-offset.x,e.clientY-offset.y);};
  panel.onpointerup=panel.onpointercancel=()=>{offset=null;};
  switchView("idle");
  msg("已钉到示例桌面，可拖动对照");
}
window.addEventListener("resize",()=>{
  for(const pin of $("pins").children)positionPin(pin,pin.offsetLeft,pin.offsetTop);
});

document.querySelectorAll("nav button").forEach(b=>b.onclick=()=>{captureArea=null;longHeight=FULL;frameOn=false;inPlace=false;switchView(b.dataset.view);});
$("reset").onclick=()=>{$("pins").replaceChildren();reset();};window.addEventListener("resize",()=>{if(view==="long")updateMap();});
function startPreview(){reset();switchView("pick");}
if(photo.complete&&photo.naturalWidth)startPreview();else photo.onload=startPreview;

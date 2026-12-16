const fs=require("node:fs"),vm=require("node:vm"),assert=require("node:assert"),{webcrypto}=require("node:crypto");
const elements={},script=fs.readFileSync("Companion/InkMind.html","utf8").split("<script>")[1].split("</script>")[0]
const ctx=vm.createContext({crypto:webcrypto,document:{getElementById:id=>elements[id]??={removeAttribute(){}},createElement:()=>({click(){}})},URL,Blob,setTimeout:()=>{},window:{},confirm:()=>true});
vm.runInContext(script,ctx);
let original=vm.runInContext('pad',ctx);
assert.equal(original.pages[0].style,'Чистая');
elements.text.oninput({target:{value:"Проверка"}});
elements.add.onclick();elements.prev.onclick();assert.equal(elements.text.value,"Проверка");assert.equal(original.pages.length,2);
original.pages[0].layers[0].ink="AQID";
elements.open.onchange({target:{files:[{size:1024,text:async()=>JSON.stringify(original)}]}}).then(()=>{
elements.text.oninput({target:{value:"Правка на ПК"}});
elements.save.onclick();assert.equal(vm.runInContext("pad.pages[0].layers[0].ink",ctx),"AQID");console.log("Companion offline edit, new page and stroke preservation passed")})

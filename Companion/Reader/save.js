chrome.action.onClicked.addListener(async tab => {
  if (!tab.id || !/^https?:/.test(tab.url || "")) return;
  await chrome.scripting.executeScript({target:{tabId:tab.id},func:()=>{
    const article = document.querySelector("article") || document.querySelector("main") || document.body;
    const selection = getSelection()?.toString().trim();
    const text = selection || article.innerText.trim();
    if (!text) return;
    const a = document.createElement("a");
    a.download = (document.title.replace(/[^\p{L}\d _-]/gu, "").slice(0,90) || "InkMind") + ".txt";
    a.href = URL.createObjectURL(new Blob([document.title + "\n\n" + text],{type:"text/plain;charset=utf-8"}));
    a.click();
    setTimeout(()=>URL.revokeObjectURL(a.href),30000);
  }});
});

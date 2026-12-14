(() => {
  const selector = '.collect-wrapper, [aria-label="收藏"], [aria-label="取消收藏"]';
  const saved = (button) => {
    if (!button) return false;
    if (button.getAttribute("aria-pressed") === "true") return true;
    if (/取消收藏|已收藏/.test(button.getAttribute("aria-label") ?? "")) return true;
    if (/^(已收藏|取消收藏)$/.test(button.textContent.trim())) return true;
    return [...button.querySelectorAll("use")].some((icon) => /#collected$/.test(icon.getAttribute("href") ?? icon.getAttribute("xlink:href") ?? ""));
  };
  let pending;
  let toastTimer;
  let toast;
  function feedback(message) {
    clearTimeout(toastTimer);
    toast?.remove();
    toast = document.createElement("div");
    const shadow = toast.attachShadow({ mode: "closed" });
    const label = document.createElement("div");
    label.textContent = message;
    label.style.cssText = "font:13px -apple-system,sans-serif;color:white;background:#171717;padding:12px 18px;border-radius:16px;box-shadow:0 8px 32px #0003;max-width:320px";
    shadow.append(label);
    toast.style.cssText = "position:fixed;right:24px;bottom:24px;z-index:2147483647;pointer-events:none";
    document.documentElement.append(toast);
    toastTimer = setTimeout(() => toast?.remove(), 2600);
  }
  document.addEventListener("click", (event) => {
    if (!event.isTrusted || !(event.target instanceof Element)) return;
    const button = event.target.closest(selector);
    if (!button || saved(button) || !/\/(explore|discovery\/item)\/[a-f0-9]{24}/i.test(location.pathname)) return;
    pending?.();
    const capture = globalThis.flowCloudSnapshot();
    const root = button.parentElement ?? button;
    let done = false;
    let timeout;
    const finish = () => { done = true; observer.disconnect(); clearTimeout(timeout); pending = undefined; };
    const check = () => {
      if (done) return;
      if (location.href !== capture.url) { finish(); return; }
      const current = button.isConnected ? button : root.querySelector(selector);
      if (!saved(current)) return;
      finish();
      chrome.runtime.sendMessage({ type: "site-favorite", capture }).then((result) => {
        feedback(result?.ok ? "已收藏到流体云" : (result?.error ?? "流体云未响应，请重试"));
      }).catch(() => feedback("流体云连接已失效，请刷新页面后重试"));
    };
    const observer = new MutationObserver(check);
    pending = finish;
    observer.observe(root, { attributes: true, childList: true, subtree: true, characterData: true });
    timeout = setTimeout(() => { if (!done) { finish(); feedback("未确认收藏状态，可点扩展图标保存当前页"); } }, 4000);
    queueMicrotask(check);
  }, true);
})();

(() => {
  let cancel;
  document.addEventListener('click', event => {
    if (!event.isTrusted || !(event.target instanceof Element)) return;
    const button = event.target.closest('button, [role="button"]');
    if (!button) return;
    const label = node => (node.getAttribute('aria-label') || node.textContent || '').trim();
    const saved = node => node?.getAttribute('aria-pressed') === 'true' || /^(Saved|已保存|已采集|已收藏)$/i.test(label(node));
    if (!/^(Save|保存|采集|收藏)$/i.test(label(button)) || saved(button)) return;
    const capture = globalThis.flowCloudSnapshot();
    if (capture.kind !== 'image') return;
    cancel?.();
    const root = button.parentElement || button;
    let timer;
    let done=false;
    const finish = () => { done=true;observer.disconnect(); clearTimeout(timer); cancel = undefined; };
    const check = () => {
      if (done) return;
      if (location.href !== capture.url) { finish(); return; }
      const current = button.isConnected ? button : root.querySelector('button, [role="button"]');
      if (!current || !saved(current)) return;
      finish();
      chrome.runtime.sendMessage({ type: 'image-favorite', capture }).catch(() => {});
    };
    const observer = new MutationObserver(check);
    observer.observe(root, { attributes: true, childList: true, subtree: true, characterData: true });
    cancel = finish;
    timer = setTimeout(finish, 4000);
    queueMicrotask(check);
  }, true);
})();

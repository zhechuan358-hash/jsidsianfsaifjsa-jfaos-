(() => {
  const pending = new Map();
  const buttons = 'button, [role="button"], [data-test-id="pin-save-button"], a.btn, a.collect-btn, .btn-collect';
  const dialogs = '[role="dialog"], [aria-modal="true"], .arco-modal, .ant-modal';
  const notices = '[role="status"], [role="alert"], .arco-message-content, .ant-message-notice-content';
  const label = node => (node?.getAttribute('aria-label') || node?.textContent || '').replace(/\s+/g, ' ').trim();
  const saved = node => node?.getAttribute('aria-pressed') === 'true' || /^(Saved(?: to\b.*)?|已(?:成功)?(?:保存|采集|收藏)(?:到.*)?|采集成功)[！!。.]?$/i.test(label(node));
  const currentButton = entry => entry.button.isConnected ? entry.button : entry.root.isConnected ? [...entry.root.querySelectorAll(buttons)].find(saved) : null;
  const saveButton = node => /^(Save(?: to\b.*)?|保存(?:到.*)?|采集(?:到.*)?|转采|收藏)$/i.test(label(node));
  let observing = false;
  const finish = entry => {
    clearTimeout(entry.timeout);
    clearTimeout(entry.settle);
    pending.delete(entry.capture.url);
    if (!pending.size) { observer.disconnect(); observing = false; }
  };
  const deliver = entry => {
    finish(entry);
    chrome.runtime.sendMessage({ type: 'image-favorite', pageURL: entry.pageURL, capture: entry.capture }).catch(() => {});
  };
  const check = () => {
    for (const entry of pending.values()) {
      if (location.href !== entry.pageURL) { finish(entry); continue; }
      const current = currentButton(entry);
      if (saved(current)) {
        if (!entry.settle) entry.settle = setTimeout(() => {
          entry.settle = undefined;
          if (location.href === entry.pageURL && saved(currentButton(entry))) deliver(entry);
        }, 160);
      } else { clearTimeout(entry.settle); entry.settle = undefined; }
      if (entry.dialog && !entry.dialog.isConnected && !entry.confirmed && !saved(current)) finish(entry);
    }
  };
  const observer = new MutationObserver(records => {
    check();
    if (!pending.size) return;
    // Only a new save dialog belongs to the latest click; old page overlays do not.
    const latest = [...pending.values()].at(-1);
    const changed = new Set();
    for (const record of records) {
      const target = record.target instanceof Element ? record.target : record.target.parentElement;
      const targetNotice = target?.closest(notices);
      if (targetNotice) changed.add(targetNotice);
      for (const node of record.addedNodes) {
        const element = node instanceof Element ? node : node.parentElement;
        if (!element) continue;
        if (!latest.dialog) {
          const dialog = element.closest(dialogs) || element.querySelector(dialogs);
          if (dialog && !latest.previousDialogs.has(dialog)) { latest.dialog = dialog; latest.confirmed = false; }
        }
        const notice = element.closest(notices);
        if (notice) changed.add(notice);
        for (const child of element.querySelectorAll(notices)) changed.add(child);
      }
    }
    for (const notice of changed) {
      const text = label(notice);
      const candidates = [...pending.values()].filter(item => item.confirmed);
      const confirmedDialogs = candidates.filter(item => item.dialog);
      const entry = candidates.length === 1 ? candidates[0] : confirmedDialogs.length === 1 ? confirmedDialogs[0] : null;
      if (!entry) continue;
      if (/^(?:Pin saved(?: to\b.*)?|Saved(?: to\b.*)?|(?:保存|采集|收藏)成功|已(?:成功)?(?:保存|采集|收藏)(?:到.*)?)[！!。.]?$/i.test(text)) deliver(entry);
      else if (/(?:保存|采集|收藏)失败|(?:failed|unable) to save/i.test(text)) finish(entry);
    }
  });
  const clear = () => { for (const entry of pending.values()) finish(entry); };
  window.addEventListener('pagehide', clear);
  window.addEventListener('popstate', clear);
  document.addEventListener('click', event => {
    if (!event.isTrusted || !(event.target instanceof Element)) return;
    const dialog = event.target.closest(dialogs);
    if (dialog) {
      const entry = [...pending.values()].reverse().find(item => item.dialog === dialog);
      if (entry) {
        const action = event.target.closest(`${buttons}, [role="option"], [role="menuitem"], .board-item, [data-test-id="board-row"]`);
        if (action && /^(取消|关闭|Cancel|Close)(?: dialog)?$/i.test(label(action))) finish(entry);
        else if (action) entry.confirmed = true;
        return;
      }
    }
    const button = event.target.closest(buttons);
    if (!button) return;
    if (!saveButton(button) || saved(button)) return;
    const card = button.closest('[data-test-id="pin"], [data-test-id="pinWrapper"], [data-test-id="pin-card"], .pin, .pin-card, article');
    const capture = globalThis.flowCloudImageSnapshot?.(button) || (!card && globalThis.flowCloudSnapshot?.());
    if (capture?.kind !== 'image' || !capture.image || pending.has(capture.url)) return;
    if (pending.size >= 16) finish(pending.values().next().value);
    const root = card || button.parentElement || button;
    const entry = { button, root, capture, pageURL: location.href, previousDialogs: new Set(document.querySelectorAll(dialogs)), confirmed: true };
    pending.set(capture.url, entry);
    entry.timeout = setTimeout(() => finish(entry), 90000);
    if (!observing) {
      observer.observe(document.body || document.documentElement, { attributes: true, attributeFilter: ['aria-pressed', 'aria-label'], childList: true, subtree: true, characterData: true });
      observing = true;
    }
    queueMicrotask(check);
  }, true);
})();

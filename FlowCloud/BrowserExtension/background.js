const host = "local.flowcloud.favorites";
const web = (url) => { try { const u = new URL(url); return /^https?:$/.test(u.protocol) && !u.username && !u.password; } catch { return false; } };
async function save(capture) {
  if (!capture || !web(capture.url)) return { ok: false, error: "仅支持网页链接" };
  if (capture.kind === 'image' && !web(capture.image)) return { ok: false, error: '页面未提供图片，请右键图片收藏到审美' };
  try {
    return await chrome.runtime.sendNativeMessage(host, capture);
  } catch {
    return { ok: false, error: "尚未连接流体云，请先运行安装网页收藏.command" };
  }
}
async function badge(tabId, result) {
  if (tabId == null) return;
  await chrome.action.setBadgeBackgroundColor({ tabId, color: result.ok ? "#237e6d" : "#b44747" });
  await chrome.action.setBadgeText({ tabId, text: result.ok ? (result.pending ? "…" : "✓") : "!" });
  await chrome.action.setTitle({ tabId, title: result.ok ? (result.pending ? "正在获取原图，请在审美查看进度" : "已收藏到流体云") : result.error });
  setTimeout(() => { chrome.action.setBadgeText({ tabId, text: "" }).catch(() => {}); }, 3000);
}
chrome.action.onClicked.addListener(async (tab) => {
  if (!web(tab.url) || tab.id == null) return;
  try {
    await chrome.scripting.executeScript({ target: { tabId: tab.id }, files: ["capture.js"] });
    const snapshots = await chrome.scripting.executeScript({ target: { tabId: tab.id }, func: () => globalThis.flowCloudSnapshot() });
    await badge(tab.id, await save(snapshots[0]?.result));
  } catch { await badge(tab.id, { ok: false, error: "此页面无法读取，请直接在流体云粘贴链接" }); }
});
chrome.bookmarks.onCreated.addListener(async (_, bookmark) => {
  if (!web(bookmark.url)) return;
  const result = await save({ id: crypto.randomUUID(), url: bookmark.url, title: (bookmark.title ?? "").slice(0, 240), summary: "", author: "" });
  const tabs = await chrome.tabs.query({ active: true, currentWindow: true });
  if (tabs[0]?.url === bookmark.url) await badge(tabs[0].id, result);
});
chrome.runtime.onMessage.addListener((message, sender, reply) => {
  if (!sender.tab || !web(sender.url)) return;
  const site = new URL(sender.url);
  const imageSite = (site.hostname === 'pinterest.com' || site.hostname.endsWith('.pinterest.com') || site.hostname === 'huaban.com' || site.hostname === 'www.huaban.com');
  if (message?.type === 'image-favorite') {
    if (!imageSite || message.capture?.kind !== 'image' || !web(message.capture.image)) return;
  } else if (message?.type !== 'site-favorite' || site.hostname !== 'www.xiaohongshu.com') return;
  const imageFromGrid = message.type === 'image-favorite' && message.pageURL === sender.url && web(message.capture?.url) &&
    new URL(message.capture.url).hostname.replace(/^www\./, '') === site.hostname.replace(/^www\./, '') && /^\/(pin|pins)\/\d+/.test(new URL(message.capture.url).pathname);
  if (message.capture?.url !== sender.url && !imageFromGrid) { reply({ ok: false, error: "页面已切换，请重试" }); return; }
  save(message.capture).then(result => {
    if (message.type === 'image-favorite' && !result.ok) badge(sender.tab.id, result).catch(() => {});
    reply(result);
  });
  return true;
});
chrome.runtime.onInstalled?.addListener(() => {
  chrome.contextMenus.create({ id: 'flowcloud-image', title: '收藏图片到流体云审美', contexts: ['image'] });
});
chrome.contextMenus?.onClicked.addListener(async (info, tab) => {
  if (info.menuItemId !== 'flowcloud-image' || !web(info.srcUrl) || !web(info.pageUrl)) return;
  const capture = { id: crypto.randomUUID(), url: info.pageUrl, title: (tab?.title ?? '图片').slice(0, 240), summary: '', author: '', kind: 'image', image: info.srcUrl };
  await badge(tab?.id, await save(capture));
});

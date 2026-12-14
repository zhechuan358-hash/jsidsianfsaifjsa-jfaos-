globalThis.flowCloudSnapshot = function () {
  const text = (selector, limit) => (document.querySelector(selector)?.textContent ?? "").trim().slice(0, limit);
  const meta = (name) => document.querySelector(`meta[property="${name}"], meta[name="${name}"]`)?.content ?? "";
  const isNote = location.hostname === "www.xiaohongshu.com" && /\/(explore|discovery\/item)\/[a-f0-9]{24}/i.test(location.pathname);
  const isImage = ((location.hostname === 'pinterest.com' || location.hostname.endsWith('.pinterest.com')) && /^\/pin\/\d+/.test(location.pathname)) || ((location.hostname === 'huaban.com' || location.hostname === 'www.huaban.com') && /^\/pins\/\d+/.test(location.pathname));
  const image = meta('og:image') || meta('twitter:image');
  return {
    id: crypto.randomUUID(), url: location.href,
    title: (isNote ? text("#detail-title", 240) : "") || (meta("og:title") || document.title).slice(0, 240),
    summary: (isNote ? text("#detail-desc", 8000) : "") || (meta("og:description") || meta("description")).slice(0, 8000),
    author: (isNote ? text(".author-container .username", 120) : "") || meta("author").slice(0, 120),
    ...(isImage ? { kind: 'image', image: image ? new URL(image, location.href).href : '' } : {})
  };
};

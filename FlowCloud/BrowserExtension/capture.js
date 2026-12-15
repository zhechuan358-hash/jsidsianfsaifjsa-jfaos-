globalThis.flowCloudImageSnapshot = function (target) {
  const pinURL = raw => {
    try {
      const url = new URL(raw, location.href);
      const site = url.hostname.replace(/^www\./, '');
      return /^https?:$/.test(url.protocol) && (((site === 'pinterest.com' || site.endsWith('.pinterest.com')) && /^\/pin\/\d+/.test(url.pathname)) || (site === 'huaban.com' && /^\/pins\/\d+/.test(url.pathname))) ? url.href : null;
    } catch { return null; }
  };
  let root = target;
  for (let depth = 0; root && depth < 16; depth++, root = root.parentElement) {
    const links = [...root.querySelectorAll('a[href]')].map(a => pinURL(a.href)).filter(Boolean);
    const sources = [...new Set(links)];
    if (sources.length > 1) break;
    const source = sources[0] || pinURL(location.href);
    const images = [...root.querySelectorAll('img')].filter(img => (img.currentSrc || img.src) &&
      (!img.width && !img.naturalWidth && !img.height && !img.naturalHeight || Math.max(img.width || img.naturalWidth || 0, img.height || img.naturalHeight || 0) >= 64));
    if (!source || !images.length) continue;
    images.sort((a, b) => (b.width || b.naturalWidth || 0) * (b.height || b.naturalHeight || 0) - (a.width || a.naturalWidth || 0) * (a.height || a.naturalHeight || 0));
    const image = images[0];
    return { id: crypto.randomUUID(), url: source, title: (image.alt || document.title || '图片').slice(0, 240), summary: '', author: '', kind: 'image', image: new URL(image.currentSrc || image.src, location.href).href };
  }
  return null;
};

globalThis.flowCloudSnapshot = function () {
  const text = (selector, limit) => (document.querySelector(selector)?.textContent ?? "").trim().slice(0, limit);
  const meta = (name) => document.querySelector(`meta[property="${name}"], meta[name="${name}"]`)?.content ?? "";
  const isNote = location.hostname === "www.xiaohongshu.com" && /\/(explore|discovery\/item)\/[a-f0-9]{24}/i.test(location.pathname);
  const isImage = ((location.hostname === 'pinterest.com' || location.hostname.endsWith('.pinterest.com')) && /^\/pin\/\d+/.test(location.pathname)) || ((location.hostname === 'huaban.com' || location.hostname === 'www.huaban.com') && /^\/pins\/\d+/.test(location.pathname));
  const mainImage = document.querySelector('[data-test-id="pin-closeup-image"] img, img[data-test-id="pin-closeup-image"], .main-image img, .pin-view img');
  const image = (isImage ? mainImage?.currentSrc || mainImage?.src : '') || meta('og:image') || meta('twitter:image');
  return {
    id: crypto.randomUUID(), url: location.href,
    title: (isNote ? text("#detail-title", 240) : "") || (meta("og:title") || document.title).slice(0, 240),
    summary: (isNote ? text("#detail-desc", 8000) : "") || (meta("og:description") || meta("description")).slice(0, 8000),
    author: (isNote ? text(".author-container .username", 120) : "") || meta("author").slice(0, 120),
    ...(isImage ? { kind: 'image', image: image ? new URL(image, location.href).href : '' } : {})
  };
};

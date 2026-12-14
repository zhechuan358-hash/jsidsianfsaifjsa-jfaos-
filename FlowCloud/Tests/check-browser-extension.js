// Exercise the extension events with isolated browser APIs; never touch real bookmarks.
const vm = require('node:vm');
const fs = require('node:fs');
const assert = require('node:assert/strict');
const { webcrypto } = require('node:crypto');
const path = require('node:path');
const base = path.join(__dirname, '..', 'BrowserExtension');
const handlers = {};
const sent = [];
const snapshot = { id: webcrypto.randomUUID(), url: 'https://example.org/read', title: '标题', summary: '正文', author: '' };
let reject = false;
const chrome = {
  contextMenus: { create: () => {}, onClicked: { addListener: fn => handlers.image = fn } },
  action: { onClicked: { addListener: (fn) => handlers.action = fn }, setBadgeBackgroundColor: async () => {}, setBadgeText: async () => {}, setTitle: async () => {} },
  scripting: { executeScript: async (args) => args.files ? [] : [{ result: snapshot }] },
  bookmarks: { onCreated: { addListener: (fn) => handlers.bookmark = fn } },
  tabs: { query: async () => [{ id: 1, url: snapshot.url }] },
  runtime: { onMessage: { addListener: (fn) => handlers.message = fn }, sendNativeMessage: async (_, capture) => { if (reject) throw Error('missing host'); sent.push(capture); return { ok: true }; } }
};
vm.runInNewContext(fs.readFileSync(path.join(base, 'background.js'), 'utf8'), { chrome, URL, crypto: webcrypto, setTimeout: () => {} });
(async () => {
  await handlers.action({ id: 1, url: snapshot.url });
  assert.equal(sent.length, 1);
  assert.equal(sent[0].summary, '正文');
  await handlers.bookmark('2', { url: snapshot.url, title: '书签' });
  assert.equal(sent.length, 2);
  await handlers.bookmark('3', { url: 'javascript:alert(1)' });
  assert.equal(sent.length, 2);
  const note = { ...snapshot, url: 'https://www.xiaohongshu.com/explore/507f1f77bcf86cd799439011' };
  const result = await new Promise(resolve => handlers.message({ type: 'site-favorite', capture: note }, { tab: { id: 1 }, url: note.url }, resolve));
  assert.equal(result.ok, true);
  assert.equal(sent.length, 3);
  let mismatch;
  handlers.message({ type: 'site-favorite', capture: note }, { tab: { id: 1 }, url: note.url + '?new' }, value => mismatch = value);
  assert.equal(mismatch.ok, false);
  reject = true;
  const failure = await new Promise(resolve => handlers.message({ type: 'site-favorite', capture: note }, { tab: { id: 1 }, url: note.url }, resolve));
  assert.equal(failure.ok, false);
  reject = false;
  const pin={...snapshot,url:'https://www.pinterest.com/pin/123/',kind:'image',image:'https://i.pinimg.com/1.jpg'};
  const pinResult=await new Promise(resolve=>handlers.message({type:'image-favorite',capture:pin},{tab:{id:1},url:pin.url},resolve));
  assert.equal(pinResult.ok,true);
  assert.equal(sent.at(-1).kind,'image');
  await handlers.bookmark('pin-bookmark',{url:pin.url,title:'网页书签'});
  assert.equal(sent.at(-1).kind,undefined,'Pin bookmarks must remain web favorites');
  await handlers.image({menuItemId:'flowcloud-image',srcUrl:pin.image,pageUrl:pin.url},{id:1,title:'作品'});
  assert.equal(sent.at(-1).kind,'image');
  assert.equal(sent.at(-1).image,pin.image);
  console.log('Image capture, independent bookmark routing and image context menu passed');
  console.log('Toolbar, new bookmarks, site capture, navigation races and unavailable host passed');
  let listener;
  let mutation;
  let timeout;
  let siteSaves = 0;
  let pressed = false;
  let match = true;
  const location = { href: note.url, pathname: '/explore/507f1f77bcf86cd799439011' };
  class Element {
    closest() { return match ? this : null; }
    getAttribute(name) { return name === 'aria-pressed' ? String(pressed) : ''; }
    querySelectorAll() { return []; }
  }
  const button = new Element();
  button.isConnected = true;
  button.textContent = '收藏';
  button.parentElement = button;
  const document = {
    addEventListener: (_, fn) => listener = fn,
    createElement: () => ({ style: {}, remove() {}, attachShadow: () => ({ append() {} }) }),
    documentElement: { append() {} }
  };
  class MutationObserver { constructor(fn) { mutation = fn; } observe() {} disconnect() {} }
  vm.runInNewContext(fs.readFileSync(path.join(base, 'site.js'), 'utf8'), {
    Element, document, location, MutationObserver, queueMicrotask,
    flowCloudSnapshot: () => note,
    setTimeout: (fn, ms) => { if (ms === 4000) timeout = fn; }, clearTimeout() {},
    chrome: { runtime: { sendMessage: async () => { siteSaves++; return { ok: true }; } } }
  });
  listener({ isTrusted: true, target: button });
  assert.equal(siteSaves, 0, 'A click alone must not save');
  pressed = true;
  mutation();
  await Promise.resolve();
  assert.equal(siteSaves, 1);
  listener({ isTrusted: true, target: button });
  assert.equal(siteSaves, 1, 'Unsave clicks must not save');
  pressed = false;
  listener({ isTrusted: true, target: button });
  timeout();
  assert.equal(siteSaves, 1, 'A failed website save must not save locally');
  listener({ isTrusted: true, target: button });
  location.href += '?changed';
  pressed = true;
  mutation();
  assert.equal(siteSaves, 1, 'Navigation must cancel a pending save');
  match = false;
  listener({ isTrusted: true, target: button });
  assert.equal(siteSaves, 1);
  console.log('Site confirmation, unsave clicks, failed saves, page changes and unrelated clicks passed');
})().catch(error => { console.error(error); process.exitCode = 1; });

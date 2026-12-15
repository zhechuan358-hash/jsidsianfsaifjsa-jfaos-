// Requires jsdom and @sinonjs/fake-timers; uses real DOM mutation delivery.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { JSDOM } = require('jsdom');
const FakeTimers = require('@sinonjs/fake-timers');
const base = path.join(__dirname, '..', 'BrowserExtension');
let cases = 0;
async function scenario(site, run) {
  const dom = new JSDOM('<body></body>', { url: site, runScripts: 'outside-only' });
  const w = dom.window;
  const clock = FakeTimers.withGlobal(w).install({ toFake: ['setTimeout', 'clearTimeout', 'Date'] });
  const captures = [];
  let click;
  const add = w.document.addEventListener.bind(w.document);
  w.document.addEventListener = (name, handler, options) => {
    if (name === 'click') click = handler;
    return add(name, handler, options);
  };
  w.chrome = { runtime: { sendMessage: async message => { captures.push(message); return { ok: true }; } } };
  for (const file of ['capture.js', 'image-site.js']) w.eval(fs.readFileSync(path.join(base, file), 'utf8'));
  const card = (id, label = 'Save') => {
    const huaban = site.includes('huaban.com');
    const article = w.document.createElement('article');
    article.dataset.testId = 'pin';
    article.innerHTML = `<a href="/${huaban ? 'pins' : 'pin'}/${id}/"><img src="https://${huaban ? 'gd-hbimg.huaban.com' : 'i.pinimg.com'}/${id}.jpg" width="236" height="350" alt="图片 ${id}"></a><div><button>${label}</button></div>`;
    w.document.body.append(article);
    return article.querySelector('button');
  };
  const press = (node, trusted = true) => click({ target: node, isTrusted: trusted });
  const saved = node => { node.textContent = site.includes('huaban') ? '已采集' : 'Saved'; node.setAttribute('aria-pressed', 'true'); };
  const flush = async (ms = 200) => { await clock.tickAsync(ms); };
  const notice = text => { const n = w.document.createElement('div'); n.setAttribute('role', 'status'); n.textContent = text; w.document.body.append(n); return n; };
  try { await run({ w, captures, card, press, saved, flush, notice }); cases++; }
  finally { w.dispatchEvent(new w.Event('pagehide')); clock.uninstall(); w.close(); }
}
(async () => {
  await scenario('https://www.pinterest.com/designer/board/', async ({ captures, card, press, saved, flush }) => {
    const a = card('111'), b = card('222');
    press(a); press(b);
    assert.equal(captures.length, 0, 'Clicking alone imported an unsaved image');
    saved(a); await flush();
    saved(b); await flush();
    assert.deepEqual(captures.map(x => new URL(x.capture.url).pathname), ['/pin/111/', '/pin/222/']);
    assert.equal(captures[0].capture.image, 'https://i.pinimg.com/111.jpg');
    await flush(); assert.equal(captures.length, 2, 'Repeated mutations duplicated a save');
  });
  await scenario('https://huaban.com/boards/123/', async ({ w, captures, card, press, flush, notice }) => {
    const a = card('333', '采集'); press(a); await flush(5500);
    const dialog = w.document.createElement('div'); dialog.setAttribute('role', 'dialog');
    dialog.innerHTML = '<button>设计参考画板</button><button>采集</button>';
    w.document.body.append(dialog); await flush(1);
    press(dialog.querySelectorAll('button')[0]);
    press(dialog.querySelectorAll('button')[1]);
    dialog.remove(); notice('采集成功'); await flush();
    assert.equal(captures.length, 1, 'Choosing a board after four seconds lost the save');
    assert.equal(captures[0].capture.url, 'https://huaban.com/pins/333/');
    const b = card('444', '转采'); press(b);
    notice('已采集到设计画板'); await flush();
    assert.equal(captures.length, 2, 'The second Huaban collection was lost');
  });
  await scenario('https://huaban.com/boards/123/', async ({ w, captures, card, press, flush, notice }) => {
    press(card('555', '采集'));
    const dialog = w.document.createElement('div'); dialog.setAttribute('role', 'dialog');
    dialog.innerHTML = '<button>取消</button>'; w.document.body.append(dialog); await flush(1);
    press(dialog.querySelector('button')); dialog.remove(); notice('采集成功'); await flush();
    assert.equal(captures.length, 0, 'Cancelled collection imported an image');
  });
  await scenario('https://www.pinterest.com/board/', async ({ captures, card, press, saved, flush, notice }) => {
    const a = card('666'); press(a); saved(a); notice('Failed to save'); await flush();
    assert.equal(captures.length, 0, 'Failure did not cancel an optimistic Saved state');
    a.textContent = 'Save'; a.setAttribute('aria-pressed', 'false'); press(a); saved(a); await flush();
    assert.equal(captures.length, 1, 'A failed save prevented retry');
  });
  await scenario('https://www.pinterest.com/board/', async ({ w, captures, card, press, saved, flush }) => {
    const a = card('777'); press(a);
    const next = a.cloneNode(true); a.replaceWith(next); saved(next); await flush();
    assert.equal(captures.length, 1, 'React button replacement lost confirmation');
    const b = card('888'); press(b);
    w.history.pushState({}, '', '/another-board/'); saved(b); await flush();
    assert.equal(captures.length, 1, 'A stale SPA capture was accepted');
  });
  await scenario('https://www.pinterest.com/pin/999/', async ({ w, captures, card, press, saved, flush }) => {
    const a = card('1000');
    const second = w.document.createElement('a'); second.href = '/pin/1001/'; a.closest('article').append(second);
    press(a); saved(a); await flush();
    assert.equal(captures.length, 0, 'An ambiguous card imported the page hero instead');
    const b = card('1002'); press(b, false); saved(b); await flush();
    assert.equal(captures.length, 0, 'An untrusted click imported an image');
  });
  await scenario('https://www.pinterest.com/board/', async ({ captures, card, press, saved, flush }) => {
    const buttons = Array.from({ length: 12 }, (_, i) => card(String(2000 + i)));
    for (const button of buttons) press(button);
    for (const button of buttons.toReversed()) saved(button);
    await flush();
    assert.equal(new Set(captures.map(x => x.capture.url)).size, 12, 'Concurrent saves cancelled each other');
    assert.equal(new Set(captures.map(x => x.capture.id)).size, 12);
  });
  await scenario('https://www.pinterest.com/board/', async ({ w, captures, card, press, flush, notice }) => {
    press(card('3000')); press(card('3001')); notice('Saved'); await flush();
    assert.equal(captures.length, 0, 'An ambiguous global toast was assigned to the wrong image');
    w.dispatchEvent(new w.Event('pagehide'));
    notice('Saved'); await flush(); assert.equal(captures.length, 0);
  });
  await scenario('https://www.pinterest.com/pin/4000/', async ({ w, captures, card, press, saved, flush }) => {
    const dialog = w.document.createElement('div'); dialog.setAttribute('role', 'dialog'); w.document.body.append(dialog);
    const button = card('4000'); dialog.append(button.closest('article'));
    press(button); saved(button); await flush();
    assert.equal(captures.length, 1, 'Saving inside an existing pin modal was ignored');
  });
  await scenario('https://huaban.com/boards/123/', async ({ w, captures, card, press, flush, notice }) => {
    press(card('5000', '采集'));
    const dialog = w.document.createElement('div'); dialog.setAttribute('role', 'dialog');
    dialog.innerHTML = '<div role="option">交互参考</div>'; w.document.body.append(dialog); await flush(1);
    press(dialog.querySelector('[role="option"]')); dialog.remove(); notice('采集成功'); await flush();
    assert.equal(captures.length, 1, 'A board option without a button lost confirmation');
  });
  console.log(`${cases} real-DOM scenarios passed: consecutive saves, board selection, cancellation, failure/retry, replacement, SPA navigation, ambiguous images and 12 concurrent captures.`);
})().catch(error => { console.error(error); process.exitCode = 1; });

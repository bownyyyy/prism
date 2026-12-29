/** Native transports have no access to arbitrary OS operations. Grant only named methods. */
const windows = globalThis.chrome?.webview;
const android = globalThis.PrismPlatform;
export const native = android ? 'android' : windows ? 'windows' : null;
const pending = new Map();
let serial = 0;
function receive({ id, result, error, event }) {
  if (event === 'window') {
    window.dispatchEvent(new CustomEvent('prism:window', { detail: result }));
    return;
  }
  if (event === 'capture') {
    window.dispatchEvent(new Event('prism:capture'));
    return;
  }
  const entry = pending.get(id);
  if (!entry) return;
  pending.delete(id);
  clearTimeout(entry.timer);
  if (error) entry.reject(new Error(error));
  else entry.resolve(result);
}
if (windows) windows.addEventListener('message', e => receive(e.data));
if (android) Object.defineProperty(window, '__prismReply', { value: receive });

export async function call(method, args = {}) {
  // JSON values stay opaque to native serializers, including dates and custom keys.
  if (method === 'load') {
    const entries = await send(method, {});
    return Object.fromEntries(entries.map(([key, text]) => [key, JSON.parse(text)]));
  }
  if (method === 'commit') {
    const entries = Object.entries(args.put ?? {}).map(([key, value]) => {
      const text = JSON.stringify(value);
      if (text === undefined) throw new TypeError('不能保存空值');
      return [key, text];
    });
    return send(method, { entries, remove: args.remove ?? [] });
  }
  return send(method, args);
}

function send(method, args) {
  if (!native) return Promise.reject(new Error('需要使用已安装的 Prism'));
  const id = ++serial;
  return new Promise((resolve, reject) => {
    const timer = setTimeout(() => {
      pending.delete(id);
      reject(new Error('设备还没有确认，请检查后再试'));
    }, 120000);
    pending.set(id, { resolve, reject, timer });
    try {
      const request = { id, method, args };
      if (android) android.post(JSON.stringify(request));
      else windows.postMessage(request);
    } catch (error) {
      clearTimeout(timer);
      pending.delete(id);
      reject(error);
    }
  });
}


// Keep native system bars and the desktop corner in sync with the chosen palette.
if (native && typeof document !== 'undefined') {
  const media = matchMedia('(prefers-color-scheme: dark)');
  function syncAppearance() {
    const mode = document.documentElement.dataset.theme;
    const dark = mode === 'dark' || (mode !== 'light' && media.matches);
    call('appearance', { theme: dark ? 'dark' : 'light' }).catch(() => {});
  }
  new MutationObserver(syncAppearance).observe(document.documentElement,
    { attributes: true, attributeFilter: ['data-theme'] });
  media.addEventListener('change', syncAppearance);
  syncAppearance();
}

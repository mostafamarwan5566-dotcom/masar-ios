(() => {
  'use strict';

  const TEXT_SELECTOR = '.raw-card__text';
  const CARD_SELECTOR = '.raw-card';
  const TITLE_MARKER = 'Valeria Card Market';
  const STATE_KEY = 'valeria_state';
  const SETTINGS_KEY = 'valeria_settings';
  const DEBOUNCE_MS = 900;

  let autoCopy = true;
  let lastSnapshot = '';
  let debounceTimer = null;
  let toastEl = null;
  let toastTimer = null;

  const isTargetPage = () =>
    document.title.indexOf(TITLE_MARKER) !== -1 ||
    !!document.querySelector(TEXT_SELECTOR) ||
    !!document.querySelector(CARD_SELECTOR);

  const collectCards = () => {
    const out = [];
    const nodes = document.querySelectorAll(TEXT_SELECTOR);
    for (let i = 0; i < nodes.length; i++) {
      const value = (nodes[i].textContent || '').trim();
      if (value) out.push(value);
    }
    return out;
  };

  const toast = (message, ok) => {
    if (!document.documentElement) return;
    if (!toastEl) {
      toastEl = document.createElement('div');
      toastEl.setAttribute('data-valeria-toast', '1');
      toastEl.style.cssText =
        'position:fixed;right:16px;bottom:16px;z-index:2147483647;' +
        'background:#065f46;color:#f9fafb;padding:10px 14px;border-radius:8px;' +
        'font:13px/1.45 system-ui,Segoe UI,Arial,sans-serif;max-width:340px;' +
        'box-shadow:0 8px 24px rgba(0,0,0,.35);pointer-events:none;' +
        'direction:ltr;text-align:left;';
      document.documentElement.appendChild(toastEl);
    }
    toastEl.textContent = message;
    toastEl.style.background = ok === false ? '#7f1d1d' : '#065f46';
    toastEl.style.display = 'block';
    clearTimeout(toastTimer);
    toastTimer = setTimeout(() => {
      if (toastEl) toastEl.style.display = 'none';
    }, 3200);
  };

  const copyText = async (text) => {
    try {
      if (navigator.clipboard && navigator.clipboard.writeText) {
        await navigator.clipboard.writeText(text);
        return true;
      }
    } catch (err) {
      /* fall through to execCommand */
    }
    try {
      const ta = document.createElement('textarea');
      ta.value = text;
      ta.setAttribute('readonly', '');
      ta.style.cssText = 'position:fixed;top:0;left:0;width:1px;height:1px;opacity:0;border:0;padding:0;';
      const host = document.body || document.documentElement;
      host.appendChild(ta);
      ta.focus();
      ta.select();
      ta.setSelectionRange(0, ta.value.length);
      const ok = document.execCommand('copy');
      ta.remove();
      return ok;
    } catch (err) {
      return false;
    }
  };

  const scrape = async (manual) => {
    const lines = collectCards();
    if (!lines.length) {
      if (manual) toast('No raw-card rows found on this page.', false);
      return { ok: false, count: 0, text: '' };
    }

    const text = lines.join('\n');
    const changed = text !== lastSnapshot;
    if (!changed && !manual) {
      return { ok: true, count: lines.length, text, unchanged: true };
    }

    lastSnapshot = text;
    chrome.storage.local.set({
      [STATE_KEY]: {
        count: lines.length,
        text,
        url: location.href,
        title: document.title,
        time: Date.now()
      }
    });

    const plural = lines.length === 1 ? 'card' : 'cards';
    if (autoCopy || manual) {
      const copied = await copyText(text);
      toast(
        copied
          ? 'Copied ' + lines.length + ' ' + plural + ' to clipboard'
          : 'Found ' + lines.length + ' ' + plural + ' but clipboard copy failed',
        copied
      );
    } else {
      toast('Captured ' + lines.length + ' ' + plural + ' (auto-copy is off)', true);
    }

    return { ok: true, count: lines.length, text };
  };

  const scheduleScrape = () => {
    if (!isTargetPage()) return;
    clearTimeout(debounceTimer);
    debounceTimer = setTimeout(() => {
      scrape(false);
    }, DEBOUNCE_MS);
  };

  const observer = new MutationObserver(scheduleScrape);

  const start = () => {
    observer.observe(document.documentElement, {
      childList: true,
      subtree: true,
      characterData: true
    });
    scheduleScrape();
  };

  if (document.documentElement) {
    start();
  } else {
    document.addEventListener('DOMContentLoaded', start, { once: true });
  }

  chrome.runtime.onMessage.addListener((message, sender, sendResponse) => {
    if (!message || typeof message.type !== 'string') return undefined;

    if (message.type === 'VALERIA_RESCAN') {
      scrape(true).then(sendResponse);
      return true;
    }

    if (message.type === 'VALERIA_STATE') {
      const lines = collectCards();
      sendResponse({
        ok: true,
        target: isTargetPage(),
        count: lines.length,
        text: lines.join('\n'),
        autoCopy
      });
      return undefined;
    }

    if (message.type === 'VALERIA_SET_AUTOCOPY') {
      autoCopy = !!message.value;
      chrome.storage.local.set({ [SETTINGS_KEY]: { autoCopy } });
      sendResponse({ autoCopy });
      return undefined;
    }

    return undefined;
  });

  chrome.storage.local.get([SETTINGS_KEY], (result) => {
    const settings = result && result[SETTINGS_KEY];
    if (settings && typeof settings.autoCopy === 'boolean') {
      autoCopy = settings.autoCopy;
    }
  });

  chrome.storage.onChanged.addListener((changes, area) => {
    if (area === 'local' && changes[SETTINGS_KEY] && changes[SETTINGS_KEY].newValue) {
      autoCopy = changes[SETTINGS_KEY].newValue.autoCopy !== false;
    }
  });
})();

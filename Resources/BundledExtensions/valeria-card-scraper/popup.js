'use strict';

const $ = (id) => document.getElementById(id);

let activeTabId = null;

const setStatus = (text, cls) => {
  const el = $('status');
  el.textContent = text || '';
  el.className = 'status' + (cls ? ' ' + cls : '');
};

const renderText = (text) => {
  const value = text || '';
  $('out').value = value;
  const count = value ? value.split('\n').length : 0;
  $('count').textContent = count + (count === 1 ? ' card' : ' cards');
  return count;
};

const sendToTab = (message, callback) => {
  if (activeTabId === null) {
    callback(null, 'No active tab');
    return;
  }
  chrome.tabs.sendMessage(activeTabId, message, (response) => {
    if (chrome.runtime.lastError) {
      callback(null, chrome.runtime.lastError.message);
    } else {
      callback(response || null, null);
    }
  });
};

document.addEventListener('DOMContentLoaded', () => {
  chrome.storage.local.get(['valeria_state', 'valeria_settings'], (result) => {
    if (result && result.valeria_state) {
      renderText(result.valeria_state.text);
    }
    const settings = result && result.valeria_settings;
    $('autoCopy').checked = !settings || settings.autoCopy !== false;
  });

  chrome.tabs.query({ active: true, currentWindow: true }, (tabs) => {
    const tab = tabs && tabs[0];
    if (!tab) {
      setStatus('No active tab.', 'err');
      return;
    }
    activeTabId = tab.id;

    sendToTab({ type: 'VALERIA_STATE' }, (response, error) => {
      if (error || !response) {
        setStatus('Extension script not reachable on this tab. Open the Valeria Card Market page and reload it.', 'err');
        return;
      }
      if (!response.target) {
        setStatus('This tab is not the Valeria Card Market page.', 'err');
        return;
      }
      if (response.text) renderText(response.text);
      if (response.count) {
        setStatus('Detected ' + response.count + ' card(s) on the page.', 'ok');
      } else {
        setStatus('Page detected, waiting for card rows...', '');
      }
    });
  });

  $('copyBtn').addEventListener('click', async () => {
    const text = $('out').value;
    if (!text) {
      setStatus('Nothing to copy yet.', 'err');
      return;
    }
    try {
      await navigator.clipboard.writeText(text);
      setStatus('Copied ' + text.split('\n').length + ' line(s) to the clipboard.', 'ok');
    } catch (error) {
      setStatus('Clipboard write failed: ' + error.message, 'err');
    }
  });

  $('rescanBtn').addEventListener('click', () => {
    setStatus('Scanning the page...');
    sendToTab({ type: 'VALERIA_RESCAN' }, (response, error) => {
      if (error || !response) {
        setStatus(error || 'No response from the page.', 'err');
        return;
      }
      if (!response.count) {
        setStatus('No raw-card rows found on this page.', 'err');
        return;
      }
      renderText(response.text);
      setStatus('Re-scanned: ' + response.count + ' card(s) copied.', 'ok');
    });
  });

  $('downloadBtn').addEventListener('click', () => {
    const text = $('out').value;
    if (!text) {
      setStatus('Nothing to download yet.', 'err');
      return;
    }
    const blob = new Blob([text + '\n'], { type: 'text/plain;charset=utf-8' });
    const url = URL.createObjectURL(blob);
    const link = document.createElement('a');
    link.href = url;
    link.download = 'valeria-cards-' + new Date().toISOString().replace(/[:.]/g, '-') + '.txt';
    link.click();
    setTimeout(() => URL.revokeObjectURL(url), 5000);
  });

  $('autoCopy').addEventListener('change', () => {
    const value = $('autoCopy').checked;
    chrome.storage.local.set({ valeria_settings: { autoCopy: value } });
    sendToTab({ type: 'VALERIA_SET_AUTOCOPY', value }, () => {});
    setStatus('Auto-copy ' + (value ? 'enabled' : 'disabled') + '.');
  });
});

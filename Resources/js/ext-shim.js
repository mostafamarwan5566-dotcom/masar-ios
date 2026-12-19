(function () {
  'use strict';
  if (window.__masarExtInstalled) return;
  window.__masarExtInstalled = true;

  var cfg = window.__masarExtConfig || {};
  var EXT_ID = cfg.id || '';
  var CONTEXT = cfg.context || 'content';
  var MANIFEST = cfg.manifest || {};
  var handler = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.masarExt;

  function nativeCall(method, params) {
    if (!handler) {
      return Promise.resolve({ error: { message: 'Native bridge unavailable' } });
    }
    try {
      return Promise.resolve(handler.postMessage({
        extId: EXT_ID,
        context: CONTEXT,
        method: method,
        params: params || {}
      })).then(function (reply) {
        if (reply && reply.error) {
          var err = new Error(reply.error.message || String(reply.error));
          err.__chrome = true;
          throw err;
        }
        return reply ? reply.result : undefined;
      });
    } catch (e) {
      return Promise.resolve().then(function () {
        var err = new Error(String(e && e.message ? e.message : e));
        err.__chrome = true;
        throw err;
      });
    }
  }

  function makeEvent() {
    var listeners = [];
    return {
      addListener: function (fn) {
        if (typeof fn === 'function' && listeners.indexOf(fn) === -1) listeners.push(fn);
      },
      removeListener: function (fn) {
        var i = listeners.indexOf(fn);
        if (i >= 0) listeners.splice(i, 1);
      },
      hasListener: function (fn) { return listeners.indexOf(fn) !== -1; },
      _listeners: listeners,
      _emit: function () {
        var args = arguments;
        listeners.slice().forEach(function (fn) {
          try { fn.apply(null, args); } catch (e) { console.error(e); }
        });
      }
    };
  }

  var runtime = {
    id: EXT_ID,
    lastError: null,
    getManifest: function () { return JSON.parse(JSON.stringify(MANIFEST)); },
    getURL: function (path) {
      return 'masar-ext://' + EXT_ID + '/' + String(path == null ? '' : path).replace(/^\/+/, '');
    },
    onMessage: makeEvent(),
    onInstalled: makeEvent(),
    onStartup: makeEvent(),
    onConnect: makeEvent(),
    onSuspend: makeEvent()
  };

  function callbackify(promise, cb) {
    if (typeof cb === 'function') {
      promise.then(function (value) {
        setTimeout(function () {
          runtime.lastError = null;
          cb(value);
        }, 0);
      }, function (err) {
        setTimeout(function () {
          runtime.lastError = { message: err && err.message ? err.message : String(err) };
          try { cb(undefined); } finally { runtime.lastError = null; }
        }, 0);
      });
      return undefined;
    }
    return promise;
  }

  function normalizeKeys(keys) {
    var defaults = null;
    var list = null;
    if (keys === null || keys === undefined) {
      list = null;
    } else if (typeof keys === 'string') {
      list = [keys];
    } else if (Array.isArray(keys)) {
      list = keys.map(String);
    } else if (typeof keys === 'object') {
      defaults = keys;
      list = Object.keys(keys);
    }
    return { defaults: defaults, list: list };
  }

  function makeStorageArea(area) {
    return {
      get: function (keys, cb) {
        if (typeof keys === 'function') { cb = keys; keys = null; }
        var norm = normalizeKeys(keys);
        var p = nativeCall('storage.get', { area: area, keys: norm.list }).then(function (res) {
          var data = (res && res.data) || {};
          if (norm.defaults) {
            var out = {};
            Object.keys(norm.defaults).forEach(function (k) {
              out[k] = Object.prototype.hasOwnProperty.call(data, k) ? data[k] : norm.defaults[k];
            });
            return out;
          }
          return data;
        });
        return callbackify(p, cb);
      },
      set: function (items, cb) {
        return callbackify(nativeCall('storage.set', { area: area, items: items || {} }).then(function () {
          return undefined;
        }), cb);
      },
      remove: function (keys, cb) {
        var norm = normalizeKeys(keys);
        return callbackify(nativeCall('storage.remove', { area: area, keys: norm.list || [] }).then(function () {
          return undefined;
        }), cb);
      },
      clear: function (cb) {
        return callbackify(nativeCall('storage.clear', { area: area }).then(function () {
          return undefined;
        }), cb);
      }
    };
  }

  var storage = {
    local: makeStorageArea('local'),
    sync: makeStorageArea('sync'),
    session: makeStorageArea('session'),
    onChanged: makeEvent()
  };

  function dispatchRuntimeMessage(payload) {
    var message = payload.message;
    var sender = payload.sender || {};
    var requestId = payload.requestId;
    var responded = false;

    function sendResponse(resp) {
      if (responded) return;
      responded = true;
      var value = resp === undefined ? null : resp;
      nativeCall('messageResponse', { requestId: requestId, response: value, handled: true }).catch(function () {});
    }

    var asyncWanted = false;
    var list = runtime.onMessage._listeners.slice();
    for (var i = 0; i < list.length; i++) {
      try {
        var r = list[i](message, sender, sendResponse);
        if (r === true) {
          asyncWanted = true;
        } else if (r && typeof r.then === 'function') {
          asyncWanted = true;
          r.then(function (v) { if (v !== undefined) sendResponse(v); }, function () {});
        }
      } catch (e) {
        console.error(e);
      }
      if (responded) break;
    }

    if (!responded && !asyncWanted) {
      nativeCall('messageResponse', {
        requestId: requestId,
        response: null,
        handled: list.length > 0
      }).catch(function () {});
    }
  }

  runtime.sendMessage = function () {
    var args = Array.prototype.slice.call(arguments);
    var cb = typeof args[args.length - 1] === 'function' ? args.pop() : null;
    if (args.length >= 2 && typeof args[0] === 'string' && args[0] === EXT_ID) args.shift();
    var message = args.length ? args[0] : undefined;
    return callbackify(nativeCall('runtime.sendMessage', { message: message }).then(function (res) {
      return res ? res.response : undefined;
    }), cb);
  };

  runtime.getPlatformInfo = function (cb) {
    return callbackify(Promise.resolve({ os: 'ios', arch: 'arm64', nacl_arch: 'arm' }), cb);
  };

  var tabs = {
    query: function (queryInfo, cb) {
      if (typeof queryInfo === 'function') { cb = queryInfo; queryInfo = {}; }
      return callbackify(nativeCall('tabs.query', { query: queryInfo || {} }).then(function (res) {
        return (res && res.tabs) || [];
      }), cb);
    },
    get: function (tabId, cb) {
      return callbackify(nativeCall('tabs.get', { tabId: tabId }).then(function (res) {
        return res && res.tab;
      }), cb);
    },
    sendMessage: function (tabId, message, options, cb) {
      if (typeof options === 'function') { cb = options; options = {}; }
      return callbackify(nativeCall('tabs.sendMessage', {
        tabId: tabId,
        message: message,
        options: options || {}
      }).then(function (res) {
        return res ? res.response : undefined;
      }), cb);
    },
    create: function (props, cb) {
      if (typeof props === 'function') { cb = props; props = {}; }
      return callbackify(nativeCall('tabs.create', { props: props || {} }).then(function (res) {
        return res && res.tab;
      }), cb);
    },
    update: function (tabId, props, cb) {
      if (typeof props === 'function') { cb = props; props = {}; }
      return callbackify(nativeCall('tabs.update', { tabId: tabId, props: props || {} }).then(function (res) {
        return res && res.tab;
      }), cb);
    },
    executeScript: function (tabId, details, cb) {
      if (typeof tabId === 'object' && tabId !== null) {
        cb = details;
        details = tabId;
        tabId = undefined;
      }
      if (typeof details === 'function') { cb = details; details = {}; }
      details = details || {};
      var target = {};
      if (tabId !== undefined && tabId !== null) target.tabId = tabId;
      if (details.allFrames) target.allFrames = true;
      var injection = { target: target };
      if (details.file) injection.files = [details.file];
      if (details.code) injection.func = details.code;
      return callbackify(nativeCall('scripting.executeScript', injection).then(function (res) {
        var results = (res && res.results) || [];
        return results.map(function (r) { return r ? r.result : undefined; });
      }), cb);
    },
    onUpdated: makeEvent(),
    onActivated: makeEvent(),
    onRemoved: makeEvent(),
    onCreated: makeEvent()
  };

  function makeAction() {
    return {
      setTitle: function (details, cb) {
        return callbackify(nativeCall('action.setTitle', details || {}).then(function () { return undefined; }), cb);
      },
      getTitle: function (details, cb) {
        return callbackify(nativeCall('action.getTitle', details || {}).then(function (res) { return (res && res.title) || ''; }), cb);
      },
      setBadgeText: function (details, cb) {
        return callbackify(nativeCall('action.setBadgeText', details || {}).then(function () { return undefined; }), cb);
      },
      setBadgeBackgroundColor: function (details, cb) {
        return callbackify(nativeCall('action.setBadgeBackgroundColor', details || {}).then(function () { return undefined; }), cb);
      },
      setIcon: function (details, cb) {
        return callbackify(nativeCall('action.setIcon', details || {}).then(function () { return undefined; }), cb);
      },
      onClicked: makeEvent()
    };
  }

  var action = makeAction();

  var scripting = {
    executeScript: function (injection, cb) {
      var p = nativeCall('scripting.executeScript', injection || {}).then(function (res) {
        return (res && res.results) || [];
      });
      return callbackify(p, cb);
    }
  };

  var windows = {
    getCurrent: function (cb) { return callbackify(Promise.resolve({ id: 1, focused: true }), cb); },
    getAll: function (cb) { return callbackify(Promise.resolve([{ id: 1, focused: true }]), cb); },
    onFocusChanged: makeEvent()
  };

  var i18n = {
    getMessage: function (key) {
      if (MANIFEST && MANIFEST.__messages && Object.prototype.hasOwnProperty.call(MANIFEST.__messages, key)) {
        return MANIFEST.__messages[key];
      }
      return '';
    },
    getUILanguage: function () { return (navigator.language || 'en'); }
  };

  var permissions = {
    contains: function (perms, cb) { return callbackify(Promise.resolve(true), cb); },
    request: function (perms, cb) { return callbackify(Promise.resolve(true), cb); },
    remove: function (perms, cb) { return callbackify(Promise.resolve(true), cb); },
    getAll: function (cb) { return callbackify(Promise.resolve({ permissions: [], origins: [] }), cb); }
  };

  var alarms = {
    create: function () {},
    clear: function (name, cb) { return callbackify(Promise.resolve(true), cb); },
    clearAll: function (cb) { return callbackify(Promise.resolve(true), cb); },
    get: function (name, cb) { return callbackify(Promise.resolve(undefined), cb); },
    getAll: function (cb) { return callbackify(Promise.resolve([]), cb); },
    onAlarm: makeEvent()
  };

  var notifications = {
    create: function (id, options, cb) {
      if (typeof id === 'object') { options = id; id = (options && options.id) || 'masar-notification'; }
      if (typeof options === 'function') { cb = options; }
      return callbackify(Promise.resolve(String(id || 'masar-notification')), cb);
    },
    clear: function (id, cb) { return callbackify(Promise.resolve(true), cb); },
    onClicked: makeEvent(),
    onClosed: makeEvent()
  };

  var contextMenus = {
    create: function () {},
    update: function () {},
    remove: function () {},
    removeAll: function (cb) { if (typeof cb === 'function') setTimeout(function () { cb(); }, 0); },
    onClicked: makeEvent()
  };

  var chromeObj = {
    runtime: runtime,
    storage: storage,
    tabs: tabs,
    action: action,
    browserAction: action,
    pageAction: action,
    scripting: scripting,
    windows: windows,
    i18n: i18n,
    permissions: permissions,
    alarms: alarms,
    notifications: notifications,
    contextMenus: contextMenus,
    extension: {
      getURL: function (p) { return runtime.getURL(p); },
      getViews: function () { return []; },
      isAllowedIncognitoAccess: function (cb) { return callbackify(Promise.resolve(false), cb); }
    }
  };

  window.chrome = window.chrome || {};
  Object.keys(chromeObj).forEach(function (key) {
    try { window.chrome[key] = chromeObj[key]; } catch (e) {}
  });
  try { if (!window.browser) window.browser = window.chrome; } catch (e) {}

  // Clipboard bridging: lets extensions copy even without a user gesture or
  // in non-secure contexts, by routing to the native pasteboard.
  try {
    var clipboard = {
      writeText: function (text) {
        return nativeCall('clipboard.write', { text: String(text == null ? '' : text) }).then(function () {
          return undefined;
        });
      },
      readText: function () {
        return nativeCall('clipboard.read', {}).then(function (res) {
          return (res && res.text) || '';
        });
      }
    };
    var clipAttached = false;
    try {
      Object.defineProperty(navigator, 'clipboard', { value: clipboard, configurable: true });
      clipAttached = navigator.clipboard === clipboard;
    } catch (e1) {}
    if (!clipAttached) {
      try {
        Object.defineProperty(Navigator.prototype, 'clipboard', {
          get: function () { return clipboard; },
          configurable: true
        });
        clipAttached = navigator.clipboard === clipboard;
      } catch (e2) {}
    }
    if (!clipAttached) {
      try { navigator.clipboard.writeText = clipboard.writeText; } catch (e3) {}
    }
  } catch (e) {}

  // Fallback for document.execCommand('copy'): grab the current selection (or
  // the active textarea/input selection) and copy it through the native bridge.
  try {
    var originalExecCommand = document.execCommand ? document.execCommand.bind(document) : null;
    document.execCommand = function (command) {
      if (String(command).toLowerCase() === 'copy') {
        var text = '';
        try {
          var active = document.activeElement;
          if (active && (active.tagName === 'TEXTAREA' || active.tagName === 'INPUT') &&
              typeof active.value === 'string' &&
              typeof active.selectionStart === 'number') {
            text = active.value.substring(active.selectionStart, active.selectionEnd);
          }
          if (!text) {
            var sel = window.getSelection ? window.getSelection() : null;
            if (sel) text = String(sel);
          }
        } catch (e) {}
        if (text) {
          nativeCall('clipboard.write', { text: text }).catch(function () {});
          return true;
        }
      }
      return originalExecCommand ? originalExecCommand.apply(document, arguments) : false;
    };
  } catch (e) {}

  window.__masarExtDispatch = function (payload) {
    if (!payload || typeof payload !== 'object') return;
    switch (payload.type) {
      case 'runtimeMessage':
        dispatchRuntimeMessage(payload);
        break;
      case 'storageChanged':
        storage.onChanged._emit(payload.changes || {}, payload.area || 'local');
        break;
      case 'runtimeInstalled':
        runtime.onInstalled._emit({ reason: payload.reason || 'install' });
        break;
      case 'runtimeStartup':
        runtime.onStartup._emit();
        break;
      case 'actionClicked':
        action.onClicked._emit(payload.tab || {});
        break;
      case 'tabUpdated':
        tabs.onUpdated._emit(payload.tabId, payload.changeInfo || {}, payload.tab || {});
        break;
      case 'tabActivated':
        tabs.onActivated._emit({ tabId: payload.tabId, windowId: 1 });
        break;
      case 'tabRemoved':
        tabs.onRemoved._emit(payload.tabId, { windowId: 1, isWindowClosing: false });
        break;
      case 'tabCreated':
        tabs.onCreated._emit(payload.tab || {});
        break;
      default:
        break;
    }
  };

  if (CONTEXT === 'popup' || CONTEXT === 'background') {
    var ensureViewport = function () {
      try {
        if (document.querySelector('meta[name="viewport"]')) return;
        var meta = document.createElement('meta');
        meta.name = 'viewport';
        meta.content = 'width=device-width, initial-scale=1, maximum-scale=1';
        (document.head || document.documentElement).appendChild(meta);
      } catch (e) {}
    };
    ensureViewport();
    document.addEventListener('DOMContentLoaded', ensureViewport);
  }

  if (CONTEXT === 'popup') {
    var reportSize = function () {
      try {
        var vw = window.innerWidth || 400;
        if (document.body && document.body.scrollWidth > vw + 1) {
          document.body.style.maxWidth = vw + 'px';
          document.body.style.width = vw + 'px';
          document.body.style.boxSizing = 'border-box';
        }
      } catch (e) {}
      try {
        var h = 0;
        if (document.body) {
          h = Math.max(
            document.body.scrollHeight,
            document.body.offsetHeight,
            Math.ceil(document.body.getBoundingClientRect().height)
          );
        } else if (document.documentElement) {
          h = document.documentElement.scrollHeight;
        }
        h = Math.max(h, 120);
        nativeCall('popup.size', { height: h }).catch(function () {});
      } catch (e) {}
    };
    document.addEventListener('DOMContentLoaded', reportSize);
    window.addEventListener('load', function () { reportSize(); setTimeout(reportSize, 200); });
    window.addEventListener('resize', reportSize);

    // Save <a download> exports through the native bridge. Handles both
    // user clicks on attached links and programmatic detached link.click().
    var masarHandleDownload = function (el) {
      var href = el.href || el.getAttribute('href');
      if (!href) return;
      var filename = el.getAttribute('download') || 'download.bin';
      fetch(href).then(function (r) { return r.blob(); }).then(function (blob) {
        var reader = new FileReader();
        reader.onload = function () {
          var result = String(reader.result || '');
          var comma = result.indexOf(',');
          var base64 = comma >= 0 ? result.slice(comma + 1) : result;
          nativeCall('download', { filename: filename, base64: base64 }).catch(function () {});
        };
        reader.readAsDataURL(blob);
      }).catch(function () {});
    };
    document.addEventListener('click', function (ev) {
      var el = ev.target;
      while (el && el !== document && !(el.tagName === 'A' && el.hasAttribute('download'))) {
        el = el.parentNode;
      }
      if (!el || el === document || !el.hasAttribute('download')) return;
      ev.preventDefault();
      ev.stopPropagation();
      masarHandleDownload(el);
    }, true);
    try {
      var originalAnchorClick = HTMLAnchorElement.prototype.click;
      HTMLAnchorElement.prototype.click = function () {
        try {
          if (this.hasAttribute && this.hasAttribute('download') && (this.getAttribute('href') || this.href)) {
            masarHandleDownload(this);
            return;
          }
        } catch (e) {}
        return originalAnchorClick.apply(this, arguments);
      };
    } catch (e) {}
  }

  if (CONTEXT === 'background') {
    window.addEventListener('load', function () {
      setTimeout(function () {
        try { runtime.onInstalled._emit({ reason: 'install' }); } catch (e) {}
        try { runtime.onStartup._emit(); } catch (e) {}
      }, 0);
    });
  }
})();

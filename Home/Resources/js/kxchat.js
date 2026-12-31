/*!
 * kxchat.js - KittoX in-app help chat (panel, assistant bubble, polling v1)
 * Copyright 2012-2026 Ethea S.r.l. - Apache License 2.0
 *
 * Renders a floating assistant button in the bottom-right corner. Clicking it
 * opens a chat drawer: the user asks questions, the message is sent to
 * `kx/chat/send`, and the assistant reply - produced asynchronously on a server
 * worker - is retrieved by polling `kx/chat/poll/{id}`. Active only on the
 * authenticated home (body.kx-authenticated) and when HelpChat is enabled
 * (KX_CFG.helpChat). Uses fetch (not htmx) so transient poll errors never
 * surface the global htmx error dialog. SSE streaming can later replace polling.
 *
 * The header carries the name the assistant answers to (KX_CFG.helpChatName,
 * the same value that opens the system prompt), what can be done with the
 * conversation - copy it, print it, clear it - and the language of the
 * interface, which is also the language the model is told to answer in. The
 * keyboard reaches all of it: F1 opens and closes the panel, Enter sends,
 * Shift+Enter breaks the line, the arrows browse one's own past questions and
 * Escape closes.
 *
 * Two ways to show it. Floating, the default: the button in the corner opens a
 * window the user moves by its title bar and resizes from any edge or corner
 * (position and size are kept in localStorage; a double click on the title bar
 * takes it back to the corner, on an edge gives the default size back too). Docked: when the home declares a region with the HelpChatPanel
 * controller ([data-kx-chat-host]), the panel lives inside it, always visible
 * beside the workspace, and every chat that opens lands there; the width is the
 * region's (its splitter), and closing folds the region when it is collapsible.
 */
(function () {
  'use strict';

  // Poll cadence and cap: without a cap a server that keeps answering "pending"
  // would be polled for as long as the page lives. 900 polls is about 12 minutes,
  // past which a reply is not coming.
  var POLL_MS = 800;
  var MAX_POLLS = 900;
  var NOTE_MS = 3500;
  var ui = null;
  var isOpen = false;
  var loaded = false;
  var pending = null;   // id of the reply being waited for, null when none
  var langsLoaded = false;
  // The questions this user asked, oldest first, and where the arrows are in
  // them (-1: not browsing). Filled from the history as well, so reopening the
  // panel does not lose them.
  var asked = [];
  var askedPos = -1;
  // The region of the home the panel lives in, null while it floats.
  var host = null;
  var SIZE_MIN_W = 300;
  var SIZE_MIN_H = 320;

  function el(tag, cls, html) {
    var e = document.createElement(tag);
    if (cls) { e.className = cls; }
    if (html != null) { e.innerHTML = html; }
    return e;
  }

  // Localized label from KX_STRINGS (injected server-side from gettext _()),
  // with an English fallback.
  function t(key, fallback) {
    return (window.KX_STRINGS && window.KX_STRINGS[key]) || fallback;
  }

  // A string of KX_STRINGS as text: the template writes them HTML-encoded (an
  // apostrophe arrives as &#39;), right for markup and wrong for a text node
  // or a question sent to the server.
  function tText(key, fallback) {
    var area = document.createElement('textarea');
    area.innerHTML = t(key, fallback);
    return area.value;
  }

  // The name the assistant answers to: configured in HelpChat/AssistantName and
  // served with the page, so the header and the system prompt say the same name.
  // It arrives encoded for HTML (the page template encodes what it writes into
  // the script), which is what the header wants and not what a tooltip or the
  // clipboard want: hence the second form below.
  function assistantName() {
    var cfg = window.KX_CFG || {};
    return (cfg.helpChatName && String(cfg.helpChatName).trim()) || t('help', 'Help');
  }

  // The same label as plain text: &#39; back to an apostrophe.
  function plain(html) {
    var box = document.createElement('textarea');
    box.innerHTML = String(html == null ? '' : html);
    return box.value;
  }

  // Themed Material SVG icon (CSS mask, currentColor) as an HTML string.
  // Attachments are off unless the application turned them on, and the list of
  // what the file dialog offers comes from the server too: the dialog must not
  // offer what the endpoint would refuse.
  // Which assistant the panel is talking to: the name of a profile declared in
  // the configuration, or '' for the one at the root. It is decided by the
  // server when the panel opens, from the screen the chat was opened from, and
  // sent back with everything that follows - the screen may well change while a
  // reply is being written, and that must not send the answer to another
  // conversation.
  var profile = '';
  // Whether the assistant in the panel accepts files: the page says whether any
  // does (KX_CFG.helpChatAttach), the identity of the panel says for this one.
  var profileAttach = true;

  // The models the user may choose from for that assistant, as the server
  // declares them with the identity ({name, provider, model, icon}), and the one
  // it uses when the user has chosen nothing. Fewer than two: no menu at all.
  // The choice is remembered by the browser, per application, user and
  // assistant, and goes with every question; the server checks it and falls
  // back to the default for a name it does not offer.
  var models = [];
  // The chat history (HelpChat/History): '' when the conversation has none,
  // else where the title of the open chat goes - top, bottom or hide.
  var historyMode = '';
  // The last list of the chats the server sent ({title, current, items}).
  var chatsData = null;
  var modelDefault = '';
  var modelUser = '';
  // With nothing to choose, what answers all the same, as a badge: {icon,
  // label}, or null when its icon is not known (a stub, a docsearch).
  var soleModel = null;

  // A picture the server names: a shipped one by its name (the faces of the
  // assistant, the icons of the models, the same ones of Delphi-HelpChat), a
  // URL or a path of the application's own as it is.
  function isPicture(value) { return /[\/.]/.test(value); }
  function picUrl(value, folder) {
    if (isPicture(value)) { return value; }
    var cfg = window.KX_CFG || {};
    return (cfg.resPath || '') + '/images/' + folder + '/' + value + '.svg';
  }

  // The icons of the models are drawn inline, as Delphi-HelpChat does: a
  // monochrome one takes currentColor and so the colour of the header. Each
  // is fetched once; until it is here, a placeholder holds its place.
  var SPARK_SVG = '<svg viewBox="0 0 24 24" fill="currentColor" aria-hidden="true">' +
    '<path d="M12 2l1.8 5.2L19 9l-5.2 1.8L12 16l-1.8-5.2L5 9l5.2-1.8z"/>' +
    '<path d="M19 14l.9 2.6 2.6.9-2.6.9L19 21l-.9-2.6-2.6-.9 2.6-.9z"/></svg>';
  var modelSvg = {};
  function modelIconHtml(icon) {
    if (!icon) { return SPARK_SVG; }
    if (isPicture(icon)) { return '<img class="kx-chat-mimg" src="' + escHtml(icon) + '" alt="">'; }
    return modelSvg[icon] || '<span class="kx-chat-micon" data-micon="' + escHtml(icon) + '"></span>';
  }
  function fillModelIcons(root) {
    Array.prototype.forEach.call(root.querySelectorAll('[data-micon]'), function (slot) {
      var id = slot.getAttribute('data-micon');
      if (modelSvg[id]) { slot.outerHTML = modelSvg[id]; return; }
      if (slot.hasAttribute('data-wait')) { return; }
      slot.setAttribute('data-wait', '1');
      fetch(picUrl(id, 'providers'), { credentials: 'same-origin' })
        .then(function (r) { return r.ok ? r.text() : ''; })
        .then(function (txt) {
          // Its title would be a tooltip of its own, over the one of the button.
          txt = String(txt || '').trim().replace(/<title>[\s\S]*?<\/title>/, '');
          modelSvg[id] = txt.indexOf('<svg') === 0 ? txt : SPARK_SVG;
          fillModelIcons(document);
        })
        .catch(function () { modelSvg[id] = SPARK_SVG; fillModelIcons(document); });
    });
  }

  function modelKey() {
    return 'kx-chat-model:' + location.pathname + ':' + modelUser + ':' + profile;
  }

  function findModel(name) {
    if (!name) { return null; }
    for (var i = 0; i < models.length; i++) {
      if (models[i].name.toLowerCase() === String(name).toLowerCase()) { return models[i]; }
    }
    return null;
  }

  // The model the next question goes to: the remembered one while it is still
  // offered, else the default, else the first.
  function currentModel() {
    var stored = null;
    try { stored = localStorage.getItem(modelKey()); } catch (e) { /* storage off */ }
    return findModel(stored) || findModel(modelDefault) || models[0] || null;
  }

  function escHtml(s) {
    return String(s == null ? '' : s).replace(/[&<>"']/g, function (c) {
      return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c];
    });
  }

  // The profile as a field of a request, which is nothing at all in the usual
  // case of a single assistant.
  function withProfile(url) {
    return profile ? url + (url.indexOf('?') >= 0 ? '&' : '?') +
      'profile=' + encodeURIComponent(profile) : url;
  }

  function attachOn() {
    var cfg = window.KX_CFG || {};
    return cfg.helpChatAttach === true && profileAttach;
  }

  function acceptList() {
    var cfg = window.KX_CFG || {};
    return cfg.helpChatAccept || '';
  }

  function iconHtml(name, sizeCls) {
    var cfg = window.KX_CFG || { resPath: '', iconStyle: 'filled' };
    var url = (cfg.resPath || '') + '/icons/' + (cfg.iconStyle || 'filled') + '/' + name + '.svg';
    return '<span class="kx-icon ' + (sizeCls || 'kx-icon-sm') +
      '" style="-webkit-mask-image:url(\'' + url + '\');mask-image:url(\'' + url + '\')"></span>';
  }

  function headerButton(action, label, icon) {
    return '<button type="button" class="kx-chat-hbtn" data-action="' + action +
      '" title="' + label + '" aria-label="' + label + '">' + iconHtml(icon) + '</button>';
  }

  // Best-effort: the view the user is currently on (used as help context by a
  // DocuWiki/AI provider). Empty when it cannot be determined.
  function currentViewName() {
    // data-view is what the tab panel emits; the server turns the name into the
    // screen label and controller type, which the client has no business knowing.
    var active = document.querySelector('.kx-tab-active[data-view]');
    return active ? (active.getAttribute('data-view') || '') : '';
  }

  function build() {
    var cfg = window.KX_CFG || { resPath: '', iconStyle: 'filled' };
    var wrap = el('div', 'kx-chat');
    wrap.id = 'kx-chat';

    // Floating assistant button (themed Material SVG via CSS mask).
    var fab = el('button', 'kx-chat-fab');
    fab.type = 'button';
    fab.title = plain(assistantName());
    fab.setAttribute('aria-label', t('helpAssistant', 'Help assistant'));
    if (cfg.helpChatIcon) {
      // The face of the assistant, on a light disc, as the bubble of
      // Delphi-HelpChat shows it.
      fab.classList.add('kx-chat-fab-face');
      var face = el('img', 'kx-chat-face');
      face.src = picUrl(cfg.helpChatIcon, 'assistants');
      face.alt = '';
      fab.appendChild(face);
    } else {
      var iconUrl = (cfg.resPath || '') + '/icons/' + (cfg.iconStyle || 'filled') + '/support_agent.svg';
      var icon = el('span', 'kx-icon kx-icon-md');
      icon.style.webkitMaskImage = "url('" + iconUrl + "')";
      icon.style.maskImage = "url('" + iconUrl + "')";
      fab.appendChild(icon);
    }

    // Drawer.
    var panel = el('div', 'kx-chat-panel');
    panel.innerHTML =
      // The edges and corners the floating window is resized from.
      '<div class="kx-chat-grip kx-chat-grip-l"></div>' +
      '<div class="kx-chat-grip kx-chat-grip-r"></div>' +
      '<div class="kx-chat-grip kx-chat-grip-t"></div>' +
      '<div class="kx-chat-grip kx-chat-grip-b"></div>' +
      '<div class="kx-chat-grip kx-chat-grip-tl"></div>' +
      '<div class="kx-chat-grip kx-chat-grip-tr"></div>' +
      '<div class="kx-chat-grip kx-chat-grip-bl"></div>' +
      '<div class="kx-chat-grip kx-chat-grip-br"></div>' +
      '<div class="kx-chat-header">' +
        '<span class="kx-chat-brand">' +
          (cfg.helpChatIcon ? '<img class="kx-chat-face" src="' +
            escHtml(picUrl(cfg.helpChatIcon, 'assistants')) + '" alt="">' : '') +
          '<span class="kx-chat-title">' + assistantName() + '</span>' +
        '</span>' +
        '<span class="kx-chat-actions">' +
          // The flag of the interface language lands here, when there is more
          // than one language to choose from.
          '<span class="kx-chat-langslot"></span>' +
          // The menu of the models, when the assistant offers more than one.
          '<span class="kx-chat-modelslot"></span>' +
          headerButton('copy', t('copyConversation', 'Copy the conversation'), 'content_copy') +
          headerButton('print', t('print', 'Print'), 'print') +
          headerButton('chats', t('chats', 'Conversations'), 'history') +
          headerButton('clear', t('clear', 'Clear'), 'delete_sweep') +
          headerButton('close', t('close', 'Close'), 'close') +
        '</span>' +
      '</div>' +
      // The chats kept, over the conversation; the name of the open one.
      '<div class="kx-chat-chats" role="listbox" aria-label="' + t('chats', 'Conversations') + '" hidden></div>' +
      '<div class="kx-chat-name" hidden></div>' +
      '<div class="kx-chat-body"></div>' +
      // The bar of the attachments: filled by the server, empty (and hidden by
      // the stylesheet) when there is nothing attached.
      '<div class="kx-chat-attbar"></div>' +
      '<div class="kx-chat-footer">' +
        (attachOn()
          ? '<input type="file" class="kx-chat-fileinput" accept="' + acceptList() + '" multiple hidden>' +
            '<button type="button" class="kx-chat-clip" title="' + t('attach', 'Attach a file') +
            '" aria-label="' + t('attach', 'Attach a file') + '">' + iconHtml('attach_file') + '</button>'
          : '') +
        '<textarea class="kx-chat-input" rows="1" placeholder="' + t('chatPlaceholder', 'Ask about the application...') + '"></textarea>' +
        '<button type="button" class="kx-chat-send" title="' + t('send', 'Send') + '">' + iconHtml('send') + '</button>' +
        '<button type="button" class="kx-chat-send kx-chat-stop" title="' + t('stop', 'Stop') + '" hidden>' + iconHtml('stop') + '</button>' +
      '</div>';

    wrap.appendChild(fab);
    wrap.appendChild(panel);
    document.body.appendChild(wrap);

    var u = {
      wrap: wrap, fab: fab, panel: panel,
      body: panel.querySelector('.kx-chat-body'),
      input: panel.querySelector('.kx-chat-input'),
      send: panel.querySelector('.kx-chat-send'),
      stop: panel.querySelector('.kx-chat-stop'),
      langs: panel.querySelector('.kx-chat-langslot'),
      models: panel.querySelector('.kx-chat-modelslot'),
      attbar: panel.querySelector('.kx-chat-attbar'),
      file: panel.querySelector('.kx-chat-fileinput'),
      clip: panel.querySelector('.kx-chat-clip'),
      chatsBtn: panel.querySelector('.kx-chat-hbtn[data-action="chats"]'),
      clearBtn: panel.querySelector('.kx-chat-hbtn[data-action="clear"]'),
      chats: panel.querySelector('.kx-chat-chats'),
      name: panel.querySelector('.kx-chat-name')
    };
    u.chatsBtn.hidden = true;
    initChats(u);

    fab.addEventListener('click', function () { toggle(); });
    initResize(panel);

    // A model picked from the menu: remembered, shown, and used from the next
    // question on. The conversation stays as it is: it is plain text, and the
    // new model reads it like the old one did.
    u.models.addEventListener('click', function (ev) {
      var opt = ev.target.closest('.kx-chat-model-opt');
      if (!opt) { return; }
      var m = findModel(opt.getAttribute('data-model'));
      if (!m) { return; }
      try { localStorage.setItem(modelKey(), m.name); } catch (e) { /* not kept */ }
      renderModels();
      // The note is HTML: the name of the model is text, and so are its $.
      showNote(t('modelNow', 'Now answering: %s').replace('%s', function () { return escHtml(m.name); }));
    });

    panel.querySelector('.kx-chat-header').addEventListener('click', function (ev) {
      var btn = ev.target.closest('.kx-chat-hbtn');
      if (!btn) { return; }
      var action = btn.getAttribute('data-action');
      if (action === 'close') { close(); }
      else if (action === 'clear') { clearConversation(); }
      else if (action === 'chats') { toggleChats(); }
      else if (action === 'copy') { copyConversation(btn); }
      else if (action === 'print') { printConversation(); }
    });

    // The copy button of a single answer: the bubbles are replaced at every
    // poll, so the click is caught on the body and not on the button.
    u.body.addEventListener('click', function (ev) {
      var btn = ev.target.closest('.kx-chat-copy');
      if (!btn) { return; }
      copyAnswer(btn.closest('.kx-chat-msg'), btn);
    });

    u.send.addEventListener('click', function () { sendMessage(); });
    u.stop.addEventListener('click', function () { cancelReply(); });

    if (u.clip && u.file) {
      u.clip.addEventListener('click', function () { u.file.click(); });
      u.file.addEventListener('change', function () {
        uploadAll(u.file.files);
        // Cleared, or picking the same file twice in a row fires no event.
        u.file.value = '';
      });
    }

    // The chips are rewritten by the server at every change, so the click is
    // caught on the bar and not on the button.
    if (u.attbar) {
      u.attbar.addEventListener('click', function (ev) {
        var btn = ev.target.closest('.kx-chat-att-del');
        if (!btn) { return; }
        removeAttachment(btn.getAttribute('data-id'));
      });
    }

    // Dropping a file on the panel. The drag events must be stopped for the
    // drop to reach us at all, and the page's own default - opening the file -
    // is what happens otherwise.
    if (attachOn()) {
      ['dragenter', 'dragover'].forEach(function (name) {
        panel.addEventListener(name, function (ev) {
          if (!hasFiles(ev)) { return; }
          ev.preventDefault();
          panel.classList.add('kx-chat-dropping');
        });
      });
      ['dragleave', 'dragend'].forEach(function (name) {
        panel.addEventListener(name, function (ev) {
          // A drag over a child fires dragleave on the parent: only the one
          // that leaves the panel itself counts.
          if (ev.target !== panel && panel.contains(ev.target)) { return; }
          panel.classList.remove('kx-chat-dropping');
        });
      });
      panel.addEventListener('drop', function (ev) {
        if (!hasFiles(ev)) { return; }
        ev.preventDefault();
        panel.classList.remove('kx-chat-dropping');
        uploadAll(ev.dataTransfer.files);
      });
    }

    u.input.addEventListener('keydown', function (ev) {
      if (ev.key === 'ArrowUp' || ev.key === 'ArrowDown') {
        browseAsked(ev);
      } else if (ev.key === 'Enter' && !ev.shiftKey) {
        ev.preventDefault();
        sendMessage();
      } else if (ev.key === 'Escape') {
        close();
      }
    });
    // Auto-grow the textarea up to a few rows.
    u.input.addEventListener('input', function () {
      askedPos = -1;
      autosize();
    });

    return u;
  }

  function autosize() {
    ui.input.style.height = 'auto';
    ui.input.style.height = Math.min(ui.input.scrollHeight, 120) + 'px';
  }

  // ---- Size of the floating window ----------------------------------------

  function sizeKey() {
    return 'kx-chat-size:' + location.pathname;
  }

  function applySize(panel, w, h) {
    w = Math.max(SIZE_MIN_W, Math.min(w, window.innerWidth - 40));
    h = Math.max(SIZE_MIN_H, Math.min(h, window.innerHeight - 90));
    panel.style.width = w + 'px';
    panel.style.height = h + 'px';
    panel.style.maxHeight = 'none';
  }

  // The window where the user left it. Until it is moved it sits in the
  // corner by the stylesheet and only its size is inline; once moved it is
  // fixed to the viewport at its own left and top (kx-chat-moved). Kept as
  // { w, h } or { x, y, w, h } under sizeKey().
  var MOVE_MIN_VIEW = 520;      // narrower: the phone layout, never moved
  var EDGE = 8;                 // what stays between the window and the screen edge

  function readGeom() {
    try {
      var g = JSON.parse(localStorage.getItem(sizeKey()) || 'null');
      return g && g.w && g.h ? g : null;
    } catch (e) { return null; }
  }

  function saveGeom(panel) {
    var r = panel.getBoundingClientRect();
    var g = { w: Math.round(r.width), h: Math.round(r.height) };
    if (panel.classList.contains('kx-chat-moved')) { g.x = Math.round(r.left); g.y = Math.round(r.top); }
    try { localStorage.setItem(sizeKey(), JSON.stringify(g)); } catch (e) { /* not kept: harmless */ }
  }

  // Fixed at x, y with size w, h, the whole window kept on the screen.
  function placeAt(panel, x, y, w, h) {
    var vw = window.innerWidth, vh = window.innerHeight;
    w = Math.max(SIZE_MIN_W, Math.min(w, vw - 2 * EDGE));
    h = Math.max(SIZE_MIN_H, Math.min(h, vh - 2 * EDGE));
    x = Math.max(EDGE, Math.min(x, vw - w - EDGE));
    y = Math.max(EDGE, Math.min(y, vh - h - EDGE));
    panel.classList.add('kx-chat-moved');
    panel.style.left = Math.round(x) + 'px';
    panel.style.top = Math.round(y) + 'px';
    panel.style.width = Math.round(w) + 'px';
    panel.style.height = Math.round(h) + 'px';
    panel.style.maxHeight = 'none';
  }

  // Back in the corner, the size kept (or the stylesheet's when keepSize is false).
  function unplace(panel, keepSize) {
    panel.classList.remove('kx-chat-moved');
    panel.style.left = '';
    panel.style.top = '';
    if (!keepSize) {
      panel.style.width = '';
      panel.style.height = '';
      panel.style.maxHeight = '';
    }
  }

  // What is remembered, applied to the window as the screen is now: on a phone
  // the stylesheet decides, and a window left off a larger screen comes back in.
  function applyGeom(panel) {
    if (host) { return; }
    var g = readGeom();
    if (window.innerWidth <= MOVE_MIN_VIEW) { unplace(panel, false); return; }
    if (g && g.x !== undefined && g.y !== undefined) { placeAt(panel, g.x, g.y, g.w, g.h); }
    else if (g) { unplace(panel, true); applySize(panel, g.w, g.h); }
  }

  // A second press within the double-click time, at the same place: detected
  // by hand because preventDefault on pointerdown stops the browser from
  // counting clicks, so dblclick never fires.
  var lastDown = null;
  function isDoublePress(target, ev) {
    var now = Date.now();
    var dbl = !!(lastDown && lastDown.target === target && now - lastDown.t < 450 &&
      Math.abs(ev.clientX - lastDown.x) < 6 && Math.abs(ev.clientY - lastDown.y) < 6);
    lastDown = dbl ? null : { target: target, t: now, x: ev.clientX, y: ev.clientY };
    return dbl;
  }

  // A drag on el: onMove(dx, dy) while the pointer moves, then the geometry is saved.
  function dragOn(panel, el, ev, onMove) {
    var x0 = ev.clientX, y0 = ev.clientY;
    el.setPointerCapture(ev.pointerId);
    panel.classList.add('kx-chat-resizing');
    function move(e) { onMove(e.clientX - x0, e.clientY - y0); }
    function up(e) {
      try { el.releasePointerCapture(e.pointerId); } catch (e1) { /* already released */ }
      el.removeEventListener('pointermove', move);
      el.removeEventListener('pointerup', up);
      el.removeEventListener('pointercancel', up);
      panel.classList.remove('kx-chat-resizing');
      saveGeom(panel);
    }
    el.addEventListener('pointermove', move);
    el.addEventListener('pointerup', up);
    el.addEventListener('pointercancel', up);
  }

  function initResize(panel) {
    applyGeom(panel);
    window.addEventListener('resize', function () { applyGeom(panel); });

    // Resizing from an edge or a corner: the opposite edges stay where they are.
    panel.querySelectorAll('.kx-chat-grip').forEach(function (grip) {
      grip.addEventListener('pointerdown', function (ev) {
        if (host || window.innerWidth <= MOVE_MIN_VIEW) { return; }
        ev.preventDefault();
        if (isDoublePress(grip, ev)) { resetSize(panel); return; }
        var c = grip.className;
        var L = /grip-(l|tl|bl)\b/.test(c), R = /grip-(r|tr|br)\b/.test(c);
        var T = /grip-(t|tl|tr)\b/.test(c), B = /grip-(b|bl|br)\b/.test(c);
        var r = panel.getBoundingClientRect();
        dragOn(panel, grip, ev, function (dx, dy) {
          var w = r.width + (R ? dx : 0) - (L ? dx : 0);
          var h = r.height + (B ? dy : 0) - (T ? dy : 0);
          w = Math.max(SIZE_MIN_W, Math.min(w, window.innerWidth - 2 * EDGE));
          h = Math.max(SIZE_MIN_H, Math.min(h, window.innerHeight - 2 * EDGE));
          placeAt(panel, L ? r.right - w : r.left, T ? r.bottom - h : r.top, w, h);
        });
      });
    });

    // Moving by the title bar; its buttons and menus stay buttons.
    var head = panel.querySelector('.kx-chat-header');
    if (head) {
      head.addEventListener('pointerdown', function (ev) {
        if (host || window.innerWidth <= MOVE_MIN_VIEW || ev.button !== 0) { return; }
        if (ev.target.closest('button, a, input, select, textarea, summary, details, [role="menu"]')) { return; }
        ev.preventDefault();
        if (isDoublePress(head, ev)) {
          unplace(panel, true);
          saveGeom(panel);
          return;
        }
        var r = panel.getBoundingClientRect();
        dragOn(panel, head, ev, function (dx, dy) {
          placeAt(panel, r.left + dx, r.top + dy, r.width, r.height);
        });
      });
    }
  }

  // The stylesheet's place and size, and nothing remembered.
  function resetSize(panel) {
    unplace(panel, false);
    try { localStorage.removeItem(sizeKey()); } catch (e) { /* nothing to drop */ }
  }

  // ---- Docked in a region of the home -----------------------------------

  // The region around the host that folds, when the home declared it
  // collapsible; null otherwise.
  // The region of the page layout the host belongs to: the element that has
  // to rise for the panel inside it to rise.
  function hostRegion(h) {
    return h.closest('.kx-region-side') || h.closest('[class*="kx-region-"]') || h;
  }

  function foldingRegion() {
    return host ? host.closest('.kx-region-collapsible') : null;
  }

  // Puts the panel where it belongs: inside the host when the page has one,
  // back in the floating window when the host went away. Called at start and
  // after every swap, since a host may arrive (or leave) with new content.
  // Below this width a region beside the workspace leaves no room for either:
  // the region is hidden by the stylesheet (same breakpoint) and the chat goes
  // back to the floating panel, which is full screen on a phone.
  var DOCK_MQ = window.matchMedia ? window.matchMedia('(max-width: 900px)') : null;

  function dock() {
    if (!ui) { return; }
    var found = (DOCK_MQ && DOCK_MQ.matches) ? null : document.querySelector('[data-kx-chat-host]');
    if (found) {
      if (ui.panel.parentNode !== found) { found.appendChild(ui.panel); }
      if (host !== found) {
        if (host) { hostRegion(host).classList.remove('kx-chat-host-region'); }
        host = found;
        // The region the panel sits in: lifted over the veil of a modal form
        // by the stylesheet, like the floating panel.
        hostRegion(host).classList.add('kx-chat-host-region');
        ui.wrap.classList.add('kx-chat-docked');
        ui.panel.classList.add('kx-chat-panel-docked');
        // Without a region that folds there is nothing to close.
        var closeBtn = ui.panel.querySelector('.kx-chat-hbtn[data-action="close"]');
        if (closeBtn) { closeBtn.hidden = !foldingRegion(); }
        // Always on view: the conversation is there from the start, without
        // taking the focus from the workspace.
        open(true);
      }
    } else if (host) {
      hostRegion(host).classList.remove('kx-chat-host-region');
      host = null;
      ui.wrap.appendChild(ui.panel);
      ui.wrap.classList.remove('kx-chat-docked');
      ui.panel.classList.remove('kx-chat-panel-docked');
      // Floating again: where the user left it.
      applyGeom(ui.panel);
      var btn = ui.panel.querySelector('.kx-chat-hbtn[data-action="close"]');
      if (btn) { btn.hidden = false; }
      close();
    }
  }

  function toggle() {
    if (host) {
      var region = foldingRegion();
      if (region && !region.classList.contains('kx-region-collapsed')) {
        region.classList.add('kx-region-collapsed');
      } else {
        open();
      }
      return;
    }
    if (isOpen) { close(); } else { open(); }
  }

  function open(noFocus) {
    if (host) {
      var region = foldingRegion();
      if (region) { region.classList.remove('kx-region-collapsed'); }
    }
    isOpen = true;
    ui.wrap.classList.add('kx-chat-open');
    if (!loaded) { historyLoading = loadHistory(); }
    if (!langsLoaded) { loadLangs(); }
    // Not cached: a file may have been attached from another window of the same
    // user, and a reload must find what is still attached rather than an empty
    // bar while the files keep going out with every question.
    loadAttachments();
    if (noFocus !== true) { setTimeout(function () { ui.input.focus(); }, 50); }
  }

  function close() {
    // Docked, the panel stays: the region folds, when it can, and a reply being
    // written keeps coming.
    if (host) {
      var region = foldingRegion();
      if (region) { region.classList.add('kx-region-collapsed'); }
      return;
    }
    isOpen = false;
    ui.wrap.classList.remove('kx-chat-open');
    // Stop waiting: a closed panel polling in the background is traffic nobody
    // asked for. Reopening reloads the conversation, reply included.
    stopWaiting();
    loaded = false;
  }

  // The language of the interface, as the switcher of the application renders
  // it: the chat has no language of its own, and picking one here reloads the
  // page exactly as picking it anywhere else does. The server answers with
  // nothing when there is only one language, and then no flag is shown.
  function loadLangs() {
    if (!ui.langs) { return; }
    langsLoaded = true;
    fetch('kx/chat/langs', { headers: { 'X-KittoX': 'true' }, credentials: 'same-origin' })
      .then(function (r) { return r.ok ? r.text() : null; })
      .then(function (html) { if (html) { ui.langs.innerHTML = html; } })
      .catch(function () { langsLoaded = false; });
  }

  // True when what is being dragged carries files: a drag of selected text
  // must not turn the panel into a drop target.
  function hasFiles(ev) {
    var dt = ev.dataTransfer;
    if (!dt) { return false; }
    if (dt.types) {
      for (var i = 0; i < dt.types.length; i++) {
        if (dt.types[i] === 'Files') { return true; }
      }
      return false;
    }
    return true;
  }

  function setBar(html) {
    if (!ui || !ui.attbar) { return; }
    ui.attbar.innerHTML = html || '';
  }

  function loadAttachments() {
    if (!attachOn() || !ui.attbar) { return; }
    fetch(withProfile('kx/chat/attachments'),
      { headers: { 'X-KittoX': 'true' }, credentials: 'same-origin' })
      .then(function (r) { return r.ok ? r.text() : null; })
      .then(function (html) { if (html !== null) { setBar(html); } })
      .catch(function () { /* the bar stays as it is */ });
  }

  // One file at a time, in order: the limits are counted on the server, and two
  // uploads racing for the last place would have one of them refused for a
  // reason the user cannot see coming.
  function uploadAll(files) {
    if (!attachOn() || !files || !files.length) { return; }
    var list = Array.prototype.slice.call(files);
    (function next() {
      if (!list.length) { return; }
      uploadOne(list.shift()).then(next);
    })();
  }

  function uploadOne(file) {
    var data = new FormData();
    data.append('file', file, file.name);
    if (ui.clip) { ui.clip.disabled = true; ui.clip.title = t('attaching', 'Sending...'); }
    return fetch(withProfile('kx/chat/attach'), {
      method: 'POST', body: data,
      headers: { 'X-KittoX': 'true' }, credentials: 'same-origin'
    })
      .then(function (r) { return r.ok ? r.text() : null; })
      .then(function (html) {
        if (html === null) { showNote(t('attachFailed', 'The file could not be attached.')); }
        else { setBar(html); }
      })
      .catch(function () { showNote(t('attachFailed', 'The file could not be attached.')); })
      .then(function () {
        if (ui.clip) { ui.clip.disabled = false; ui.clip.title = t('attach', 'Attach a file'); }
      });
  }

  function removeAttachment(id) {
    if (!id) { return; }
    fetch(withProfile('kx/chat/attach/' + encodeURIComponent(id) + '/remove'), {
      method: 'POST', headers: { 'X-KittoX': 'true' }, credentials: 'same-origin'
    })
      .then(function (r) { return r.ok ? r.text() : null; })
      .then(function (html) { if (html !== null) { setBar(html); } })
      .catch(function () { /* the bar stays as it is */ });
  }

  // Every start and every end of a waiting is a new turn: a poll of an
  // earlier turn - its timer still due, its request still out - finds the
  // number changed and lets go, instead of going on beside the new one.
  var waitTurn = 0;

  function stopWaiting() {
    waitTurn++;
    pending = null;
    if (ui && ui.stop) { ui.stop.hidden = true; }
    // A finished reply is saved: the list says when.
    refreshChats();
  }

  function startWaiting(msgId) {
    waitTurn++;
    pending = msgId;
    if (ui && ui.stop) { ui.stop.hidden = false; }
    // The first question made the chat a kept one, titled after it.
    refreshChats();
  }

  function cancelReply() {
    if (!pending) { return; }
    var id = pending;
    fetch(withProfile('kx/chat/cancel/' + encodeURIComponent(id)), {
      method: 'POST', headers: { 'X-KittoX': 'true' }, credentials: 'same-origin'
    })
      .then(function (r) { return r.ok ? r.text() : null; })
      .then(function (html) {
        if (html) {
          // Stop is for the whole reply: the calls it had not run yet are not
          // run, and the card that was waiting goes with the bubble.
          if (actionsRunning[id]) { actionsRunning[id].epoch++; delete actionsRunning[id]; }
          var current = ui.body.querySelector('.kx-chat-msg[data-msgid="' + id + '"]');
          if (current) { current.outerHTML = html; }
          decorateAnswers();
          // While a card is shown nobody polls: the end of the waiting is here.
          var now = ui.body.querySelector('.kx-chat-msg[data-msgid="' + id + '"]');
          if (pending === id && (!now || now.getAttribute('data-pending') !== '1')) { stopWaiting(); }
        }
      })
      .catch(function () { /* the poll will show the outcome anyway */ });
  }

  function scrollToEnd() { ui.body.scrollTop = ui.body.scrollHeight; }

  // A line that says what happened (nothing to print, the clipboard refused):
  // shown in the conversation, part of no conversation, gone on its own.
  function showNote(text) {
    var note = el('div', 'kx-chat-note', text);
    ui.body.appendChild(note);
    scrollToEnd();
    setTimeout(function () { if (note.parentNode) { note.parentNode.removeChild(note); } }, NOTE_MS);
  }

  // The assistant the server says is answering, as the panel endpoint declares
  // it: its name goes in the header, and the profile travels with every later
  // request. The element itself is hidden and is dropped once read.
  function takeIdentity() {
    var ident = ui.body.querySelector('.kx-chat-ident');
    if (!ident) { return; }
    profile = ident.getAttribute('data-profile') || '';
    try { models = JSON.parse(ident.getAttribute('data-models') || '[]') || []; } catch (e) { models = []; }
    modelDefault = ident.getAttribute('data-model-default') || '';
    modelUser = ident.getAttribute('data-user') || '';
    skillsOn = (ident.getAttribute('data-skills') || '').split(',').filter(Boolean);
    var wasAttach = profileAttach;
    profileAttach = ident.getAttribute('data-attach') !== '0';
    if (ui.clip) { ui.clip.hidden = !profileAttach; }
    if (!profileAttach) { setBar(''); }
    else if (!wasAttach) { loadAttachments(); }
    var micon = ident.getAttribute('data-model-icon') || '';
    soleModel = micon ? { icon: micon, label: ident.getAttribute('data-model-label') || '' } : null;
    renderModels();
    // The face of this assistant: a profile may have one of its own.
    var faceName = ident.getAttribute('data-icon') || '';
    var brand = ui.panel.querySelector('.kx-chat-brand');
    if (faceName && brand) {
      var img = brand.querySelector('.kx-chat-face');
      if (!img) {
        img = el('img', 'kx-chat-face');
        img.alt = '';
        brand.insertBefore(img, brand.firstChild);
      }
      var src = picUrl(faceName, 'assistants');
      if (img.getAttribute('src') !== src) { img.setAttribute('src', src); }
    }
    // The hint of the question box: the assistant's own, or the default.
    if (ui.input) {
      ui.input.placeholder = ident.getAttribute('data-placeholder') ||
        plain(t('chatPlaceholder', 'Ask about the application...'));
    }
    applyHistory(ident.getAttribute('data-history') || '');
    var name = ident.getAttribute('data-name') || '';
    var title = ui.panel.querySelector('.kx-chat-title');
    if (name && title) {
      title.textContent = name;
      ui.fab.title = name;
    }
    ident.parentNode.removeChild(ident);
  }

  // The menu of the models in the header: the current one as a compact button,
  // the others in a list that opens over the conversation. Nothing when there
  // is nothing to choose.
  function renderModels() {
    if (!ui || !ui.models) { return; }
    if (models.length < 2) {
      // Nothing to choose: only the badge of what answers, when it has a face.
      ui.models.innerHTML = soleModel ? '<span class="kx-chat-model-badge" title="' +
        escHtml(soleModel.label) + '" aria-label="' + escHtml(soleModel.label) + '">' +
        modelIconHtml(soleModel.icon) + '</span>' : '';
      fillModelIcons(ui.models);
      return;
    }
    var cur = currentModel();
    var tip = plain(t('model', 'Model')) + ': ' + cur.name + (cur.model ? ' \u00b7 ' + cur.model : '');
    var html = '<details class="kx-chat-models">' +
      '<summary class="kx-chat-model-current" title="' + escHtml(tip) + '" aria-label="' + escHtml(tip) + '">' +
        modelIconHtml(cur.icon) +
      '</summary><div class="kx-chat-model-menu" role="menu">';
    models.forEach(function (m) {
      var on = m === cur;
      html += '<button type="button" role="menuitemradio" aria-checked="' + on + '" class="kx-chat-model-opt' +
        (on ? ' kx-chat-model-active' : '') + '" data-model="' + escHtml(m.name) + '">' +
        modelIconHtml(m.icon) + '<span class="kx-chat-model-opt-text">' +
        '<span class="kx-chat-model-opt-name">' + escHtml(m.name) + '</span>' +
        '<span class="kx-chat-model-opt-id">' + escHtml(m.model || m.provider) + '</span></span></button>';
    });
    ui.models.innerHTML = html + '</div></details>';
    fillModelIcons(ui.models);
  }

  // ---- the chat history -----------------------------------------------------
  // Off unless the server says the conversation has one (data-history on the
  // identity). Then the header has the list of the chats kept, "Clear" starts
  // a new chat (the one of before stays in the list) and a line names the open
  // chat - a click on it renames it.
  function applyHistory(mode) {
    historyMode = mode;
    var on = mode !== '';
    ui.chatsBtn.hidden = !on;
    var label = on ? t('newChat', 'New conversation') : t('clear', 'Clear');
    ui.clearBtn.title = plain(label);
    ui.clearBtn.setAttribute('aria-label', plain(label));
    ui.clearBtn.innerHTML = iconHtml(on ? 'add_comment' : 'delete_sweep');
    // The name goes above the conversation or below it, next to the question.
    var footer = ui.panel.querySelector('.kx-chat-footer');
    if (mode === 'bottom') { ui.panel.insertBefore(ui.name, footer); }
    else { ui.panel.insertBefore(ui.name, ui.body); }
    if (!on) {
      chatsData = null;
      ui.name.hidden = true;
      closeChats();
      return;
    }
    refreshChats();
  }

  function chatsRequest(url, fields) {
    var opts = { headers: { 'X-KittoX': 'true' }, credentials: 'same-origin' };
    if (fields) {
      var body = new URLSearchParams();
      Object.keys(fields).forEach(function (k) { body.set(k, fields[k]); });
      opts.method = 'POST';
      opts.body = body;
    }
    return fetch(withProfile(url), opts);
  }

  function refreshChats() {
    if (!ui || !historyMode) { return; }
    chatsRequest('kx/chat/chats')
      .then(function (r) { return r.ok ? r.json() : null; })
      .then(function (data) { if (data) { takeChats(data); } })
      .catch(function () { /* the list stays as it was */ });
  }

  function takeChats(data) {
    chatsData = data;
    renderName();
    if (!ui.chats.hidden) { renderChats(); }
  }

  function renderName() {
    if (!historyMode || historyMode === 'hide' || ui.name.querySelector('input')) {
      ui.name.hidden = historyMode === 'hide' || !historyMode;
      return;
    }
    var title = (chatsData && chatsData.title) || '';
    ui.name.hidden = false;
    ui.name.classList.toggle('kx-chat-name-new', !title);
    ui.name.textContent = title || plain(t('newChat', 'New conversation'));
    ui.name.title = plain(t('chatRename', 'Click to rename'));
  }

  function chatDate(iso) {
    var d = iso ? new Date(iso) : null;
    if (!d || isNaN(d.getTime())) { return ''; }
    var now = new Date();
    if (d.toDateString() === now.toDateString()) {
      return d.toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' });
    }
    return d.toLocaleDateString([], { day: '2-digit', month: '2-digit', year: 'numeric' }) + ' ' +
      d.toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' });
  }

  function renderChats() {
    var items = (chatsData && chatsData.items) || [];
    if (!items.length) {
      ui.chats.innerHTML = '<div class="kx-chat-chats-empty">' +
        t('chatsEmpty', 'No saved conversations yet.') + '</div>';
      return;
    }
    var html = '';
    items.forEach(function (it) {
      var pinLabel = it.pinned ? t('chatUnpin', 'Unpin') : t('chatPin', 'Pin');
      html += '<div class="kx-chat-chat' + (it.current ? ' kx-chat-chat-current' : '') +
          (it.pinned ? ' kx-chat-chat-pinned' : '') + '" role="option" tabindex="-1" aria-selected="' +
          (it.current ? 'true' : 'false') + '" data-id="' + escHtml(it.id) + '">' +
        '<span class="kx-chat-chat-text">' +
          '<span class="kx-chat-chat-title">' + escHtml(it.title) + '</span>' +
          '<span class="kx-chat-chat-date">' + escHtml(chatDate(it.updated)) + '</span>' +
        '</span>' +
        '<button type="button" class="kx-chat-chat-btn kx-chat-chat-pin" data-act="pin" title="' + pinLabel +
          '" aria-label="' + pinLabel + '" aria-pressed="' + (it.pinned ? 'true' : 'false') + '">' +
          iconHtml('push_pin') + '</button>' +
        '<button type="button" class="kx-chat-chat-btn" data-act="delete" title="' + t('chatDelete', 'Delete') +
          '" aria-label="' + t('chatDelete', 'Delete') + '">' + iconHtml('delete_outline') + '</button>' +
      '</div>';
    });
    ui.chats.innerHTML = html;
  }

  function toggleChats() {
    if (ui.chats.hidden) { openChats(); } else { closeChats(); }
  }

  function openChats() {
    if (!historyMode) { return; }
    renderChats();
    ui.chats.hidden = false;
    ui.chatsBtn.classList.add('kx-chat-hbtn-on');
    refreshChats();
    focusChat();
  }

  function focusChat() {
    if (ui.chats.hidden) { return; }
    var row = ui.chats.querySelector('.kx-chat-chat-current') || ui.chats.querySelector('.kx-chat-chat');
    if (row) { row.focus(); } else { ui.chats.setAttribute('tabindex', '-1'); ui.chats.focus(); }
  }

  function closeChats() {
    if (!ui.chats.hidden) {
      ui.chats.hidden = true;
      ui.chatsBtn.classList.remove('kx-chat-hbtn-on');
    }
  }

  // The conversation the server answers with, in place of the one shown.
  function showConversation(html) {
    abandonActions(true);
    ui.body.innerHTML = html;
    setBar('');
    decorateAnswers();
    collectAsked();
    scrollToEnd();
  }

  function openChat(id) {
    closeChats();
    if (chatsData && id === chatsData.current) { return; }
    stopWaiting();
    chatsRequest('kx/chat/chats/open', { id: id })
      .then(function (r) { return r.ok ? r.text() : null; })
      .then(function (html) {
        if (html == null) { showNote(t('chatGone', 'This conversation is no longer there.')); }
        else { showConversation(html); }
        refreshChats();
        ui.input.focus();
      })
      .catch(function () { kxReportRequestError(undefined, function () { openChat(id); }); });
  }

  function pinChat(id, pinned) {
    chatsRequest('kx/chat/chats/pin', { id: id, pinned: pinned ? '1' : '0' })
      .then(function (r) { if (!r.ok) { refreshChats(); return null; } return r.json(); })
      .then(function (data) { if (data) { takeChats(data); } })
      .catch(function () { /* left as it was */ });
  }

  function deleteChat(id, title) {
    // A function: a title with $& or $1 in it is a title, not a pattern.
    var ask = plain(t('chatDeleteAsk', 'Delete the conversation "%s"?'))
      .replace('%s', function () { return title; });
    var run = function () {
      chatsRequest('kx/chat/chats/delete', { id: id })
        .then(function (r) {
          // Not there any more (deleted from another window), or not deleted:
          // the list says how things stand.
          if (!r.ok) { showNote(t('chatGone', 'This conversation is no longer there.')); refreshChats(); return null; }
          return r.json();
        })
        .then(function (data) {
          if (!data) { return; }
          takeChats(data);
          // It was the open one: the panel starts again, empty.
          if (data.cleared) { stopWaiting(); loadHistory(); }
          // The confirmation took the focus: back to the list, for the keys.
          focusChat();
        })
        .catch(function () { /* left as it was */ });
    };
    if (window.kxGrid && kxGrid.showConfirm) {
      kxGrid.showConfirm(plain(t('chatDelete', 'Delete')), escHtml(ask), plain(t('chatDelete', 'Delete')),
        plain(t('skillCancel', 'Cancel')), run);
    } else if (window.confirm(ask)) {
      run();
    }
  }

  function startRename() {
    if (!historyMode || historyMode === 'hide' || ui.name.querySelector('input')) { return; }
    var current = (chatsData && chatsData.title) || '';
    var box = document.createElement('input');
    box.type = 'text';
    box.className = 'kx-chat-name-input';
    box.maxLength = 120;
    box.value = current;
    box.placeholder = plain(t('newChat', 'New conversation'));
    ui.name.textContent = '';
    ui.name.appendChild(box);
    box.focus();
    box.select();
    var done = false;
    var finish = function (keep) {
      if (done) { return; }
      done = true;
      var name = box.value.trim();
      if (box.parentNode) { box.parentNode.removeChild(box); }
      renderName();
      if (!keep || !name || name === current) { return; }
      chatsRequest('kx/chat/chats/rename', { id: '', name: name })
        .then(function (r) { return r.ok ? r.json() : null; })
        .then(function (data) { if (data) { takeChats(data); } })
        .catch(function () { /* left as it was */ });
    };
    box.addEventListener('keydown', function (ev) {
      if (ev.key === 'Enter') { ev.preventDefault(); finish(true); ui.input.focus(); }
      else if (ev.key === 'Escape') { ev.preventDefault(); ev.stopPropagation(); finish(false); ui.input.focus(); }
    });
    box.addEventListener('blur', function () { finish(true); });
  }

  function initChats(u) {
    u.name.addEventListener('click', function () { startRename(); });
    u.chats.addEventListener('click', function (ev) {
      var row = ev.target.closest('.kx-chat-chat');
      if (!row) { return; }
      var id = row.getAttribute('data-id');
      var btn = ev.target.closest('.kx-chat-chat-btn');
      if (!btn) { openChat(id); return; }
      ev.stopPropagation();
      if (btn.getAttribute('data-act') === 'pin') {
        pinChat(id, btn.getAttribute('aria-pressed') !== 'true');
      } else {
        deleteChat(id, row.querySelector('.kx-chat-chat-title').textContent);
      }
    });
    // Up and down move along the chats, Enter opens one, Delete asks to delete
    // it, Esc closes the list and gives the question box back.
    u.chats.addEventListener('keydown', function (ev) {
      var rows = Array.prototype.slice.call(u.chats.querySelectorAll('.kx-chat-chat'));
      var row = document.activeElement && document.activeElement.closest &&
        document.activeElement.closest('.kx-chat-chat');
      var pos = rows.indexOf(row);
      if (ev.key === 'Escape') {
        ev.preventDefault();
        ev.stopPropagation();
        closeChats();
        u.input.focus();
      } else if (ev.key === 'ArrowDown' || ev.key === 'ArrowUp') {
        ev.preventDefault();
        if (!rows.length) { return; }
        pos = ev.key === 'ArrowDown' ? Math.min(rows.length - 1, pos + 1) : Math.max(0, pos - 1);
        rows[pos].focus();
      } else if (ev.key === 'Enter' && row && ev.target === row) {
        ev.preventDefault();
        openChat(row.getAttribute('data-id'));
      } else if (ev.key === 'Delete' && row) {
        ev.preventDefault();
        deleteChat(row.getAttribute('data-id'), row.querySelector('.kx-chat-chat-title').textContent);
      }
    });
    // Esc anywhere in the panel closes the list first, and the panel only at
    // the next press.
    u.panel.addEventListener('keydown', function (ev) {
      if (ev.key !== 'Escape' || u.chats.hidden || ev.target.closest('.kx-chat-name')) { return; }
      ev.preventDefault();
      ev.stopPropagation();
      closeChats();
      u.input.focus();
    }, true);
    // A click anywhere else in the panel closes the list.
    u.panel.addEventListener('mousedown', function (ev) {
      if (u.chats.hidden) { return; }
      if (ev.target.closest('.kx-chat-chats') || ev.target.closest('.kx-chat-hbtn[data-action="chats"]')) { return; }
      closeChats();
    });
  }

  // The first load of the panel in this page: a reply that waited for the
  // page before (closed, reloaded) is closed by the server, not resumed.
  var freshPage = true;
  // The assistant a request of the application named: the next load of the
  // panel asks for it, instead of the one of the screen.
  var requestedProfile = null;

  function loadHistory() {
    // The screen decides which assistant answers, and only here: from this
    // point on the panel carries the profile it was given.
    var view = currentViewName();
    var qs = new URLSearchParams();
    if (view) { qs.set('viewName', view); }
    if (requestedProfile !== null) {
      if (requestedProfile) { qs.set('profile', requestedProfile); }
      requestedProfile = null;
    }
    // Said until the server has heard it: a first load that fails must not
    // turn the next one into an ordinary reopening.
    var fresh = freshPage;
    if (fresh) { qs.set('fresh', '1'); }
    return fetch('kx/chat/panel' + (qs.toString() ? '?' + qs.toString() : ''),
      { headers: { 'X-KittoX': 'true' }, credentials: 'same-origin' })
      .then(function (r) { return r.ok ? r.text() : null; })
      .then(function (t) {
        if (t == null) { return; }
        if (fresh) { freshPage = false; }
        abandonActions(false);
        ui.body.innerHTML = t;
        takeIdentity();
        loaded = true;
        decorateAnswers();
        collectAsked();
        scrollToEnd();
        // A reply may still be in flight from before the panel was closed: pick
        // the waiting up again instead of leaving a bubble that never fills.
        followNewest();
      })
      .catch(function () { /* ignore */ });
  }

  function clearConversation() {
    fetch(withProfile('kx/chat/clear'),
      { method: 'POST', headers: { 'X-KittoX': 'true' }, credentials: 'same-origin' })
      .then(function (r) { if (!r.ok) { kxReportRequestError(r, clearConversation); return null; } return r.text(); })
      .then(function (t) {
        if (t != null) {
          abandonActions(true);
          ui.body.innerHTML = t;
          asked = [];
          askedPos = -1;
          // The server dropped the attachments with the conversation they
          // belonged to: the bar must not keep showing files that are gone.
          setBar('');
          scrollToEnd();
          refreshChats();
        }
      })
      .catch(function () { kxReportRequestError(undefined, clearConversation); });
  }

  function postSend(text, viewName, ctype) {
    skillPicked = {};
    var params = new URLSearchParams();
    params.set('message', text);
    params.set('viewName', viewName || '');
    params.set('controllerType', ctype || '');
    // Which assistant this question is for: the one the panel was opened with,
    // whatever screen is in front now.
    if (profile) { params.set('profile', profile); }
    // The last message this panel shows: the server refuses the question when
    // the conversation has moved on without it (another window opened another
    // chat, or asked something), rather than add it to what the user does not
    // see.
    if (loaded) {
      var shown = ui.body.querySelectorAll('.kx-chat-msg[data-msgid]');
      params.set('last', shown.length ? shown[shown.length - 1].getAttribute('data-msgid') : '');
    }
    // Which model answers: the one chosen in the menu.
    var model = models.length > 1 ? currentModel() : null;
    if (model) { params.set('model', model.name); }
    // What the skills can reach from this page, only when one needs it.
    var catalog = {};
    if (skillsOn.indexOf('open_menu') >= 0) { catalog.menu = collectMenu(); }
    if (skillsOn.indexOf('search') >= 0) { catalog.filters = collectFilters(); }
    if (skillsOn.indexOf('run_command') >= 0) { catalog.toolbars = collectToolbars(); }
    if (skillsOn.indexOf('explain_screen') >= 0) { catalog.screens = collectScreens(); }
    if (skillsOn.indexOf('open_record') >= 0) {
      catalog.lists = collectLists();
      // Its filters are the search's: listed even when search is not offered.
      if (!catalog.filters) { catalog.filters = collectFilters(); }
    }
    // The lists where a new record can be prepared: their fields are described
    // by the server, from the metadata.
    if (skillsOn.indexOf('new_record') >= 0) { catalog.adds = collectAdds(); }
    // The tools that produce a file, of the lists and of the open record.
    if (skillsOn.indexOf('export_file') >= 0) { catalog.files = collectFiles(); }
    // The lists and records whose data can be read.
    if (skillsOn.indexOf('read_data') >= 0) { catalog.reads = collectReads(); }
    // The last error shown: the server tells the model there is one, and gives
    // it the text only when explain_error is called.
    var err = skillsOn.indexOf('explain_error') >= 0 ? freshError() : null;
    if (err) { catalog.error = { text: err.text, view: err.view, field: err.field }; }
    if (catalog.menu || catalog.filters || catalog.toolbars || catalog.screens || catalog.lists ||
        (catalog.adds && catalog.adds.length) || (catalog.files && catalog.files.length) || (catalog.reads && catalog.reads.length) || catalog.error) {
      params.set('skillCatalog', JSON.stringify(catalog));
    }

    fetch('kx/chat/send', {
      method: 'POST',
      headers: { 'X-KittoX': 'true', 'Content-Type': 'application/x-www-form-urlencoded' },
      credentials: 'same-origin',
      body: params.toString()
    })
      .then(function (r) {
        if (r.status === 409) { conversationMoved(text); return null; }
        // Too many replies still being written in this conversation: nothing
        // was recorded, the question goes back in the box.
        if (r.status === 429) {
          if (!ui.input.value) { ui.input.value = text; autosize(); }
          showNote(t('chatBusy', 'The assistant is still answering: wait for it, or stop it, then ask again.'));
          return null;
        }
        if (!r.ok) { kxReportRequestError(r, function () { postSend(text, viewName, ctype); }); return null; }
        return r.text();
      })
      .then(function (t) {
        if (t == null) { return; }
        loaded = true;
        ui.body.insertAdjacentHTML('beforeend', t);
        decorateAnswers();
        scrollToEnd();
        followNewest();
      })
      .catch(function () { kxReportRequestError(undefined, function () { postSend(text, viewName, ctype); }); });
  }

  // The server refused a question because the conversation is not the one
  // this panel shows any more. The panel shows it as it stands and says so;
  // the question goes back in the box - unless it is already there, sent by a
  // request whose answer was lost - and the user decides whether to ask it.
  function conversationMoved(text) {
    stopWaiting();
    (loadHistory() || Promise.resolve()).then(function () {
      var mine = ui.body.querySelectorAll('.kx-chat-user .kx-chat-bubble');
      var last = mine.length ? (mine[mine.length - 1].innerText || '').trim() : '';
      if (last !== text) {
        if (!ui.input.value) { ui.input.value = text; autosize(); }
        showNote(t('chatMoved', 'The conversation changed in another window: this is how it stands now.'));
      }
      refreshChats();
    });
  }

  // The reply to follow is the newest one. An older bubble still pending is a
  // reply left waiting (its page closed, its card never answered): the server
  // closes it when a new question arrives, and here it is shown as closed, its
  // card gone, instead of being followed in place of the new one.
  function followNewest() {
    var all = ui.body.querySelectorAll('.kx-chat-msg[data-pending="1"]');
    if (!all.length) { return; }
    var newest = all[all.length - 1];
    for (var i = 0; i < all.length - 1; i++) { refreshBubble(all[i].getAttribute('data-msgid')); }
    startWaiting(newest.getAttribute('data-msgid'));
    pollReply(newest.getAttribute('data-msgid'));
  }

  function refreshBubble(msgId) {
    if (!msgId) { return; }
    fetch(withProfile('kx/chat/poll/' + encodeURIComponent(msgId)), {
      headers: { 'X-KittoX': 'true' }, credentials: 'same-origin'
    })
      .then(function (r) { return r.ok ? r.text() : null; })
      .then(function (html) {
        var current = ui.body.querySelector('.kx-chat-msg[data-msgid="' + msgId + '"]');
        if (!current || !html) { return; }
        current.outerHTML = html;
        decorateAnswers();
      })
      .catch(function () { /* left as it is */ });
  }

  function sendMessage() {
    var text = (ui.input.value || '').trim();
    if (!text) { return; }
    ui.input.value = '';
    ui.input.style.height = 'auto';
    remember(text);
    postSend(text, currentViewName(), '');
  }

  // ---- one's own questions, under the arrows --------------------------------
  function remember(text) {
    if (asked[asked.length - 1] !== text) { asked.push(text); }
    askedPos = -1;
  }

  function collectAsked() {
    var nodes = ui.body.querySelectorAll('.kx-chat-user .kx-chat-bubble');
    var i;
    asked = [];
    for (i = 0; i < nodes.length; i++) { asked.push(nodes[i].innerText); }
    askedPos = -1;
  }

  // ArrowUp goes back one question, ArrowDown comes forward and past the last
  // one leaves the box empty. While the box holds something that is not one of
  // them, the arrows belong to the text: they only take over from an empty box
  // or from the very beginning of it.
  function browseAsked(ev) {
    if (!asked.length) { return; }
    var atStart = ui.input.selectionStart === 0 && ui.input.selectionEnd === 0;
    if (askedPos < 0 && ui.input.value !== '' && !atStart) { return; }
    ev.preventDefault();
    if (askedPos < 0) { askedPos = asked.length; }
    if (ev.key === 'ArrowUp') { askedPos = Math.max(0, askedPos - 1); }
    else { askedPos = Math.min(asked.length, askedPos + 1); }
    ui.input.value = (askedPos >= asked.length) ? '' : asked[askedPos];
    autosize();
    var end = ui.input.value.length;
    try { ui.input.setSelectionRange(end, end); } catch (e) { /* ignore */ }
  }

  // ---- copy -----------------------------------------------------------------
  // Both flavours at once: the HTML keeps the bold, the lists and the tables for
  // a word processor, the plain text is what an editor or a plain mail gets.
  function copyRich(html, text, btn) {
    var done = function () { flashDone(btn); };
    var fallback = function () {
      // No ClipboardItem, or it was refused: select a hidden node and let the
      // browser put both flavours there, which is what copying a selection has
      // always done.
      var holder = document.createElement('div');
      holder.setAttribute('aria-hidden', 'true');
      holder.style.cssText = 'position:fixed;left:-9999px;top:0;white-space:pre-wrap;user-select:text';
      holder.innerHTML = html;
      document.body.appendChild(holder);
      var ok = false;
      var sel = window.getSelection();
      try {
        var range = document.createRange();
        range.selectNodeContents(holder);
        sel.removeAllRanges();
        sel.addRange(range);
        ok = document.execCommand('copy');
      } catch (e) { ok = false; }
      sel.removeAllRanges();
      document.body.removeChild(holder);
      if (ok) { done(); } else { showNote(t('copyFailed', 'Could not copy to the clipboard')); }
      ui.input.focus();
    };
    if (window.ClipboardItem && navigator.clipboard && navigator.clipboard.write) {
      try {
        var item = new ClipboardItem({
          'text/html': new Blob([html], { type: 'text/html' }),
          'text/plain': new Blob([text], { type: 'text/plain' })
        });
        navigator.clipboard.write([item]).then(done, fallback);
        return;
      } catch (e) { /* down to the selection */ }
    }
    fallback();
  }

  // The button says it took, for a moment, then goes back to what it was.
  function flashDone(btn) {
    if (!btn) { return; }
    var title = btn.title;
    var icon = btn.innerHTML;
    btn.innerHTML = iconHtml('check');
    btn.classList.add('kx-chat-done');
    btn.title = t('copied', 'Copied');
    btn.setAttribute('aria-label', btn.title);
    setTimeout(function () {
      btn.innerHTML = icon;
      btn.classList.remove('kx-chat-done');
      btn.title = title;
      btn.setAttribute('aria-label', title);
    }, 1400);
  }

  function bubbleOf(node) { return node ? node.querySelector('.kx-chat-bubble') : null; }

  function copyAnswer(node, btn) {
    var bubble = bubbleOf(node);
    if (!bubble) { return; }
    copyRich(bubble.innerHTML, bubble.innerText, btn);
  }

  // What a turn is made of, on both sides: the HTML of the bubble, and the text
  // the browser lays out from it - which is why a table copied as text still
  // reads as a table. A reply still being written, and the errors, are not the
  // conversation: the printed document leaves them out too.
  function copyConversation(btn) {
    var nodes = ui.body.querySelectorAll('.kx-chat-msg[data-msgid]');
    var html = '', text = '', i, node, bubble, who;
    for (i = 0; i < nodes.length; i++) {
      node = nodes[i];
      if (node.hasAttribute('data-pending') || node.hasAttribute('data-error')) { continue; }
      bubble = bubbleOf(node);
      if (!bubble) { continue; }
      who = node.classList.contains('kx-chat-user') ? t('question', 'Question') : assistantName();
      html += '<p><strong>' + who + '</strong></p>' + bubble.innerHTML;
      text += plain(who) + ':\n' + bubble.innerText + '\n\n';
    }
    if (!html) { showNote(t('nothingYet', 'There is nothing to print yet.')); return; }
    copyRich('<div>' + html + '</div>', text, btn);
  }

  // ---- print ----------------------------------------------------------------
  // The document is built by the server (kx/chat/print) and opens in a tab of
  // its own, where it prints itself: a drawer of a dark theme printed is a black
  // rectangle, so what goes on paper is a document and not this panel.
  function printConversation() {
    var nodes = ui.body.querySelectorAll('.kx-chat-msg[data-msgid]:not([data-pending]):not([data-error])');
    if (!nodes.length) { showNote(t('nothingYet', 'There is nothing to print yet.')); return; }
    window.open(withProfile('kx/chat/print'), '_blank', 'noopener');
  }

  // ---- the copy button of an answer -----------------------------------------
  // Added after every swap and after every poll that replaced a bubble: the node
  // that had one is gone. Only a finished answer gets it.
  function decorateAnswers() {
    var nodes = ui.body.querySelectorAll(
      '.kx-chat-assistant[data-msgid]:not([data-pending]):not([data-error])');
    var i, node, btn;
    for (i = 0; i < nodes.length; i++) {
      node = nodes[i];
      if (node.querySelector('.kx-chat-copy')) { continue; }
      btn = el('button', 'kx-chat-copy', iconHtml('content_copy'));
      btn.type = 'button';
      btn.title = t('copyAnswer', 'Copy this answer');
      btn.setAttribute('aria-label', btn.title);
      node.appendChild(btn);
      markNumberCells(node);
    }
  }

  // The cells of a table that hold only a number or an amount ("3.433,32 €",
  // "-12%", "2"): on one line and to the right, so an amount never breaks
  // before its currency and the text columns take the width that is left.
  var NUMBER_CELL = /^[-+\u2212]?[\u20ac$\u00a3]?\s?[\d.,'\u00a0\u202f ]*\d[\d.,'\u00a0\u202f ]*\s?(%|\u20ac|\$|\u00a3|[A-Z]{3})?$/;
  function markNumberCells(node) {
    node.querySelectorAll('.kx-chat-bubble td').forEach(function (td) {
      if (NUMBER_CELL.test((td.textContent || '').trim())) { td.classList.add('kx-chat-num'); }
    });
  }

  // Contextual trigger: a view's "?" help button opens the chat and asks a
  // contextual question, passing the controller type so the answer is anchored
  // to the right documentation page.
  function openForView(viewName, label, ctype, question) {
    if (!ui) { return; }
    open();
    afterPanel(function () { postSend(question || label || 'Help', viewName, ctype); });
  }

  // Runs fn once the panel holds its conversation. A question sent while the
  // first load is still on its way would be wiped by it (the load replaces the
  // body), and would leave without the assistant's skills, which only arrive
  // with it.
  function afterPanel(fn) {
    var wait = (!loaded && historyLoading) ? historyLoading : Promise.resolve();
    wait.then(fn, fn);
  }

  // ---- the last error shown, for explain_error ------------------------------
  // The message of the last error or warning dialog, or of the field the form
  // refused, with the view it was shown on and the field: the server reads it
  // only when the model calls explain_error, and hides its values unless the
  // assistant may read what the screen shows.
  var lastError = null;
  var ERROR_MAX_AGE = 15 * 60 * 1000;

  function formView(node) {
    var form = (node && node.closest && node.closest('form[id^="kx-form-"]')) ||
      document.querySelector('form[data-mode][id^="kx-form-"]');
    return form ? form.id.substring('kx-form-'.length) : currentViewName();
  }

  function noteError(text, view, field) {
    text = (text || '').trim();
    if (!text) { return; }
    lastError = { text: text.substring(0, 1000), view: view || '', field: field || '', at: Date.now() };
  }

  function freshError() {
    return (lastError && Date.now() - lastError.at < ERROR_MAX_AGE) ? lastError : null;
  }

  // An error or warning dialog: noted, and given a button that asks the
  // assistant about it. Not a fatal one, whose OK reloads the page.
  function takeErrorDialog(dlg) {
    var header = dlg.querySelector('.kx-msgbox-header');
    if (!header || !(header.classList.contains('kx-msgbox-error') ||
        header.classList.contains('kx-msgbox-warning'))) { return; }
    var footer = dlg.querySelector('.kx-msgbox-footer');
    if (!footer || footer.querySelector('button[onclick*="reload"]')) { return; }
    var body = dlg.querySelector('.kx-msgbox-body');
    noteError(body ? body.innerText : '', formView(null), '');
    if (skillsOn.indexOf('explain_error') < 0 || footer.querySelector('.kx-msgbox-ask')) { return; }
    var b = document.createElement('button');
    b.type = 'button';
    b.className = 'kx-msgbox-ask';
    var face = (window.KX_CFG || {}).helpChatIcon;
    if (face) {
      var img = document.createElement('img');
      img.className = 'kx-msgbox-ask-face';
      img.alt = '';
      img.src = picUrl(face, 'assistants');
      b.appendChild(img);
    }
    b.appendChild(document.createTextNode(tText('chatAskError', 'Ask the assistant')));
    b.addEventListener('click', function (ev) {
      ev.stopPropagation();
      var overlay = dlg.closest('.kx-msgbox-overlay');
      if (overlay) { overlay.remove(); }
      askAboutError();
    });
    footer.insertBefore(b, footer.firstChild);
  }

  function askAboutError() {
    open();
    afterPanel(function () {
      postSend(tText('chatErrorQuestion', 'Why did this error appear, and what should I do?'),
        currentViewName(), '');
    });
  }

  // A request of the application (a tool such as AskAssistant) was sent by the
  // server: the question and its reply are already in the conversation of
  // that assistant. The panel opens on it, reloaded, and follows the reply.
  function showRequest(marker) {
    var reqProfile = marker.getAttribute('data-profile') || '';
    if (marker.parentNode) { marker.parentNode.removeChild(marker); }
    if (!ui) { return; }
    stopWaiting();
    requestedProfile = reqProfile;
    // Said at once, so the bar of the attachments asks for this assistant's;
    // the panel endpoint confirms it with the identity it returns.
    profile = reqProfile;
    loaded = false;
    if (isOpen) {
      historyLoading = loadHistory();
      loadAttachments();
    } else {
      open(true);
    }
  }

  function watchErrors() {
    new MutationObserver(function (mutations) {
      mutations.forEach(function (m) {
        m.addedNodes.forEach(function (node) {
          if (node.nodeType !== 1 || !node.querySelector) { return; }
          var req = node.classList.contains('kx-chat-request') ? node : node.querySelector('.kx-chat-request');
          if (req) { showRequest(req); return; }
          var dlg = node.classList.contains('kx-msgbox-dialog') ? node : node.querySelector('.kx-msgbox-dialog');
          if (dlg) { takeErrorDialog(dlg); }
        });
      });
    }).observe(document.body, { childList: true, subtree: true });
    // A field the form refuses (required, too long, a pattern): the browser's
    // own bubble, with the field it is about. The first of a burst is the one
    // the form shows.
    document.addEventListener('invalid', function (ev) {
      var f = ev.target;
      var form = f && f.closest && f.closest('form[id^="kx-form-"]');
      if (!form) { return; }
      if (lastError && lastError.field && Date.now() - lastError.at < 500) { return; }
      var name = f.name || '';
      var wrap = f.closest('.kx-form-lookup-wrapper');
      var key = wrap && wrap.querySelector('input[type="hidden"][name]');
      if (key) { name = key.name; }
      var label = form.querySelector('label[for="' + f.id + '"]');
      noteError((label ? label.textContent.trim().replace(/[*:]+$/, '') + ': ' : '') +
        (f.validationMessage || tText('requiredField', 'Required field')),
        form.id.substring('kx-form-'.length), name);
    }, true);
  }

  // ---- Skills: what the assistant may do in the application ----
  // The server says what the model asked (data-action on the pending bubble);
  // the browser carries it out, because it is what can see the screen and act
  // on it. Each executor returns a promise of {ok, text}: the text goes back
  // to the model. An application adds its own with kxChat.registerSkill.
  var skills = {
    get_screen: function () {
      var tabs = [];
      document.querySelectorAll('.kx-tab-button[data-view]').forEach(function (b) {
        var label = (b.textContent || '').trim();
        tabs.push(label + (b.classList.contains('kx-tab-active') ? ' (active)' : ''));
      });
      var active = document.querySelector('.kx-tab-active[data-view]');
      var text = active
        ? 'The user is looking at "' + (active.textContent || '').trim() + '".'
        : 'No screen is open: the user is on the home page.';
      if (tabs.length) { text += ' Open tabs: ' + tabs.join(', ') + '.'; }
      return Promise.resolve({ ok: true, text: text });
    },
    // Clicks the item, the way the user would: whatever the menu does on a
    // click (a tab, a dialog, a wizard) happens, and nothing else can.
    open_menu: {
      invalid: function (args) { return findMenuItem(args.id) ? '' : 'No menu item has the id "' + args.id + '".'; },
      // An item that is a tool does not open a screen: clicking it runs the
      // tool. The server marks those, and the user is asked first - as for the
      // same tool in a toolbar.
      requiresConfirm: function (args) {
        var item = findMenuItem(args.id);
        return !!item && item.getAttribute('data-kx-confirm') === 'ask';
      },
      describe: function (args) {
        var item = findMenuItem(args.id);
        return tText('skillOpen', 'Open:') + ' ' + (item ? menuPath(item).path : String(args.id || ''));
      },
      // Answers once the screen has loaded (on a phone the drawer menu takes
      // longer), with what the next tool needs to know about it: the model's
      // catalog was collected before the screen was there.
      run: function (args) {
        var item = findMenuItem(args.id);
        if (!item) { return { ok: false, text: 'No menu item has the id "' + args.id + '".' }; }
        var where = menuPath(item).path;
        var loaded = waitLoaded(10000);
        item.click();
        return loaded.then(function (state) {
          var text = 'Opened "' + where + '".';
          if (state === 'timeout') { return { ok: true, text: text + ' The screen is still loading: wait a moment before using it.' }; }
          return { ok: true, text: text + screenNote(String(args.id)) };
        });
      }
    },
    // Fills the filters of a list and runs the search: the panel's button
    // where it has one, otherwise the search the filters run by themselves.
    search: {
      invalid: function (args) { return searchPlan(args).error || ''; },
      describe: function (args) {
        var plan = searchPlan(args);
        return tText('skillSearch', 'Search:') + ' ' + (plan.error ? String(args.view || '') : plan.title + ' \u203a ' + plan.text);
      },
      run: function (args) {
        var plan = searchPlan(args);
        if (plan.error) { return { ok: false, text: plan.error }; }
        return runSearch(plan);
      }
    },
    // Presses a toolbar button, the way the user would: whatever the button
    // does (a form, its own confirmation, a download) happens, nothing else.
    // With a row the row is selected first: the user always confirms that,
    // since which row the assistant picked is what the card shows.
    run_command: {
      invalid: function (args) { return findCommand(args).error || ''; },
      // Not waived when the command would act on a row the assistant picked:
      // with "row", or on the row another skill selected for this reply
      // (open_record) - which row it is, is what the user confirms.
      waivesConfirm: function (args) {
        var c = findCommand(args);
        return !c.error && !c.row && c.btn.getAttribute('data-kx-confirm') === 'no' &&
          !(c.selected && skillPicked[String(args.view || '')] === c.selected.getAttribute('data-key'));
      },
      describe: function (args) {
        var c = findCommand(args);
        if (c.error) { return tText('skillCommand', 'Run:') + ' ' + String(args.command || ''); }
        var what = c.title + ' \u203a ' + c.label;
        var target = c.row || c.selected;
        if (target) {
          var summary = rowSummary(target);
          what += ' \u203a ' + tText('skillRow', 'row') + (c.row ? ' ' + c.rowNumber : '') + (summary ? ' (' + summary + ')' : '');
          // The record the user is asked about: checked again when it runs.
          cardRow.set(args, target.getAttribute('data-key'));
        }
        return tText('skillCommand', 'Run:') + ' ' + what;
      },
      run: function (args) {
        var c = findCommand(args);
        if (c.error) { return { ok: false, text: c.error }; }
        // The card named a record; the list was sorted, filtered or reloaded
        // since, and that place - or the selection - is another record's now.
        var target = c.row || c.selected;
        if (cardRow.has(args) && (!target || target.getAttribute('data-key') !== cardRow.get(args))) {
          return { ok: false, text: 'Not done: the list "' + c.title + '" changed after the user was asked, and the row is not the same record any more. Look at the list again before asking.' };
        }
        if (c.row) {
          skillPicked[String(args.view || '')] = c.row.getAttribute('data-key');
          c.row.click();
          if (c.row.scrollIntoView) { c.row.scrollIntoView({ block: 'nearest' }); }
          if (commandState(c.btn)) { return { ok: false, text: 'Row ' + c.rowNumber + ' could not be selected in "' + c.title + '".' }; }
        }
        c.btn.click();
        return { ok: true, text: 'Pressed "' + c.label + '" in "' + c.title + '"' + (c.row ? ' on row ' + c.rowNumber : '') + '.' };
      }
    },
    // Produces a file with a tool of a list or of the open record and offers
    // it in the chat: nothing is saved by the browser on its own.
    export_file: {
      invalid: function (args) { return findFileTool(args).error || ''; },
      // Asked when the application wants it asked: for the chat
      // (HelpChatAction: Confirm) or of anyone who presses the button (the
      // tool's ConfirmationMessage, which the chat does not get to skip).
      requiresConfirm: function (args) {
        var f = findFileTool(args);
        return !f.error && (f.btn.getAttribute('data-kx-file') === 'ask' || !!f.btn.getAttribute('data-confirm'));
      },
      describe: function (args) {
        var f = findFileTool(args);
        if (f.error) { return tText('skillFile', 'File:') + ' ' + String(args.tool || ''); }
        var ask = f.btn.getAttribute('data-confirm') || '';
        return tText('skillFile', 'File:') + ' ' + f.title + ' \u203a ' + f.label + (ask ? ' \u2014 ' + ask : '');
      },
      run: function (args) {
        var f = findFileTool(args);
        if (f.error) { return { ok: false, text: f.error }; }
        return produceFile(f.btn).then(function (res) {
          // What the button does after its tool ran: the list shows the change.
          if (res.ok !== false && f.btn.getAttribute('data-autorefresh') && f.btn.getAttribute('data-view')) {
            try { kxGrid.refreshData(f.btn.getAttribute('data-view')); } catch (e) { /* the file matters more */ }
          }
          if (!res.file) { return res; }
          return { ok: true, file: res.file,
            text: 'Produced "' + res.file.name + '" (' + sizeText(res.file.blob.size) + ') with "' + f.label +
              '" of "' + f.title + '": it is offered to the user as a link under this reply.' };
        });
      }
    },
    // Reads the data the user sees and sends it to the service: always asked,
    // with the rows and the columns that would leave, as the server filtered
    // them (only readable columns, at most Skills/ReadDataMaxRows rows).
    read_data: {
      // The card is this skill's own, after the rows are read and counted.
      waivesConfirm: function () { return true; },
      run: function (args, bubble) {
        var target = findReadTarget(args);
        if (target.error) { return { ok: false, text: target.error }; }
        return readRows(target).then(function (read) {
          if (read.error) { return { ok: false, text: read.error }; }
          var body = new URLSearchParams();
          body.set('view', target.view);
          body.set('scope', target.scope);
          body.set('title', target.title);
          body.set('total', String(read.total));
          body.set('rows', JSON.stringify(read.rows));
          var chosen = currentModel();
          if (chosen) { body.set('model', chosen.name); }
          return fetch(withProfile('kx/chat/readdata'), {
            method: 'POST', credentials: 'same-origin', body: body,
            headers: { 'X-KittoX': 'true', 'Content-Type': 'application/x-www-form-urlencoded' }
          }).then(function (r) { return r.ok ? r.json() : { ok: false, report: 'HTTP ' + r.status }; })
            .then(function (j) {
              if (!j.ok) { return { ok: false, text: j.report || 'Nothing to read.' }; }
              // The server's title: the view's own where the page has no tab.
              var title = j.title || target.title;
              var what = target.scope === 'record'
                ? tText('skillReadRecord', 'the record open in') + ' "' + title + '"'
                : j.count + ' ' + (j.count === 1 ? tText('skillReadRow', 'row of') : tText('skillReadRows', 'rows of')) +
                  ' "' + title + '"';
              return askConfirm(bubble, { name: 'read_data', args: args,
                describeText: tText('skillRead', 'Send to the assistant:') + ' ' + what +
                  ' (' + tText('skillReadColumns', 'columns:') + ' ' + j.columns + ')' +
                  // Where the data goes: the service and the model, as configured.
                  (j.service ? ' \u2192 ' + j.service : '') })
                .then(function (ok) {
                  if (!ok) { return { ok: false, text: 'The user did not agree to send the data.' }; }
                  return { ok: true, text: j.text };
                });
            });
        });
      }
    },
    // Opens a record of a list on screen, the way the user would: searches
    // first when filters are given, then selects the row and presses View (or
    // Edit). Several rows: nothing is opened, the user sees them and says which.
    open_record: {
      invalid: function (args) {
        var o = findOpenable(args.view);
        if (o.error) { return o.error; }
        return args.filters && args.filters.length ? (searchPlan(args).error || '') : '';
      },
      describe: function (args) {
        var o = findOpenable(args.view);
        var what = o.error ? String(args.view || '') : o.title;
        if (args.filters && args.filters.length) {
          var plan = searchPlan(args);
          if (!plan.error) { what += ' › ' + plan.text; }
        }
        if (args.row) { what += ' › #' + args.row; }
        return tText('skillRecord', 'Open record:') + ' ' + what;
      },
      run: function (args) {
        var o = findOpenable(args.view);
        if (o.error) { return { ok: false, text: o.error }; }
        var searched = Promise.resolve(null);
        if (args.filters && args.filters.length) {
          var plan = searchPlan(args);
          if (plan.error) { return { ok: false, text: plan.error }; }
          searched = runSearch(plan);
        }
        return searched.then(function (s) {
          return openRow(args.view, args.row, s ? s.text + ' ' : '');
        });
      }
    },
    // The form of a new record with the values already in it: the server
    // checks them against the fields and resolves the lookups, the form of the
    // list opens as its Add button would open it, and the user saves.
    new_record: {
      invalid: function (args) { return findAddable(args.view).error || ''; },
      describe: function (args) {
        var a = findAddable(args.view);
        var what = a.error ? String(args.view || '') : a.title;
        var vals = (args.values || []).map(function (v) {
          return String((v && v.field) || '') + ' = ' + String((v && v.value) || '');
        });
        if (vals.length) { what += ' \u203a ' + vals.join(', '); }
        return tText('skillNewRecord', 'New record:') + ' ' + what;
      },
      run: function (args) {
        var a = findAddable(args.view);
        if (a.error) { return { ok: false, text: a.error }; }
        var body = new URLSearchParams();
        body.set('view', args.view);
        body.set('values', JSON.stringify(args.values || []));
        var failed = { ok: false, text: 'The form of the new record could not be prepared.' };
        return fetch(withProfile('kx/chat/prefill'), {
          method: 'POST', headers: { 'X-KittoX': 'true' }, credentials: 'same-origin', body: body
        })
          .then(function (r) { return r.ok ? r.json() : null; })
          .then(function (res) {
            if (!res) { return failed; }
            if (!res.ok) { return { ok: false, text: res.report || failed.text }; }
            // Nothing could be set and a field was not recognised: no empty
            // form; the report lists the fields, and the model can try again.
            if (!res.prefill && /there is no such field/.test(res.report || '')) {
              return { ok: false, text: 'Nothing was opened: no value could be set.\n' + res.report };
            }
            kxGrid.openForm(args.view, 'add', '', res.prefill ? 'prefill=' + encodeURIComponent(res.prefill) : '');
            return { ok: true, text: 'Opened the form of a new record of "' + a.title + '". Nothing is saved: ' +
              'the user checks the form and saves it.\n' + (res.report || '') };
          })
          .catch(function () { return failed; });
      }
    }
  };
  var actionsRunning = {};
  // The rows a skill selected while answering the question in course, by
  // view: a command that would act on one of them is always confirmed.
  var skillPicked = {};
  // The record each card of run_command named (the call's arguments -> key).
  var cardRow = new WeakMap();
  var ABANDONED = {};
  var skillsOn = [];
  var historyLoading = null;

  // Every item of every menu on the page (tree, menu bar, tiles), marked by
  // the server with data-kx-menu when it rendered them for this user. One per
  // view: the same function in two menus is one item.
  function menuPath(item) {
    var parts = [];
    var label = (item.getAttribute('data-label') || item.textContent || '').trim();
    for (var n = item.parentElement; n && n !== document.body; n = n.parentElement) {
      if (n.tagName === 'DETAILS') {
        var sum = n.querySelector(':scope > summary');
        if (sum) { parts.unshift(sum.textContent.trim()); }
      } else if (n.classList && n.classList.contains('kx-menubar-dropdown')) {
        var btn = n.querySelector(':scope > button');
        if (btn) { parts.unshift(btn.textContent.trim()); }
      }
    }
    parts.push(label);
    return { label: label, path: parts.join(' \u203a ') };
  }

  // Resolves when the requests a click started have all settled: 'loaded',
  // 'none' when the click started none (a tab already open), 'timeout'. A
  // view often loads in steps (the view, then its rows): a short quiet time
  // after the last one tells it is done.
  function waitLoaded(ms) {
    return new Promise(function (resolve) {
      var active = 0, started = false, quiet = null, done = false;
      var root = document.body;
      function finish(state) {
        if (done) { return; }
        done = true;
        root.removeEventListener('htmx:beforeRequest', onStart);
        root.removeEventListener('htmx:afterSettle', onEnd);
        root.removeEventListener('htmx:afterRequest', onFail);
        clearTimeout(quiet); clearTimeout(none); clearTimeout(limit);
        resolve(state);
      }
      function onStart() { started = true; active++; clearTimeout(quiet); }
      function settle() {
        active = Math.max(0, active - 1);
        if (active === 0) { clearTimeout(quiet); quiet = setTimeout(function () { finish('loaded'); }, 300); }
      }
      function onEnd() { settle(); }
      // A failed request does not settle.
      function onFail(e) { if (e.detail && e.detail.failed) { settle(); } }
      root.addEventListener('htmx:beforeRequest', onStart);
      root.addEventListener('htmx:afterSettle', onEnd);
      root.addEventListener('htmx:afterRequest', onFail);
      var none = setTimeout(function () { if (!started) { finish('none'); } }, 500);
      var limit = setTimeout(function () { finish('timeout'); }, ms);
    });
  }

  // What the screen of a view offers now, for the tools that come next: its
  // list (loaded or not), its search filters, whether its data can be read.
  function screenNote(view) {
    var parts = [];
    var body = document.getElementById('kx-list-body-' + view);
    var form = document.getElementById('kx-filter-form-' + view);
    var fields = form && visible(form) ? filterFields(form) : [];
    if (body && visible(body)) {
      if (body.hasAttribute('data-kx-unloaded')) {
        // Refresh loads every row; a search loads what it selects.
        var refresh = document.querySelector('#kx-list-toolbar-' + CSS.escape(view) + ' [data-kx-cmd="Refresh"]');
        var ways = [];
        if (fields.length && skillsOn.indexOf('search') >= 0) { ways.push('run search on view ' + view + ' with what the user is looking for'); }
        if (refresh && skillsOn.indexOf('run_command') >= 0) { ways.push('press Refresh with run_command to show every row'); }
        parts.push('Its list (view ' + view + ') shows no rows until it is searched or refreshed: ' +
          (ways.length ? ways.join(', or ') : 'ask the user to search or press Refresh') + '.');
      } else {
        parts.push('Its list (view ' + view + ') shows ' + shownRows(view).length + ' rows' +
          (skillsOn.indexOf('read_data') >= 0 ? ', and read_data can read it.' : '.'));
      }
    }
    if (fields.length && skillsOn.indexOf('search') >= 0) {
      parts.push('Search filters of view ' + view + ': ' + fields.map(function (f) {
        return f.id + ' "' + (f.label || '') + '" (' + (f.kind || 'text') + ')';
      }).join(', ') + '.');
    }
    // The commands of its toolbar: the catalog the model holds was collected
    // before this screen existed, so without them it believes there are none.
    var bar = document.getElementById('kx-list-toolbar-' + view);
    if (bar && visible(bar) && skillsOn.indexOf('run_command') >= 0) {
      var cmds = [].slice.call(bar.querySelectorAll('[data-kx-cmd]')).filter(function (b) {
        return commandState(b) !== 'not allowed';
      });
      if (cmds.length) {
        var shown = shownRows(view).length;
        parts.push('Commands of view ' + view + ' (run_command): ' + cmds.map(function (b) {
          var st = commandState(b);
          return b.getAttribute('data-kx-cmd') + ' "' + commandLabel(b) + '"' + (st ? ' (' + st + ')' : '');
        }).join(', ') + '.' + (cmds.some(function (b) { return commandState(b); })
          ? ' A command that needs a selected row takes "row": ' + (shown === 1
            ? 'the list shows one row, pass row 1 and the user confirms it.'
            : 'the position of the row the user means; ask if the user did not say.') : ''));
      }
    }
    var rec = document.getElementById('kx-form-' + view);
    if (rec && visible(rec)) { parts.push('A record of view ' + view + ' is open in a form.'); }
    return parts.length ? ' ' + parts.join(' ') : '';
  }

  function collectMenu() {
    var seen = {}, list = [];
    document.querySelectorAll('[data-kx-menu]').forEach(function (item) {
      var id = item.getAttribute('data-kx-menu');
      if (!id || seen[id]) { return; }
      seen[id] = true;
      var p = menuPath(item);
      list.push({ id: id, label: p.label, path: p.path });
    });
    return list;
  }

  // The filter panels of the lists on screen (not those in a hidden tab):
  // every field f_N with its label, its kind, its value and, for a choice, the
  // choices. Read from the page as rendered, so whatever kind a filter is, it
  // is described by what the user sees.
  function visible(el) { return !!(el && (el.offsetParent || el.getClientRects().length)); }

  function filterFields(form) {
    var fields = {}, order = [];
    form.querySelectorAll('[name^="f_"]').forEach(function (el) {
      var m = /^(f_\d+)(?:__(date|time))?$/.exec(el.name);
      if (!m) { return; }
      var id = m[1], f = fields[id];
      if (!f) { f = fields[id] = { id: id, els: [] }; order.push(id); }
      f.els.push(el);
      if (m[2]) { f.kind = 'datetime YYYY-MM-DDTHH:MM'; f[m[2]] = el; return; }
      if (el.tagName === 'SELECT') {
        f.kind = 'choice';
        f.options = [].slice.call(el.options).filter(function (o) { return o.value !== ''; })
          .map(function (o) { return { key: o.value, label: o.textContent.trim() }; });
      } else if (el.classList.contains('kx-filter-btnlist-value')) {
        var list = el.previousElementSibling;
        f.buttons = list;
        f.kind = list && list.getAttribute('data-single') === 'true' ? 'choice' : 'choices, comma separated';
        f.options = list ? [].slice.call(list.querySelectorAll('.kx-filter-btn')).map(function (b) {
          return { key: b.getAttribute('data-key'), label: b.textContent.trim() };
        }) : [];
      } else if (el.type === 'checkbox') {
        f.kind = 'checkbox true/false';
      } else if (el.classList.contains('kx-input-date')) {
        f.kind = 'date YYYY-MM-DD';
      } else if (el.classList.contains('kx-input-time')) {
        f.kind = 'time HH:MM';
      } else if (el.type === 'number') {
        f.kind = 'number';
      } else {
        f.kind = 'text';
      }
    });
    return order.map(function (id) {
      var f = fields[id];
      // The label is the one before the field in its row.
      var n = f.buttons || f.els[0];
      while (n && n.parentElement && !n.parentElement.classList.contains('kx-filter-row')) { n = n.parentElement; }
      for (var p = n && n.previousElementSibling; p; p = p.previousElementSibling) {
        if (p.classList.contains('kx-filter-label')) { f.label = p.textContent.trim(); break; }
      }
      f.label = f.label || id;
      return f;
    });
  }

  function filterValue(f) {
    var el = f.els[0];
    if (f.date) { return f.date.value ? f.date.value + (f.time && f.time.value ? 'T' + f.time.value : '') : ''; }
    if (el.type === 'checkbox') { return el.checked ? 'true' : ''; }
    return el.value || '';
  }

  function filterPanels() {
    return [].slice.call(document.querySelectorAll('[id^="kx-filter-form-"]')).filter(function (form) {
      // Filters/HelpChatAction: Never.
      if (form.getAttribute('data-kx-skill') === 'never') { return false; }
      return visible(form.closest('.kx-filter-panel') || form);
    });
  }

  function panelTitle(form) {
    var panel = form.closest('.kx-filter-panel');
    var t = panel && panel.querySelector('.kx-panel-title');
    return t ? t.textContent.trim() : '';
  }

  function collectFilters() {
    return filterPanels().map(function (form) {
      return {
        view: form.id.substring('kx-filter-form-'.length),
        title: panelTitle(form),
        fields: filterFields(form).map(function (f) {
          var o = { id: f.id, label: f.label, kind: f.kind, value: filterValue(f) };
          if (f.options) { o.options = f.options; }
          return o;
        })
      };
    });
  }

  // The keys a value names, for a choice: by key or by label, case ignored.
  function matchOptions(f, value) {
    var wanted = String(value).split(f.kind === 'choice' ? /\u0000/ : ',')
      .map(function (v) { return v.trim().toLowerCase(); }).filter(Boolean);
    var keys = [];
    for (var i = 0; i < wanted.length; i++) {
      var hit = f.options.filter(function (o) {
        return o.key.toLowerCase() === wanted[i] || o.label.toLowerCase() === wanted[i];
      })[0];
      if (!hit) { return null; }
      keys.push(hit.key);
    }
    return keys;
  }

  function searchPlan(args) {
    var form = document.getElementById('kx-filter-form-' + (args.view || ''));
    if (!form || form.getAttribute('data-kx-skill') === 'never' || !visible(form.closest('.kx-filter-panel') || form)) {
      return { error: 'No search filters of the view "' + args.view + '" are on screen.' };
    }
    var fields = {};
    filterFields(form).forEach(function (f) { fields[f.id] = f; });
    var steps = [], said = [];
    var list = Array.isArray(args.filters) ? args.filters : [];
    for (var i = 0; i < list.length; i++) {
      var f = fields[list[i] && list[i].id];
      if (!f) {
        return { error: 'The view "' + args.view + '" has no search field "' + (list[i] && list[i].id) + '". Its fields are: ' +
          filterFields(form).map(function (x) { return x.id + ' "' + (x.label || '') + '" (' + (x.kind || 'text') + ')'; }).join(', ') + '.' };
      }
      var v = list[i].value === null || list[i].value === undefined ? '' : String(list[i].value).trim();
      var step = { f: f, value: v };
      if (f.options && v !== '') {
        step.keys = matchOptions(f, v);
        if (!step.keys || !step.keys.length) {
          return { error: 'The field "' + f.label + '" has no choice "' + v + '". The choices are: ' +
            f.options.map(function (o) { return o.key + (o.label !== o.key ? ' (' + o.label + ')' : ''); }).join(', ') + '.' };
        }
        v = step.keys.map(function (k) {
          return f.options.filter(function (o) { return o.key === k; })[0].label;
        }).join(', ');
      }
      steps.push(step);
      said.push(f.label + ' = ' + (v === '' ? '\u2205' : v));
    }
    if (!steps.length) { return { error: 'No filter was given.' }; }
    return { form: form, steps: steps, text: said.join('; '), title: panelTitle(form) || args.view };
  }

  // Writes a value into a filter field without letting it fire its own
  // request: one search runs at the end, for all of them.
  function setFilter(step) {
    var f = step.f, el = f.els[0], v = step.value;
    if (f.date) {
      var parts = v.split('T');
      kxDate.setValue(f.date, parts[0] || '');
      if (f.time) { kxDate.setValue(f.time, parts[1] ? parts[1].substring(0, 5) : ''); }
      return f.date;
    }
    if (f.buttons) {
      var keys = step.keys || [];
      f.buttons.querySelectorAll('.kx-filter-btn').forEach(function (b) {
        b.classList.toggle('kx-active', keys.indexOf(b.getAttribute('data-key')) >= 0);
      });
      el.value = keys.join(',');
      return el;
    }
    if (el.tagName === 'SELECT') { el.value = step.keys ? step.keys[0] : ''; return el; }
    if (el.type === 'checkbox') { el.checked = /^(true|1|yes|on)$/i.test(v); return el; }
    if (el._flatpickr && window.kxDate) { kxDate.setValue(el, v); return el; }
    el.value = v;
    return el;
  }

  // The event an element's hx-trigger listens to first ('input changed
  // delay:300ms, search' -> input).
  function triggerOf(el) {
    var t = (el.getAttribute('hx-trigger') || 'change').trim();
    return (/^[a-zA-Z:-]+/.exec(t) || ['change'])[0];
  }

  function runSearch(plan) {
    var last = null;
    plan.steps.forEach(function (s) { last = setFilter(s); });
    var view = plan.form.id.substring('kx-filter-form-'.length);
    var body = document.getElementById('kx-list-body-' + view);
    var done = new Promise(function (resolve) {
      var timer = setTimeout(resolve, 8000);
      function settled(e) {
        if (body && e.detail && e.detail.target !== body) { return; }
        clearTimeout(timer);
        document.body.removeEventListener('htmx:afterSettle', settled);
        resolve();
      }
      document.body.addEventListener('htmx:afterSettle', settled);
    });
    // The panel's button, where there is one; otherwise the filters search as
    // soon as they change, and every one of them sends the whole panel: one
    // change is enough.
    var apply = (plan.form.closest('.kx-filter-panel') || plan.form).querySelector('.kx-filter-apply-btn');
    if (apply) {
      apply.click();
    } else {
      var trig = last && last.hasAttribute('hx-trigger') ? last : plan.form.querySelector('[hx-trigger]');
      if (trig) { trig.dispatchEvent(new Event(triggerOf(trig), { bubbles: true })); }
    }
    return done.then(function () {
      return { ok: true, text: 'Searched in "' + plan.title + '": ' + plan.text + '.' };
    });
  }

  // The toolbars of the lists on screen: every button the server marked with
  // data-kx-cmd. A button the user may not press (disabled by the access
  // control) is left out; one that waits for a selected row says so.
  function toolbarView(bar) { return bar.id.substring('kx-list-toolbar-'.length); }

  // The tab of the view; a detail grid has none, its toolbar carries the title.
  function viewTitle(view) {
    var tab = document.querySelector('.kx-tab-button[data-view="' + CSS.escape(view) + '"]');
    if (tab) { return tab.textContent.replace(/\u00d7/g, '').trim(); }
    var bar = document.getElementById('kx-list-toolbar-' + view);
    return bar ? (bar.getAttribute('data-kx-title') || '').trim() : '';
  }

  function requiresSelection(btn) {
    return btn.classList.contains('kx-requires-selection') || btn.getAttribute('data-requiresel') === 'true';
  }

  function commandState(btn) {
    var off = btn.disabled || btn.classList.contains('disabled');
    if (!off) { return ''; }
    return requiresSelection(btn) ? 'needs a selected row' : 'not allowed';
  }

  function commandLabel(btn) {
    var l = btn.querySelector('.kx-btn-label');
    return (btn.getAttribute('title') || (l ? l.textContent : '') || btn.getAttribute('data-kx-cmd')).trim();
  }

  function toolbarBars() {
    return [].slice.call(document.querySelectorAll('[id^="kx-list-toolbar-"]')).filter(visible);
  }

  // The views open in tabs, the active one first: only names, the server
  // checks each against the user's rights and reads the rest from the metadata.
  function collectScreens() {
    var names = [];
    var active = document.querySelector('.kx-tab-active[data-view]');
    if (active) { names.push(active.getAttribute('data-view')); }
    document.querySelectorAll('.kx-tab-button[data-view]').forEach(function (b) {
      var name = b.getAttribute('data-view');
      if (name && names.indexOf(name) < 0) { names.push(name); }
    });
    return names.slice(0, 8);
  }

  // The rows a list shows now (a row of a collapsed group is not shown).
  function shownRows(view) {
    var body = document.getElementById('kx-list-body-' + view);
    if (!body || !visible(body)) { return []; }
    return [].slice.call(body.querySelectorAll('[data-key]')).filter(visible);
  }

  // What the card shows of a row: the text of its first cells. Only in the
  // card, in the user's browser: nothing of it goes to the service.
  function rowSummary(tr) {
    var parts = [];
    tr.querySelectorAll('td').forEach(function (td) {
      var t = (td.textContent || '').replace(/\s+/g, ' ').trim();
      if (t && parts.length < 4) { parts.push(t); }
    });
    var text = parts.join(' \u00b7 ');
    return text.length > 80 ? text.substring(0, 79) + '\u2026' : text;
  }

  // The tools of the records open in a form (EditController/ToolViews),
  // marked like those of the lists; Save is not among them, nor ever offered.
  function formToolButtons() {
    return [].slice.call(document.querySelectorAll('.kx-form-toolviews [data-kx-cmd][data-view]')).filter(function (b) {
      return visible(b) && commandState(b) !== 'not allowed';
    });
  }

  function formToolTitle(btn) {
    var dlg = btn.closest('.kx-dialog');
    var head = dlg && dlg.querySelector('.kx-dialog-title');
    var view = btn.getAttribute('data-view');
    return (head && head.textContent.trim()) || viewTitle(view) || view;
  }

  function collectToolbars() {
    var bars = [];
    var forms = {};
    formToolButtons().forEach(function (b) {
      var view = b.getAttribute('data-view');
      if (!forms[view]) {
        forms[view] = { view: view, title: formToolTitle(b), scope: 'record', commands: [] };
        bars.push(forms[view]);
      }
      forms[view].commands.push({ id: b.getAttribute('data-kx-cmd'), label: commandLabel(b), state: '' });
    });
    toolbarBars().forEach(function (bar) {
      var view = toolbarView(bar);
      var sel = document.getElementById('kx-selected-key-' + view);
      var body = document.getElementById('kx-list-body-' + view);
      bars.push({
        view: view,
        title: viewTitle(view),
        scope: body && body.hasAttribute('data-detail-view') ? 'detail' : 'list',
        selected: !!(sel && sel.value),
        rows: shownRows(view).length,
        commands: [].slice.call(bar.querySelectorAll('[data-kx-cmd]')).filter(function (b) {
          return commandState(b) !== 'not allowed';
        }).map(function (b) {
          return { id: b.getAttribute('data-kx-cmd'), label: commandLabel(b), state: commandState(b) };
        })
      });
    });
    return bars;
  }

  // The button: a tool of the record open in a form before the list's, since
  // the form in front of the list is what the user is looking at. With a row,
  // the row of the list to select first (by its position, from 1).
  function findCommand(args) {
    var view = String(args.view || ''), cmd = String(args.command || '');
    var formBtn = formToolButtons().filter(function (b) {
      return b.getAttribute('data-view') === view && b.getAttribute('data-kx-cmd') === cmd;
    })[0];
    if (formBtn) { return { btn: formBtn, label: commandLabel(formBtn), title: formToolTitle(formBtn) }; }
    var bar = document.getElementById('kx-list-toolbar-' + view);
    if (!bar || !visible(bar)) { return { error: 'No toolbar of the view "' + view + '" is on screen.' }; }
    var btn = [].slice.call(bar.querySelectorAll('[data-kx-cmd]')).filter(function (b) {
      return b.getAttribute('data-kx-cmd') === cmd;
    })[0];
    if (!btn) { return { error: 'The toolbar of the view "' + view + '" has no command "' + cmd + '".' }; }
    var title = viewTitle(view) || view;
    var state = commandState(btn);
    if (state === 'not allowed') { return { error: 'The user may not use the command "' + commandLabel(btn) + '".' }; }
    var row = null, n = 0;
    if (args.row !== undefined && args.row !== null && args.row !== '') {
      var rows = shownRows(view);
      n = parseInt(args.row, 10);
      if (!(n >= 1 && n <= rows.length)) {
        return { error: 'The list "' + title + '" shows ' + rows.length + (rows.length === 1 ? ' row' : ' rows') +
          ': there is no row ' + args.row + '.' };
      }
      row = rows[n - 1];
    } else if (state) {
      var shown = shownRows(view).length;
      return { error: 'The command "' + commandLabel(btn) + '" needs a selected row, and none is selected: ' +
        (shown === 1 ? 'the list shows one row: pass row 1, the user confirms it.'
          : 'pass the position of the row in "row" if the user said which one, otherwise ask the user which one (' +
            shown + ' rows are shown).') };
    }
    // Without "row", a command that works on the selected row works on the
    // one selected now: named, so that the card can show it.
    var selected = null;
    if (!row && requiresSelection(btn)) {
      var body = document.getElementById('kx-list-body-' + view);
      selected = body ? body.querySelector('.kx-row-selected[data-key]') : null;
    }
    return { btn: btn, label: commandLabel(btn), title: title, row: row, rowNumber: n, selected: selected };
  }

  // The lists on screen whose records the assistant may open: the body of the
  // rows is visible and the toolbar offers View or Edit to the skills
  // (data-kx-cmd, absent when HelpChatAction is Never) and to this user (not
  // disabled by the access control). View first: opening is to look, saving
  // stays a click of the user's.
  function openCommand(view) {
    var bar = document.getElementById('kx-list-toolbar-' + view);
    if (!bar) { return null; }
    var cmds = ['View', 'Edit'];
    for (var i = 0; i < cmds.length; i++) {
      var btn = bar.querySelector('[data-kx-cmd="' + cmds[i] + '"]');
      if (btn && commandState(btn) !== 'not allowed') { return { btn: btn, mode: cmds[i] === 'View' ? 'view' : 'edit' }; }
    }
    return null;
  }

  // read_data: the lists on screen drawn as a table (their columns carry the
  // field name) and the records open in a form.
  // A list is read only once loaded: one that opens empty (AutoOpen false,
  // the default of IsLarge) is marked data-kx-unloaded until its first rows.
  function readLists() {
    return listBodies().filter(function (body) {
      var view = body.id.substring('kx-list-body-'.length);
      return !!document.getElementById('kx-list-head-' + view) && !body.hasAttribute('data-kx-unloaded');
    });
  }

  document.addEventListener('htmx:afterSwap', function (e) {
    var t = e.detail && e.detail.target;
    if (!t || !t.id || t.id.indexOf('kx-list-body-') !== 0) { return; }
    var body = document.getElementById(t.id);
    if (body) { body.removeAttribute('data-kx-unloaded'); }
  });

  function readForms() {
    return [].slice.call(document.querySelectorAll('form.kx-form-panel[id^="kx-form-"]')).filter(visible);
  }

  function formTitle(form) {
    var dlg = form.closest('.kx-dialog');
    var head = dlg && dlg.querySelector('.kx-dialog-title');
    var view = form.id.substring('kx-form-'.length);
    return (head && head.textContent.trim()) || viewTitle(view) || view;
  }

  function collectReads() {
    var list = [];
    readForms().forEach(function (form) {
      list.push({ view: form.id.substring('kx-form-'.length), title: formTitle(form), scope: 'record' });
    });
    readLists().forEach(function (body) {
      var view = body.id.substring('kx-list-body-'.length);
      list.push({ view: view, title: viewTitle(view) || view, scope: 'list' });
    });
    return list.slice(0, 8);
  }

  function findReadTarget(args) {
    var view = String(args.view || '');
    var form = document.getElementById('kx-form-' + view);
    var hasForm = form && form.classList.contains('kx-form-panel') && visible(form);
    var body = document.getElementById('kx-list-body-' + view);
    var hasList = body && readLists().indexOf(body) >= 0;
    if (args.what === 'record' || (!args.what && hasForm && !hasList)) {
      if (!hasForm) { return { error: 'No record of the view "' + view + '" is open in a form.' }; }
      return { view: view, scope: 'record', title: formTitle(form), form: form };
    }
    if (!hasList && body && body.hasAttribute('data-kx-unloaded') && visible(body)) {
      return { error: 'The list of the view "' + view + '" has not been loaded yet: ' +
        'the user must search or press Refresh before it can be read.' };
    }
    if (!hasList) {
      return { error: hasForm && args.what === 'list'
        ? 'The view "' + view + '" is open as a record, not as a list.'
        : 'No list of the view "' + view + '" that can be read is on screen.' };
    }
    return { view: view, scope: 'list', title: viewTitle(view) || view };
  }

  // The rows: every row the filters select, asked to the endpoint the list
  // pages through, with its own filters and sort; or the one record of a form.
  function readRows(target) {
    if (target.scope === 'record') {
      var row = {};
      target.form.querySelectorAll('input, select, textarea').forEach(function (el) {
        if (!el.name || el.name.charAt(0) === '_' || el.type === 'hidden' || el.type === 'button' ||
            el.type === 'submit' || el.type === 'file' || el.type === 'password') { return; }
        var v;
        if (el.tagName === 'SELECT') { v = el.selectedIndex >= 0 ? el.options[el.selectedIndex].text : ''; }
        else if (el.type === 'checkbox') { v = el.checked ? 'yes' : 'no'; }
        else if (el.type === 'radio') { if (!el.checked) { return; } v = el.value; }
        else { v = el.value; }
        row[el.name] = v;
      });
      return Promise.resolve({ rows: [row], total: 1 });
    }
    var cfg = window.KX_CFG || {};
    var max = parseInt(cfg.helpChatReadMax, 10) || 500;
    var fields = [].map.call(document.querySelectorAll('#kx-list-head-' + CSS.escape(target.view) + ' th'),
      function (th) { return th.getAttribute('data-field') || ''; });
    var values = kxGrid.collectValues(target.view, {});
    values.start = '0';
    values.limit = String(max);
    var qs = new URLSearchParams();
    Object.keys(values).forEach(function (k) { qs.append(k, values[k]); });
    return fetch('kx/view/' + encodeURIComponent(target.view) + '/data?' + qs.toString(), {
      credentials: 'same-origin', headers: { 'X-KittoX': 'true', 'HX-Request': 'true' }
    }).then(function (r) {
      if (!r.ok) { return { error: 'The rows could not be read (HTTP ' + r.status + ').' }; }
      return r.text().then(function (html) {
        var tpl = document.createElement('template');
        tpl.innerHTML = '<table><tbody>' + html + '</tbody></table>';
        var rows = [];
        tpl.content.querySelectorAll('tr[data-key]').forEach(function (tr) {
          var tds = tr.querySelectorAll('td');
          var off = Math.max(0, tds.length - fields.length);
          var row = {};
          fields.forEach(function (f, i) {
            var td = tds[i + off];
            if (!f || !td) { return; }
            // A boolean column is a disabled checkbox, with no text.
            var box = td.querySelector('input[type="checkbox"]');
            row[f] = box ? (box.hasAttribute('checked') ? 'yes' : 'no')
              : (td.textContent || td.getAttribute('title') || '').trim();
          });
          rows.push(row);
        });
        var pager = tpl.content.querySelector('[data-total]') || document.querySelector('#kx-list-pager-' + CSS.escape(target.view) + '[data-total]');
        var total = pager ? parseInt(pager.getAttribute('data-total'), 10) || rows.length : rows.length;
        return { rows: rows, total: Math.max(total, rows.length) };
      });
    });
  }

  function listBodies() {
    return [].slice.call(document.querySelectorAll('[id^="kx-list-body-"]')).filter(function (body) {
      return body.getAttribute('data-dblclick') !== 'select' && visible(body);
    });
  }

  function collectLists() {
    var list = [];
    listBodies().forEach(function (body) {
      var view = body.id.substring('kx-list-body-'.length);
      var c = openCommand(view);
      if (c) { list.push({ view: view, title: viewTitle(view), opens: c.mode }); }
    });
    return list.slice(0, 6);
  }

  // The lists on screen whose Add button the assistant may press: present,
  // marked (HelpChatAction is not Never) and not refused by the rights.
  function addCommand(view) {
    var bar = document.getElementById('kx-list-toolbar-' + view);
    var btn = bar && bar.querySelector('[data-kx-cmd="Add"]');
    return btn && commandState(btn) !== 'not allowed' ? btn : null;
  }

  function collectAdds() {
    var list = [];
    listBodies().forEach(function (body) {
      var view = body.id.substring('kx-list-body-'.length);
      if (!body.hasAttribute('data-detail-view') && addCommand(view)) { list.push({ view: view, title: viewTitle(view) }); }
    });
    return list.slice(0, 6);
  }

  function findAddable(view) {
    var body = document.getElementById('kx-list-body-' + (view || ''));
    if (!body || body.getAttribute('data-dblclick') === 'select' || !visible(body)) {
      return { error: 'No list of the view "' + view + '" is on screen.' };
    }
    // A detail grid: its Add opens the detail form, reached with run_command.
    if (body.hasAttribute('data-detail-view') || !addCommand(view)) {
      return { error: 'New records of the list "' + (viewTitle(view) || view) + '" cannot be prepared by the assistant.' };
    }
    return { title: viewTitle(view) || view };
  }

  // ---- files: the tools that produce one (data-kx-file) ---------------------
  // The tools of the lists on screen and of the record open in a form whose
  // controller produces a file (an export, a report): marked by the server,
  // absent when HelpChatAction is Never, skipped when the rights refuse them.
  function fileButtons() {
    return [].slice.call(document.querySelectorAll('[data-kx-file][data-view][data-tool]')).filter(function (b) {
      return visible(b) && commandState(b) !== 'not allowed';
    });
  }

  function fileScope(btn) {
    return btn.getAttribute('data-key') !== null ? 'record' : 'list';
  }

  function fileTitle(btn) {
    var view = btn.getAttribute('data-view');
    if (fileScope(btn) === 'record') {
      var dlg = btn.closest('.kx-dialog');
      var head = dlg && dlg.querySelector('.kx-dialog-title');
      if (head && head.textContent.trim()) { return head.textContent.trim(); }
    }
    return viewTitle(view) || view;
  }

  function fileLabel(btn) {
    return (btn.getAttribute('title') || btn.textContent || btn.getAttribute('data-tool')).trim();
  }

  function collectFiles() {
    return fileButtons().map(function (b) {
      return { view: b.getAttribute('data-view'), tool: b.getAttribute('data-tool'), label: fileLabel(b),
        title: fileTitle(b), scope: fileScope(b), needsRow: b.getAttribute('data-requiresel') === 'true' };
    }).slice(0, 12);
  }

  // The button of the tool: the one of the open record before the one of the
  // list, since a form in front of the list is what the user is looking at.
  function findFileTool(args) {
    var all = fileButtons().filter(function (b) {
      return b.getAttribute('data-view') === String(args.view || '') && b.getAttribute('data-tool') === String(args.tool || '');
    });
    var btn = all.filter(function (b) { return fileScope(b) === 'record'; })[0] || all[0];
    if (!btn) { return { error: 'No tool "' + args.tool + '" of the view "' + args.view + '" that produces a file is on screen.' }; }
    if (fileScope(btn) === 'list' && btn.getAttribute('data-requiresel') === 'true' && !kxGrid.getSelectedKey(args.view)) {
      return { error: 'The tool "' + fileLabel(btn) + '" works on the selected row, and none is selected: ask the user to select one.' };
    }
    return { btn: btn, label: fileLabel(btn), title: fileTitle(btn) };
  }

  // Runs the tool as its button does (kxGrid.executeTool), but keeps the file
  // instead of saving it: the chat offers it.
  function produceFile(btn) {
    var view = btn.getAttribute('data-view');
    var values = kxGrid.collectValues(view, {});
    if (btn.getAttribute('data-key') !== null) { values.key = btn.getAttribute('data-key'); }
    else if (btn.getAttribute('data-requiresel') === 'true') { values.key = kxGrid.getSelectedKey(view); }
    var body = new URLSearchParams();
    Object.keys(values).forEach(function (k) { body.append(k, values[k]); });
    return kxFetchWithTimeout('kx/view/' + view + '/tool/' + btn.getAttribute('data-tool'), {
      method: 'POST', body: body, credentials: 'same-origin',
      headers: { 'Content-Type': 'application/x-www-form-urlencoded', 'X-KittoX': 'true' }
    }).then(function (r) {
      if (!r.ok) {
        // The application's own message, shown as the button would show it.
        var shown = kxShowDialogResponse(r);
        return { ok: false, text: 'The tool failed (HTTP ' + r.status + ')' + (shown ? ': its message is shown to the user.' : '.') };
      }
      var disp = r.headers.get('Content-Disposition') || '';
      if (disp.indexOf('attachment') < 0) {
        var toast = '';
        try { toast = (JSON.parse(r.headers.get('HX-Trigger') || '{}') || {}).showToast || ''; } catch (e) { toast = ''; }
        return r.text().then(function () {
          return { ok: true, text: toast
            ? 'The tool runs in the background (' + toast + '): the file will be offered in the notifications.'
            : 'The tool ran, and produced no file.' };
        });
      }
      var m = disp.match(/filename[^;=\n]*=["']?([^"';\n]*)["']?/);
      var name = m && m[1] ? m[1] : 'download';
      try { name = decodeURIComponent(name); } catch (e) { /* as it came */ }
      return r.blob().then(function (blob) { return { ok: true, file: { name: name, blob: blob } }; });
    });
  }

  function sizeText(n) {
    if (n < 1024) { return n + ' B'; }
    if (n < 1024 * 1024) { return Math.round(n / 1024) + ' KB'; }
    return (n / 1024 / 1024).toFixed(1) + ' MB';
  }

  // The file, offered under the reply: a link that saves it. Next to the
  // bubble and not inside it, which the reply replaces when it arrives. It
  // lives as long as the page: the file is not kept on the server.
  function showFileCard(bubble, file) {
    var url = URL.createObjectURL(file.blob);
    var card = el('div', 'kx-chat-file');
    var a = document.createElement('a');
    a.className = 'kx-chat-file-link';
    a.href = url;
    a.download = file.name;
    a.innerHTML = iconHtml('download', 'kx-icon-md') +
      '<span class="kx-chat-file-name">' + escHtml(file.name) + '</span>' +
      '<span class="kx-chat-file-size">' + escHtml(sizeText(file.blob.size)) + '</span>';
    card.appendChild(a);
    bubble.parentNode.insertBefore(card, bubble.nextSibling);
    scrollToEnd();
  }

  function findOpenable(view) {
    var body = document.getElementById('kx-list-body-' + (view || ''));
    if (!body || body.getAttribute('data-dblclick') === 'select' || !visible(body)) {
      return { error: 'No list of the view "' + view + '" is on screen.' };
    }
    var c = openCommand(view);
    if (!c) { return { error: 'The records of the list "' + (viewTitle(view) || view) + '" cannot be opened by the assistant.' }; }
    return { body: body, cmd: c, title: viewTitle(view) || view };
  }

  // The rows shown now: how many, never what they hold. With a position the
  // row at that place is opened; without one only a single row is.
  function openRow(view, row, before) {
    var o = findOpenable(view);
    if (o.error) { return { ok: false, text: before + o.error }; }
    // Shown: a row of a collapsed group is not.
    var rows = [].slice.call(o.body.querySelectorAll('[data-key]')).filter(visible);
    var pager = document.getElementById('kx-list-pager-' + view);
    var next = pager && pager.querySelectorAll('button')[2];
    var more = next && !next.disabled ? ' on this page (there are more pages)' : '';
    if (!rows.length) { return { ok: true, text: before + 'No record is shown in "' + o.title + '": nothing was opened.' }; }
    var n = parseInt(row, 10);
    if (row !== undefined && row !== null && row !== '' && !(n >= 1 && n <= rows.length)) {
      return { ok: false, text: before + 'The list "' + o.title + '" shows ' + rows.length + (rows.length === 1 ? ' row' : ' rows') + more + ': there is no row ' + row + '.' };
    }
    if (!n && rows.length > 1) {
      return { ok: true, text: before + rows.length + ' records are shown in "' + o.title + '"' + more +
        ': nothing was opened. The user can see them: ask which one (by its position in the list), or narrow the search.' };
    }
    var target = rows[(n || 1) - 1];
    skillPicked[view] = target.getAttribute('data-key');
    target.click();
    if (target.scrollIntoView) { target.scrollIntoView({ block: 'nearest' }); }
    var c = openCommand(view);
    if (!c || c.btn.disabled) { return { ok: false, text: before + 'The record could not be selected in "' + o.title + '".' }; }
    c.btn.click();
    return { ok: true, text: before + 'Opened ' + (n ? 'row ' + n : 'the only record shown') + ' of "' + o.title + '" (' + c.mode + ' mode).' };
  }

  function findMenuItem(id) {
    if (!id) { return null; }
    var all = document.querySelectorAll('[data-kx-menu]');
    for (var i = 0; i < all.length; i++) {
      if (all[i].getAttribute('data-kx-menu') === String(id)) { return all[i]; }
    }
    return null;
  }

  // fn is a function(args) returning {ok, text} or a promise of it, or an
  // object {run: that function, describe: function(args) -> text for the card}.
  function registerSkill(name, fn) {
    if (name && (typeof fn === 'function' || (fn && typeof fn.run === 'function'))) { skills[name] = fn; }
  }

  // A plain account of the arguments, for the card: names and values, never HTML.
  function describeArgs(args) {
    var parts = [];
    Object.keys(args || {}).forEach(function (k) {
      var v = args[k];
      parts.push(k + ': ' + (typeof v === 'object' ? JSON.stringify(v) : String(v)));
    });
    return parts.join(', ');
  }

  // The card in the bubble: what the assistant wants to do, Confirm / Cancel.
  function askConfirm(bubble, call) {
    return new Promise(function (resolve) {
      var card = el('div', 'kx-chat-action-card');
      // Text, never markup: the arguments come from the model.
      var what = el('div', 'kx-chat-action-what');
      var skill = skills[call.name];
      what.textContent = call.describeText ? call.describeText
        : skill && typeof skill === 'object' && skill.describe
        ? skill.describe(call.args || {})
        : tText('skillAsk', 'The assistant wants to:') + ' ' + (call.title || call.name) +
          (describeArgs(call.args) ? ' (' + describeArgs(call.args) + ')' : '');
      var bar = el('div', 'kx-chat-action-bar');
      var yes = el('button', 'kx-chat-action-yes');
      var no = el('button', 'kx-chat-action-no');
      yes.textContent = tText('skillConfirm', 'Confirm');
      no.textContent = tText('skillCancel', 'Cancel');
      yes.type = 'button'; no.type = 'button';
      function done(ok) { card.remove(); resolve(ok); }
      yes.addEventListener('click', function () { done(true); });
      no.addEventListener('click', function () { done(false); });
      bar.appendChild(yes); bar.appendChild(no);
      card.appendChild(what); card.appendChild(bar);
      (bubble.querySelector('.kx-chat-bubble') || bubble).appendChild(card);
      scrollToEnd();
      // The card arrives seconds after the question, while the user may be
      // typing the next one, or in a field of the application: the focus is
      // not taken from a text being written, and never put on "Confirm" - the
      // Enter of a sentence must not agree to an action. From anywhere else it
      // goes to "Cancel", so that the keyboard reaches the card.
      var at = document.activeElement;
      var typing = at && (at.tagName === 'INPUT' || at.tagName === 'TEXTAREA' || at.tagName === 'SELECT' || at.isContentEditable);
      if (!typing) { no.focus(); }
    });
  }

  function runCall(bubble, call) {
    if (call.unknown) {
      return Promise.resolve('The skill "' + call.name + '" is not available to this assistant.');
    }
    // An action of the application that runs on the server: the browser only
    // asks the user, and the server runs it when told the user agreed.
    if (call.server) {
      return askConfirm(bubble, call).then(function (ok) {
        return ok ? '[confirmed]' : 'The user refused this action.';
      });
    }
    var skill = skills[call.name];
    var fn = skill && typeof skill === 'object' ? skill.run : skill;
    if (!fn) {
      return Promise.resolve('The skill "' + call.name + '" cannot run in this application.');
    }
    // A call that cannot run (no such command, no row selected, a filter that
    // does not exist) goes back to the model at once: a card for it would ask
    // the user about something that will not happen, named as it cannot be.
    var invalid = skill && typeof skill.invalid === 'function' ? skill.invalid(call.args || {}) : '';
    if (invalid) { return Promise.resolve('Failed: ' + invalid); }
    // A skill may waive the card for what the application declared safe to
    // run without asking (a command with HelpChatAction: Allowed).
    var ask = call.confirm && !(skill && typeof skill.waivesConfirm === 'function' && skill.waivesConfirm(call.args || {}));
    // ...and ask for what the application declared worth asking about even
    // when the skill does not (a report with HelpChatAction: Confirm).
    if (!ask && skill && typeof skill.requiresConfirm === 'function' && skill.requiresConfirm(call.args || {})) { ask = true; }
    var gate = ask ? askConfirm(bubble, call) : Promise.resolve(true);
    return gate.then(function (ok) {
      if (!ok) { return 'The user refused this action.'; }
      return Promise.resolve()
        .then(function () { return fn(call.args || {}, bubble); })
        .then(function (res) {
          if (res && typeof res === 'object' && res.file) { showFileCard(bubble, res.file); }
          if (res && typeof res === 'object') { return (res.ok === false ? 'Failed: ' : '') + (res.text || ''); }
          return String(res == null ? '' : res);
        })
        .catch(function (e) { return 'Failed: ' + (e && e.message ? e.message : String(e)); });
    });
  }

  // Runs the calls one after the other, then hands the results back and
  // resumes polling the reply.
  //
  // What was done is remembered per reply (actionsRunning[msgId].results): a
  // call that has run never runs again. When the panel is rebuilt under a card
  // (closed and reopened) the calls go on from the one that was waiting, and
  // when the results could not be handed back only the handing back is tried
  // again - the button was pressed, the form is open, the file is there.
  function handleAction(msgId, bubble, left) {
    var st = actionsRunning[msgId] || (actionsRunning[msgId] = { results: [], running: false, epoch: 0 });
    if (st.running) { return; }
    var action;
    try { action = JSON.parse(bubble.getAttribute('data-action') || '{}'); } catch (e) { action = {}; }
    var calls = action.calls || [];
    st.running = true;
    var epoch = ++st.epoch;
    var chain = Promise.resolve();
    calls.forEach(function (call, i) {
      if (i < st.results.length) { return; }          // done before
      chain = chain.then(function () {
        if (st.epoch !== epoch) { throw ABANDONED; }
        return runCall(bubble, call).then(function (text) {
          if (st.results.length === i) { st.results.push(text); }
          if (st.epoch !== epoch) { throw ABANDONED; }
        });
      });
    });
    chain.then(function () {
      var body = new URLSearchParams();
      body.set('results', JSON.stringify(st.results));
      return fetch(withProfile('kx/chat/action/' + encodeURIComponent(msgId) + '/result'), {
        method: 'POST', headers: { 'X-KittoX': 'true' }, credentials: 'same-origin', body: body
      });
    })
      .then(function (r) {
        if (st.epoch !== epoch) { throw ABANDONED; }
        if (!r.ok) { throw new Error('HTTP ' + r.status); }
        return r.text();
      })
      .then(function (html) {
        if (actionsRunning[msgId] === st) { delete actionsRunning[msgId]; }
        if (html) {
          var current = ui.body.querySelector('.kx-chat-msg[data-msgid="' + msgId + '"]');
          if (current) { current.outerHTML = html; }
        }
        again(msgId, MAX_POLLS);
      })
      .catch(function (e) {
        // Taken over by a newer run (the panel was rebuilt, or Stop): that one
        // goes on, this one ends here.
        if (e === ABANDONED || st.epoch !== epoch) { return; }
        // The results stay: the next poll finds the reply still waiting and
        // only the sending is tried again, within the polls that are left.
        st.running = false;
        again(msgId, (left == null ? MAX_POLLS : left) - 1);
      });
  }

  // The panel was rebuilt (reopened, another conversation shown): the cards
  // went with the old content, and a run waiting for one would wait for ever.
  // Each run is let go; what it had done stays, so the reply - if it is still
  // there - is taken up again from the call that was waiting.
  function abandonActions(forget) {
    Object.keys(actionsRunning).forEach(function (id) {
      if (forget) { delete actionsRunning[id]; return; }
      actionsRunning[id].running = false;
      actionsRunning[id].epoch++;
    });
  }

  function pollReply(msgId, left) {
    if (!msgId) { return; }
    if (msgId !== pending) { return; }           // panel closed, or another reply started
    if (left == null) { left = MAX_POLLS; }
    if (left <= 0) { stopWaiting(); return; }
    var turn = waitTurn;
    fetch(withProfile('kx/chat/poll/' + encodeURIComponent(msgId)), {
      headers: { 'X-KittoX': 'true' }, credentials: 'same-origin'
    })
      .then(function (r) {
        // The message is not in the conversation any more (another window
        // opened another chat, the server restarted): nothing will ever
        // arrive for it. The panel shows how things stand, and stops asking.
        if (r.status === 404 && turn === waitTurn) { stopWaiting(); loadHistory(); return undefined; }
        return r.ok ? r.text() : null;
      })
      .then(function (html) {
        if (html === undefined || turn !== waitTurn) { return; }
        if (html == null || html === '') { again(msgId, left - 1); return; }
        var current = ui.body.querySelector('.kx-chat-msg[data-msgid="' + msgId + '"]');
        if (current) { current.outerHTML = html; }
        scrollToEnd();
        // Keep polling while the (replaced) bubble is still pending.
        var refreshed = ui.body.querySelector('.kx-chat-msg[data-msgid="' + msgId + '"]');
        // Waiting for the browser: polling stops until the skills have run.
        if (refreshed && refreshed.hasAttribute('data-action')) {
          handleAction(msgId, refreshed, left);
        } else if (refreshed && refreshed.getAttribute('data-pending') === '1') {
          again(msgId, left - 1);
        } else {
          decorateAnswers();
          stopWaiting();
        }
      })
      .catch(function () { if (turn === waitTurn) { again(msgId, left - 1); } });
  }

  function again(msgId, left) {
    var turn = waitTurn;
    setTimeout(function () { if (turn === waitTurn) { pollReply(msgId, left); } }, POLL_MS);
  }

  function start() {
    if (!document.body.classList.contains('kx-authenticated')) { return; }
    if (!window.KX_CFG || window.KX_CFG.helpChat !== true) { return; }
    ui = build();
    // The skills of the application's assistant, until the panel's first load
    // says which ones the assistant of the screen has.
    skillsOn = (window.KX_CFG.helpChatSkills || '').split(',').filter(Boolean);
    watchErrors();
    dock();
    // A host may come with content loaded later, or go with content replaced.
    document.body.addEventListener('htmx:afterSettle', dock);
    // Rotating a tablet or narrowing the window moves the chat in or out.
    if (DOCK_MQ) {
      if (DOCK_MQ.addEventListener) { DOCK_MQ.addEventListener('change', dock); }
      else if (DOCK_MQ.addListener) { DOCK_MQ.addListener(dock); }
    }
    // Delegated handler for the per-view "?" help buttons (rendered by List/Form
    // when HelpChat is enabled). Works for toolbars added later via AJAX.
    document.addEventListener('click', function (ev) {
      var b = ev.target.closest('.kx-help-chat-btn');
      if (!b) { return; }
      ev.preventDefault();
      openForView(b.getAttribute('data-view') || '', b.getAttribute('data-label') || '',
        b.getAttribute('data-ctype') || '', b.getAttribute('data-question') || '');
    });
    // F1 opens the help and closes it again, from anywhere in the application:
    // the key everyone tries first, and the browser's own help page is not what
    // the user is asking for here.
    document.addEventListener('keydown', function (ev) {
      if (ev.key !== 'F1' || ev.ctrlKey || ev.altKey || ev.shiftKey || ev.metaKey) { return; }
      ev.preventDefault();
      toggle();
    });
    // Allow server-rendered markup to trigger it directly too.
    window.kxChat = { openForView: openForView, open: open, close: close, toggle: toggle,
      skills: skills, registerSkill: registerSkill };
  }

  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', start);
  } else {
    start();
  }
})();

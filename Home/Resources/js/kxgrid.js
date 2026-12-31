/*!
  kxgrid.js — part of KittoX. Copyright 2012-2026 Ethea S.r.l.
  Licensed under the Apache License, Version 2.0 — http://www.apache.org/licenses/LICENSE-2.0
*/
/**
 * kxGrid — Row selection and CRUD action helpers for KittoX List controller.
 * Manages row selection state, button enable/disable, and delete confirmation.
 */
var KX_CLOSE_ICON = '<svg xmlns="http://www.w3.org/2000/svg" width="1.2em" height="1.2em" fill="currentColor" viewBox="0 0 16 16"><path d="M2.146 2.854a.5.5 0 1 1 .708-.708L8 7.293l5.146-5.147a.5.5 0 0 1 .708.708L8.707 8l5.147 5.146a.5.5 0 0 1-.708.708L8 8.707l-5.146 5.147a.5.5 0 0 1-.708-.708L7.293 8z"/></svg>';

/**
 * kxApp — Central application-level helpers.
 * Provides a single entry point for opening views from menus (TreePanel, TilePanel).
 * The view decides how to display itself; the menu only requests the open.
 */
var kxApp = {
  /**
   * Opens a view from a menu item. Decides how to display based on context:
   * - Desktop with central TabPanel: opens in a tab (via kxTabs)
   * - Mobile or no TabPanel: appends to body as dialog overlay (CSS forces fullscreen on mobile)
   * @param {HTMLElement} el - The menu element with data-view and data-label attributes.
   */
  openView: function(el) {
    var viewName = el.getAttribute('data-view');
    var label = el.getAttribute('data-tab-label') || el.getAttribute('data-label') || viewName;
    // Desktop: if a central TabPanel exists, open in a tab
    if (document.getElementById('kx-center-tabs')) {
      if (typeof kxTabs !== 'undefined') {
        var iconEl = el.querySelector('.kx-icon, .kx-icon-img');
        var iconHtml = iconEl ? iconEl.outerHTML : '';
        kxTabs.open(viewName, label, iconHtml);
      }
    } else {
      // Mobile or no TabPanel: fetch and append to body.
      // Server renders as dialog overlay; body.kx-mobile CSS forces fullscreen.
      htmx.ajax('GET', 'kx/view/' + viewName, {target: 'body', swap: 'beforeend'});
    }
  }
};

/**
 * Makes a .kx-msgbox-dialog draggable by its .kx-msgbox-header.
 * @param {HTMLElement} dialog - The .kx-msgbox-dialog element.
 */
function kxMakeDraggable(dialog) {
  var header = dialog.querySelector('.kx-msgbox-header');
  if (!header || dialog.dataset.draggable) return;
  dialog.dataset.draggable = '1';
  var startX, startY, origLeft, origTop;
  header.addEventListener('mousedown', function(e) {
    if (e.target.closest('button')) return;
    e.preventDefault();
    var rect = dialog.getBoundingClientRect();
    // Switch from flex-centered to absolute positioning on first drag
    if (!dialog.style.left) {
      dialog.style.position = 'absolute';
      dialog.style.left = rect.left + 'px';
      dialog.style.top = rect.top + 'px';
      dialog.style.margin = '0';
    }
    startX = e.clientX;
    startY = e.clientY;
    origLeft = parseInt(dialog.style.left, 10);
    origTop = parseInt(dialog.style.top, 10);
    function onMove(ev) {
      dialog.style.left = (origLeft + ev.clientX - startX) + 'px';
      dialog.style.top = (origTop + ev.clientY - startY) + 'px';
    }
    function onUp() {
      document.removeEventListener('mousemove', onMove);
      document.removeEventListener('mouseup', onUp);
    }
    document.addEventListener('mousemove', onMove);
    document.addEventListener('mouseup', onUp);
  });
}

// Auto-enable drag on server-injected msgbox dialogs (e.g. error responses via HTMX).
// Deferred to DOMContentLoaded because kxgrid.js loads in <head> before body exists.
document.addEventListener('DOMContentLoaded', function() {
  new MutationObserver(function(mutations) {
    mutations.forEach(function(m) {
      m.addedNodes.forEach(function(node) {
        if (node.nodeType === 1 && node.querySelector) {
          var dlg = node.classList && node.classList.contains('kx-msgbox-dialog')
            ? node : node.querySelector('.kx-msgbox-dialog');
          if (dlg) kxMakeDraggable(dlg);
        }
      });
    });
  }).observe(document.body, { childList: true, subtree: true });

});

/**
 * Attaches drag-to-resize behavior to a SunEditor's bottom resize bar.
 * Called after SUNEDITOR.create() for each editor instance.
 * @param {HTMLElement} sunEditorRoot - the .sun-editor element
 * @param {number} [minHeight=120] - minimum height in px
 * @returns {Function} cleanup function to remove listeners
 */
function attachSunEditorResize(sunEditorRoot, minHeight) {
  if (typeof minHeight === 'undefined') minHeight = 120;
  var nav = sunEditorRoot.querySelector('.se-navigation.sun-editor-common');
  var bar = sunEditorRoot.querySelector('.se-resizing-bar');
  if (!nav || !bar) return function() {};

  var dragging = false;
  var startY = 0;
  var startH = 0;

  function onMouseDown(e) {
    e.preventDefault();
    e.stopPropagation();
    dragging = true;
    startY = e.clientY;
    startH = sunEditorRoot.getBoundingClientRect().height;
    document.body.style.userSelect = 'none';
    document.body.style.cursor = 'ns-resize';
  }
  function onMouseMove(e) {
    if (!dragging) return;
    var newH = Math.max(minHeight, startH + (e.clientY - startY));
    sunEditorRoot.style.height = newH + 'px';
  }
  function onMouseUp() {
    if (!dragging) return;
    dragging = false;
    document.body.style.userSelect = '';
    document.body.style.cursor = '';
  }

  nav.addEventListener('mousedown', onMouseDown);
  bar.addEventListener('mousedown', onMouseDown);
  document.addEventListener('mousemove', onMouseMove);
  document.addEventListener('mouseup', onMouseUp);

  return function() {
    nav.removeEventListener('mousedown', onMouseDown);
    bar.removeEventListener('mousedown', onMouseDown);
    document.removeEventListener('mousemove', onMouseMove);
    document.removeEventListener('mouseup', onMouseUp);
  };
}

/**
 * Set once the session-expired dialog is on screen. From then on nothing on
 * this page can work: every further request gets the same answer.
 */
var kxSessionEnded = false;

/**
 * True when a response says the user is no longer signed in: the server marks
 * it with X-KittoX-Session-Expired (token expired, session lost after a restart
 * or a long inactivity) and its body is the fatal dialog that says so.
 * Accepts a fetch Response or an XMLHttpRequest.
 */
function kxIsSessionExpired(r) {
  if (!r) return false;
  try {
    if (r.headers && typeof r.headers.get === 'function')
      return !!r.headers.get('X-KittoX-Session-Expired');
    if (typeof r.getResponseHeader === 'function')
      return !!r.getResponseHeader('X-KittoX-Session-Expired');
  } catch (e) { /* headers not readable: not ours */ }
  return false;
}

/**
 * Shows the session-expired dialog carried by html, ONCE, whichever channel
 * noticed first: a menu item (htmx), a save or a lookup (fetch), the
 * notification poll that runs every few seconds. The answers that follow are
 * dropped instead of piling dialogs up. The dialog's OK reloads the page,
 * which lands on the login; without a dialog in the body the page is reloaded
 * straight away.
 */
function kxShowSessionExpired(html) {
  if (kxSessionEnded) return;
  kxSessionEnded = true;
  // The request that noticed may have left the busy indicator on, and it
  // will never get to remove it.
  var loadingEl = document.getElementById('kx-loading');
  if (loadingEl) loadingEl.classList.remove('kx-busy');
  var overlay = null;
  if (html) {
    var doc = new DOMParser().parseFromString(html, 'text/html');
    overlay = doc.querySelector('.kx-msgbox-overlay');
  }
  if (overlay) {
    document.body.appendChild(document.adoptNode(overlay));
  } else {
    window.location.reload();
  }
}

/**
 * Wrapper around fetch() that applies the HTMX-configured timeout via AbortController.
 * On timeout, shows a Retry/Reset dialog. Retry re-issues the same request and
 * feeds the result back into the original promise chain transparently.
 */
function kxFetchWithTimeout(url, options) {
  var timeout = (typeof htmx !== 'undefined' && htmx.config.timeout) || 100000;
  var controller = new AbortController();
  var timeoutId = setTimeout(function() { controller.abort(); }, timeout);
  var fetchOpts = Object.assign({}, options || {}, { signal: controller.signal });
  return fetch(url, fetchOpts)
    .then(function(response) {
      clearTimeout(timeoutId);
      // Honour HX-Redirect on this channel too. The server speaks it from
      // TKWebApplication.Navigate and ReloadOrDisplayHomeView (a rule returning
      // the user to the home page, for instance); htmx obeys it natively, while
      // fetch reads only the body, so without this the redirect was silently
      // dropped and the caller was left showing nothing.
      var redirect = response.headers.get('HX-Redirect');
      if (redirect) {
        window.location.href = redirect;
        // Never-resolving promise: the page is navigating away, callers must
        // not go on to swap content into a document that is being replaced.
        return new Promise(function() {});
      }
      // The user is no longer signed in: show the server's dialog (once) and
      // stop here, so no caller treats the answer as its own. Never resolves,
      // like the redirect above: the dialog's OK reloads the page.
      if (kxIsSessionExpired(response)) {
        response.text().then(kxShowSessionExpired, function() { kxShowSessionExpired(''); });
        return new Promise(function() {});
      }
      return response;
    })
    .catch(function(err) {
      clearTimeout(timeoutId);
      if (err.name === 'AbortError') {
        return new Promise(function(resolve, reject) {
          var S = window.KX_STRINGS || {};
          kxGrid.showConfirm(
            S.errorTitle || 'Error',
            S.serverNotResponding || 'Server is not responding',
            S.retry || 'Retry',
            S.reset || 'Reset',
            function() { kxFetchWithTimeout(url, options).then(resolve, reject); },
            kxReloadHome
          );
        });
      }
      throw err;
    });
}

/**
 * Reloads the current page as an APPLICATION-issued reload, keeping the session.
 *
 * Reaching the application root drops the credential on purpose, so that a fresh
 * page load starts from the login. A plain location.reload() on the home is
 * indistinguishable from that, and would sign the user out — which is wrong for
 * the reloads that exist to recover from a transient failure ([Reset], and
 * [Retry] when the caller has no way to re-issue the request): the session is
 * still valid, only the last request failed.
 *
 * So we tell the server first — POST kx/reloadhome raises the one-shot
 * ReloadingHome flag on the session — and only then reload. Same shape kxlang.js
 * uses around kx/setlang. If the POST cannot get through, the reload happens
 * anyway and lands on the login: with the server unreachable that is the honest
 * outcome. A user pressing F5 sends no POST, so it still signs out, as intended.
 */
function kxReloadHome() {
  fetch('kx/reloadhome', {
    method: 'POST',
    headers: { 'X-KittoX': 'true' },
    credentials: 'same-origin'
  })
    .catch(function () { /* server unreachable: reload anyway, land on login */ })
    .then(function () { window.location.reload(); });
}

/**
 * Builds the standard server-error message for a given HTTP status, using the
 * localized KX_STRINGS (same wording as the global htmx:responseError handler).
 */
function kxServerErrorText(status) {
  var S = window.KX_STRINGS || {};
  var msg = S.serverError || 'Server error';
  if (status === 404) { msg += ': ' + (S.serverNotFound || 'Resource not found'); }
  else if (status === 500) { msg += ': ' + (S.serverInternalError || 'Internal server error'); }
  else if (status > 0) { msg += ' (HTTP ' + status + ')'; }
  return msg;
}

/**
 * If the Response carries X-KittoX-Dialog, appends the dialog it holds to the
 * page (the body is either the bare overlay fragment or, for a request without
 * HX-Request, a whole page with the overlay inside) and returns true. Returns
 * false for anything else -- no Response, no marker, body already consumed --
 * leaving the caller to report the error its own way.
 */
function kxShowDialogResponse(response) {
  if (!response || !response.headers || typeof response.headers.get !== 'function'
      || typeof response.text !== 'function' || response.bodyUsed) return false;
  var kind;
  try { kind = response.headers.get('X-KittoX-Dialog'); } catch (e) { return false; }
  if (!kind) return false;
  response.text().then(function(html) {
    var doc = new DOMParser().parseFromString(html, 'text/html');
    var overlay = doc.querySelector('.kx-msgbox-overlay');
    if (overlay) {
      document.body.appendChild(document.adoptNode(overlay));
    } else {
      kxReportRequestError({ status: response.status });
    }
  }).catch(function() {
    kxReportRequestError({ status: response.status });
  });
  return true;
}

/**
 * Surfaces a failed user-initiated request with the standard error dialog,
 * offering [Retry]/[Reset] like the global htmx error handler. Pass the failing
 * Response (its .status drives the message) or nothing / an Error for a
 * network/connection failure, and optionally a retry callback that re-runs the
 * action (Retry falls back to a full reload when none is given; Reset always
 * reloads). Both reloads go through kxReloadHome, so recovering from the error
 * does not sign the user out. Use this for actions triggered by a user click;
 * background polling should stay silent.
 */
/**
 * Text as HTML: what showConfirm (whose message is HTML) and every innerHTML
 * must get when the text comes from the server or from data -- an error that
 * quotes a value the user typed, for instance.
 * @param {string} s
 * @returns {string}
 */
function kxEscHtml(s) {
  return String(s == null ? '' : s).replace(/&/g, '&amp;').replace(/</g, '&lt;')
    .replace(/>/g, '&gt;').replace(/"/g, '&quot;').replace(/'/g, '&#39;');
}

function kxReportRequestError(errOrResponse, onRetry) {
  var S = window.KX_STRINGS || {};
  var msg;
  // The session is over and the user has already been told: one dialog is
  // enough, and Retry could not succeed anyway.
  if (kxSessionEnded) return;
  // A plain fetch (not kxFetchWithTimeout) that met the end of the session.
  if (kxIsSessionExpired(errOrResponse) && !errOrResponse.bodyUsed) {
    errOrResponse.text().then(kxShowSessionExpired, function() { kxShowSessionExpired(''); });
    return;
  }
  // A response carrying X-KittoX-Dialog IS the message: the server answered
  // with a modal dialog (a rule error, "session lost or expired"...) sent with
  // its true status, so logs and DevTools see the failure. On the htmx channel
  // the page template's htmx:beforeSwap handler opts it back into the swap; on
  // this fetch channel nobody did, and the user got the generic "Internal
  // server error" in place of what the server actually said (opening a record
  // after the session had expired, for instance). Attach the dialog instead.
  if (kxShowDialogResponse(errOrResponse)) return;
  if (errOrResponse && typeof errOrResponse.status === 'number' && errOrResponse.status > 0) {
    msg = kxServerErrorText(errOrResponse.status);
  } else {
    msg = S.serverNotResponding || 'Server is not responding';
  }
  kxGrid.showConfirm(
    S.errorTitle || 'Error', msg,
    S.retry || 'Retry', S.reset || 'Reset',
    (typeof onRetry === 'function') ? onRetry : kxReloadHome,
    kxReloadHome
  );
}

/**
 * Gate in front of every response whose content gets attached to the document
 * body. Returns true when the text is a fragment this application produced,
 * false -- after telling the user -- when it is not.
 *
 * Nothing may be attached to the body without passing through here. A handler
 * that finishes without writing a response makes the engine answer with its own
 * default body, "<HTML><BODY><B>200 OK</B></BODY></HTML>", which attached
 * blindly shows as a strip of text along the bottom of the application. That is
 * a server-side bug wherever it happens, but an unrecognisable reply must never
 * reach the page.
 *
 * A fragment is recognised by carrying a kx- class, on itself or on a
 * descendant -- every panel, form and dialog the server emits does -- or by
 * being script only, which is what the save handlers reply with.
 *
 * @param {string} html the response text
 * @param {string} [what] short context, shown in the message
 * @returns {boolean} whether the caller may go on and attach it
 */
function kxAcceptResponse(html, what) {
  if (!html || !html.trim()) return false;
  var probe = document.createElement('div');
  probe.innerHTML = html;
  if (probe.querySelector('script')) return true;
  if (probe.querySelector('[class*="kx-"]')) return true;
  var S = window.KX_STRINGS || {};
  kxGrid.showConfirm(
    S.errorTitle || 'Error',
    (S.serverUnexpectedReply || 'The server did not return a valid response') +
      (what ? ' (' + what + ')' : ''),
    'OK', '', null
  );
  return false;
}

/**
 * Print button of a printable document box (KXPrintableDocumentHTML): copies
 * the document of the box into a new window, alone, and opens the print
 * dialog there (where the browser also offers to save it as PDF). The title
 * of the page comes from the data-title of the button.
 * @param {HTMLElement} btn the Print button
 */
function kxPrintDocument(btn) {
  var box = btn.closest('.kx-msgbox-dialog');
  var doc = box ? box.querySelector('.kx-printable-document') : null;
  if (!doc) return;
  var w = window.open('', '_blank');
  if (!w) return; // a popup blocker said no
  w.document.open();
  w.document.write('<!DOCTYPE html><html><head><meta charset="utf-8"><title></title></head><body></body></html>');
  w.document.close();
  w.document.title = btn.getAttribute('data-title') || '';
  w.document.body.innerHTML = doc.innerHTML;
  w.focus();
  w.print();
}

/**
 * Draggable dialog support — event delegation on document.
 * Drag starts on mousedown on .kx-dialog-header, moves the .kx-dialog via
 * absolute positioning within the .kx-dialog-overlay.
 */
(function() {
  var drag = null; // { dlg, startX, startY, origX, origY }

  document.addEventListener('mousedown', function(e) {
    var header = e.target.closest('.kx-dialog-header');
    if (!header) return;
    // Don't drag when clicking close button
    if (e.target.closest('.kx-dialog-close-btn')) return;
    var dlg = header.closest('.kx-dialog');
    if (!dlg) return;

    // On first drag, switch from CSS-centered (transform) to absolute pixel position
    var ct = getComputedStyle(dlg).transform;
    if (ct && ct !== 'none') {
      var rect = dlg.getBoundingClientRect();
      var overlay = dlg.parentElement;
      var oRect = overlay.getBoundingClientRect();
      dlg.style.left = (rect.left - oRect.left) + 'px';
      dlg.style.top = (rect.top - oRect.top) + 'px';
      dlg.style.transform = 'none';
    }

    drag = {
      dlg: dlg,
      startX: e.clientX,
      startY: e.clientY,
      origX: parseInt(dlg.style.left, 10) || 0,
      origY: parseInt(dlg.style.top, 10) || 0
    };
    e.preventDefault();
  });

  document.addEventListener('mousemove', function(e) {
    if (!drag) return;
    var dx = e.clientX - drag.startX;
    var dy = e.clientY - drag.startY;
    drag.dlg.style.left = (drag.origX + dx) + 'px';
    drag.dlg.style.top = (drag.origY + dy) + 'px';
  });

  document.addEventListener('mouseup', function() {
    drag = null;
  });
})();

/**
 * Keyboard navigation for grid rows (like Kitto1 ExtJS grids).
 * ArrowUp/ArrowDown: move selection between rows.
 * ArrowLeft/ArrowRight: previous/next page.
 * Ctrl+ArrowLeft/Ctrl+ArrowRight: first/last page.
 * Enter: open the selected record (edit or view).
 * Delegated on document so it works for all grids without tabindex.
 */
document.addEventListener('keydown', function(e) {
  var key = e.key;
  if (key !== 'ArrowUp' && key !== 'ArrowDown' && key !== 'Enter'
      && key !== 'ArrowLeft' && key !== 'ArrowRight'
      && key !== 'Home' && key !== 'End'
      && key !== 'PageUp' && key !== 'PageDown') return;
  // Don't interfere with inputs, textareas, selects, or open dialogs/overlays
  var tag = document.activeElement ? document.activeElement.tagName : '';
  if (tag === 'INPUT' || tag === 'TEXTAREA' || tag === 'SELECT') return;
  if (document.querySelector('.kx-dialog-overlay, .kx-msgbox-overlay')) return;
  // ArrowLeft/ArrowRight: pager navigation (works even without row selection)
  if (key === 'ArrowLeft' || key === 'ArrowRight') {
    // Find pager from selected row's grid, or from any visible grid
    var sel = document.querySelector('.kx-row-selected');
    var tbody = sel ? sel.closest('tbody') : document.querySelector('tbody[id^="kx-list-body-"]');
    if (!tbody) return;
    var viewName = tbody.id.replace('kx-list-body-', '');
    var pager = document.getElementById('kx-list-pager-' + viewName);
    if (!pager) return;
    // Pager buttons order: [First, Prev, Next, Last]
    var buttons = pager.querySelectorAll('button');
    if (buttons.length < 4) return;
    var btn;
    if (e.ctrlKey) {
      btn = (key === 'ArrowLeft') ? buttons[0] : buttons[3]; // First / Last
    } else {
      btn = (key === 'ArrowLeft') ? buttons[1] : buttons[2]; // Prev / Next
    }
    if (btn && !btn.disabled) {
      btn.click();
      e.preventDefault();
    }
    return;
  }

  // ArrowUp/ArrowDown/Home/End/Enter: require a selected row
  var sel = document.querySelector('.kx-row-selected');
  if (!sel) {
    // No row selected: select the first row of the visible grid
    if (key === 'ArrowUp' || key === 'ArrowDown' || key === 'Home' || key === 'End'
        || key === 'PageUp' || key === 'PageDown') {
      var firstRow = document.querySelector('tbody[id^="kx-list-body-"] tr[data-key]');
      if (firstRow) {
        e.preventDefault();
        firstRow.click();
        firstRow.scrollIntoView({ block: 'nearest' });
      }
    }
    return;
  }
  var tbody = sel.closest('tbody');
  if (!tbody) return;

  if (key === 'Enter') {
    sel.dispatchEvent(new MouseEvent('dblclick', { bubbles: true }));
    e.preventDefault();
    return;
  }

  // ArrowUp/ArrowDown/Home/End: row navigation
  var rows = Array.prototype.slice.call(tbody.querySelectorAll('tr[data-key]'));
  var idx = rows.indexOf(sel);
  if (idx < 0) return;
  var next;
  if (key === 'Home' || key === 'PageUp') next = 0;
  else if (key === 'End' || key === 'PageDown') next = rows.length - 1;
  else next = (key === 'ArrowUp') ? idx - 1 : idx + 1;
  if (next < 0 || next >= rows.length || next === idx) return;

  e.preventDefault();
  rows[next].click();
  rows[next].scrollIntoView({ block: 'nearest' });
});

var kxGrid = {

  /**
   * Prepares sort state before HTMX fires the column-header request.
   * Hidden inputs sort/dir carry CSV lists ("FIELD1,FIELD2" and "asc,desc"),
   * same length. Plain click replaces the list with a single column (toggles
   * direction if same column). Ctrl/Cmd/Shift+click adds the column as an
   * additional sort key, or toggles its direction if already present.
   */
  prepareSort: function(th, viewName, event) {
    var field = th.dataset.field;
    var stateDiv = document.getElementById('kx-list-state-' + viewName);
    if (!stateDiv) return;
    var sortInput = stateDiv.querySelector('input[name="sort"]');
    var dirInput = stateDiv.querySelector('input[name="dir"]');
    if (!sortInput || !dirInput) return;

    var fields = sortInput.value ? sortInput.value.split(',') : [];
    var dirs = dirInput.value ? dirInput.value.split(',') : [];
    // Keep arrays aligned in length
    while (dirs.length < fields.length) dirs.push('asc');
    if (dirs.length > fields.length) dirs.length = fields.length;

    var additive = !!(event && (event.ctrlKey || event.metaKey || event.shiftKey));
    var idx = fields.indexOf(field);

    if (additive) {
      if (idx >= 0) dirs[idx] = dirs[idx] === 'asc' ? 'desc' : 'asc';
      else { fields.push(field); dirs.push('asc'); }
    } else if (fields.length === 1 && idx === 0) {
      dirs[0] = dirs[0] === 'asc' ? 'desc' : 'asc';
    } else {
      fields = [field];
      dirs = ['asc'];
    }

    sortInput.value = fields.join(',');
    dirInput.value = dirs.join(',');
    this.updateSortIndicators(viewName);
  },

  /**
   * Updates sort arrow CSS classes on column headers to match hidden state.
   * For multi-column sort, each active column also gets a data-sort-index
   * attribute (1-based) used by CSS to show the sort position badge.
   */
  updateSortIndicators: function(viewName) {
    var stateDiv = document.getElementById('kx-list-state-' + viewName);
    if (!stateDiv) return;
    var sortEl = stateDiv.querySelector('input[name="sort"]');
    var dirEl = stateDiv.querySelector('input[name="dir"]');
    var fields = sortEl && sortEl.value ? sortEl.value.split(',') : [];
    var dirs = dirEl && dirEl.value ? dirEl.value.split(',') : [];

    var thead = document.getElementById('kx-list-head-' + viewName);
    if (!thead) return;

    var multi = fields.length > 1;
    thead.querySelectorAll('th.kx-col-sortable').forEach(function(t) {
      t.classList.remove('kx-sort-asc', 'kx-sort-desc');
      t.removeAttribute('data-sort-index');
      var idx = fields.indexOf(t.dataset.field);
      if (idx >= 0) {
        t.classList.add((dirs[idx] || 'asc') === 'desc' ? 'kx-sort-desc' : 'kx-sort-asc');
        if (multi) t.setAttribute('data-sort-index', idx + 1);
      }
    });
  },

  /**
   * Syncs native tooltips on grid cells so they appear only when the content
   * is actually truncated by the column width. For each <td> carrying a
   * data-full attribute (emitted server-side with the complete value),
   * compares scrollWidth vs clientWidth: if overflowing, sets title to the
   * full value; otherwise removes the title so no tooltip shows. Must run
   * after initial render, after every HTMX swap of the tbody, and at the
   * end of a column drag resize.
   * @param {Element|Document} [root] Optional scope (defaults to document).
   */
  syncCellTitles: function(root) {
    // Defer to next frame so the browser has settled layout — scrollWidth and
    // clientWidth are reliable only after the reflow following a DOM swap or
    // an inline width change.
    requestAnimationFrame(function() {
      var scope = root || document;
      var cells = scope.querySelectorAll('td[data-full]');
      for (var i = 0; i < cells.length; i++) {
        var td = cells[i];
        if (td.scrollWidth > td.clientWidth) {
          td.title = td.dataset.full;
        } else if (td.hasAttribute('title')) {
          td.removeAttribute('title');
        }
      }
    });
  },

  /**
   * Starts a column resize drag from a <th>'s right-edge handle.
   * Ephemeral: the width is set inline on the <th> and is discarded when
   * the grid is re-rendered (no persistence). The handle stops propagation
   * so it never triggers column sort. The grid container has overflow:auto,
   * so a horizontal scrollbar appears if the user widens a column past the
   * viewport.
   */
  startColResize: function(event, handle) {
    event.preventDefault();
    event.stopPropagation();
    var th = handle.parentElement;
    if (!th) return;
    var startX = event.clientX;
    var startWidth = th.offsetWidth;
    handle.classList.add('kx-col-resizing');
    // Global body class forces col-resize cursor on every element during drag,
    // beating more specific rules (sortable headers, row hover, ...) via CSS !important.
    document.body.classList.add('kx-col-resize-active');

    function onMove(e) {
      var w = Math.max(30, startWidth + (e.clientX - startX));
      th.style.width = w + 'px';
      th.style.minWidth = w + 'px';
      th.style.maxWidth = w + 'px';
    }
    function onUp() {
      document.removeEventListener('mousemove', onMove);
      document.removeEventListener('mouseup', onUp);
      handle.classList.remove('kx-col-resizing');
      document.body.classList.remove('kx-col-resize-active');
      // Swallow the click event the browser emits after mouseup when it lands
      // inside the <th>: without this the column's onclick would trigger a sort.
      // Capture phase + {once:true} so the handler is removed after firing.
      th.addEventListener('click', function swallow(e) {
        e.stopPropagation();
        e.preventDefault();
      }, { capture: true, once: true });
      // Re-sync tooltips: cells that became fully visible lose the title,
      // cells still truncated keep it.
      var table = th.closest('table');
      if (table) kxGrid.syncCellTitles(table);
    }
    document.addEventListener('mousemove', onMove);
    document.addEventListener('mouseup', onUp);
  },

  /**
   * Applies RowClassProvider to all rows in a grid.
   * Reads the JS function from tbody data-row-class-provider attribute,
   * evaluates it, and calls it for each row with a Kitto1-compatible
   * record object ({ get: function(fieldName) {...}, data: {...} }).
   */
  applyRowClasses: function(viewName) {
    var tbody = document.getElementById('kx-list-body-' + viewName);
    if (!tbody) return;
    var provider = tbody.dataset.rowClassProvider;
    if (!provider) return;

    var fn;
    try {
      fn = new Function('return (' + provider + ')')();
    } catch(e) { return; }

    tbody.querySelectorAll('tr[data-fields]').forEach(function(tr) {
      var fields;
      try { fields = JSON.parse(tr.dataset.fields); } catch(e) { return; }
      var record = {
        get: function(name) { return fields[name]; },
        data: fields
      };
      var cls = fn(record);
      if (cls) {
        tr.classList.add('kx-custom-row');
        cls.split(/\s+/).forEach(function(c) { if (c) tr.classList.add(c); });
      }
    });
  },

  /**
   * Handles row click: toggles selection, updates hidden key input,
   * enables/disables toolbar buttons requiring selection.
   */
  select: function(row, viewName) {
    var container = row.closest('[id^="kx-list-body-"]');
    if (!container) return;
    var prev = container.querySelector('.kx-row-selected');
    if (prev === row) return; // already selected, keep it
    if (prev) prev.classList.remove('kx-row-selected');
    row.classList.add('kx-row-selected');
    document.getElementById('kx-selected-key-' + viewName).value = row.dataset.key;
    kxGrid.updateButtons(viewName, true);
    // A form hosted beside the grid follows the selection
    kxDataPanel.recordChanged(viewName, row.dataset.key);
  },

  /**
   * Handles double-click on a grid data row.
   * Reads the operation (edit/view) from the tbody data-dblclick attribute.
   */
  rowDblClick: function(row, viewName) {
    var container = row.closest('[data-dblclick]');
    if (!container) return;
    var op = container.dataset.dblclick;
    if (op === 'select') {
      // Lookup grid: a double click picks the row, same as the Select button.
      kxForm.onLookupSelect(viewName);
      return;
    }
    if (container.dataset.detailView) {
      kxForm.openDetailForm(
        container.dataset.detailView, op,
        container.dataset.aliasView,
        parseInt(container.dataset.detailIndex, 10),
        container.dataset.masterView,
        container.dataset.masterKey,
        container.dataset.fkField || ''
      );
    } else {
      kxGrid.openForm(viewName, op);
    }
  },

  /**
   * Enables or disables all toolbar buttons that require a row selection.
   */
  updateButtons: function(viewName, enabled) {
    var toolbar = document.getElementById('kx-list-toolbar-' + viewName);
    if (!toolbar) return;
    // Search toolbar and its parent dialog body for selection-dependent buttons
    // (in lookup mode, Select button is in the footer, not the toolbar)
    var scope = toolbar.closest('.kx-dialog-body') || toolbar;
    scope.querySelectorAll('.kx-requires-selection').forEach(function(btn) {
      btn.disabled = !enabled;
    });
  },

  /**
   * Clears row selection and disables selection-dependent buttons.
   * Called automatically after HTMX swaps new tbody content.
   */
  clearSelection: function(viewName) {
    var keyInput = document.getElementById('kx-selected-key-' + viewName);
    if (keyInput) keyInput.value = '';
    kxGrid.updateButtons(viewName, false);
  },

  /**
   * Returns the current selected record key string (URL-encoded field=value pairs).
   */
  getSelectedKey: function(viewName) {
    var input = document.getElementById('kx-selected-key-' + viewName);
    return input ? input.value : '';
  },

  /**
   * Collects current filter and state values for a view, to be sent with requests.
   */
  collectValues: function(viewName, extra) {
    var values = extra || {};
    // State values (limit, sort, dir)
    var stateDiv = document.getElementById('kx-list-state-' + viewName);
    if (stateDiv) {
      stateDiv.querySelectorAll('input').forEach(function(inp) {
        if (inp.name) values[inp.name] = inp.value;
      });
    }
    // Filter values (f_0, f_1, ...)
    var filterForm = document.getElementById('kx-filter-form-' + viewName);
    if (filterForm) {
      filterForm.querySelectorAll('input, select').forEach(function(inp) {
        if (inp.name) {
          if (inp.type === 'checkbox')
            values[inp.name] = inp.checked ? inp.value : '';
          else
            values[inp.name] = inp.value;
        }
      });
    }
    return values;
  },

  /**
   * Shows a modal confirmation dialog (replaces browser confirm()).
   * @param {string} title - Dialog header text (e.g. "Confirm")
   * @param {string} message - Body text (HTML-encoded by caller)
   * @param {string} yesLabel - Yes button label
   * @param {string} noLabel - No button label
   * @param {function} onYes - Callback when user clicks Yes
   */
  showConfirm: function(title, message, yesLabel, noLabel, onYes, onNo) {
    // Detect mode: error from title, then confirm (two buttons) vs info (one button).
    var isConfirm = noLabel && noLabel.length > 0;
    var mode = /error|errore/i.test(title) ? 'error' : (isConfirm ? 'confirm' : 'info');
    var overlay = document.createElement('div');
    overlay.className = 'kx-msgbox-overlay';
    overlay.innerHTML =
      '<div class="kx-msgbox-dialog kx-msgbox-' + mode + '" onclick="event.stopPropagation()">' +
        '<div class="kx-msgbox-header kx-msgbox-' + mode + '">' +
          '<div class="kx-msgbox-icon kx-msgbox-icon-' + mode + '"></div>' +
          '<span>' + title + '</span>' +
          '<button class="kx-msgbox-close">' + KX_CLOSE_ICON + '</button>' +
        '</div>' +
        '<div class="kx-msgbox-body">' + message + '</div>' +
        '<div class="kx-msgbox-footer">' +
          '<button class="kx-msgbox-btn-yes">' + yesLabel + '</button>' +
          (isConfirm ? '<button class="kx-msgbox-btn-no">' + noLabel + '</button>' : '') +
        '</div>' +
      '</div>';
    // Close on overlay click
    overlay.addEventListener('click', function(e) {
      if (e.target === overlay) overlay.remove();
    });
    // Close button
    overlay.querySelector('.kx-msgbox-close').addEventListener('click', function() {
      overlay.remove();
    });
    // No button (only present for confirm dialogs)
    var noBtn = overlay.querySelector('.kx-msgbox-btn-no');
    if (noBtn) {
      noBtn.addEventListener('click', function() {
        overlay.remove();
        if (onNo) onNo();
      });
    }
    // Yes/OK button
    overlay.querySelector('.kx-msgbox-btn-yes').addEventListener('click', function() {
      overlay.remove();
      if (onYes) onYes();
    });
    document.body.appendChild(overlay);
    kxMakeDraggable(overlay.querySelector('.kx-msgbox-dialog'));
  },

  /**
   * Shows a brief toast notification at the bottom of the screen.
   * Auto-dismisses after 3 seconds.
   */
  showToast: function(title, message) {
    var toast = document.createElement('div');
    toast.className = 'kx-toast';
    toast.innerHTML = '<div class="kx-toast-title">' + (title || '') + '</div>' +
      '<div class="kx-toast-message">' + (message || '') + '</div>';
    document.body.appendChild(toast);
    // Trigger reflow then add visible class for animation
    toast.offsetHeight;
    toast.classList.add('kx-toast-visible');
    setTimeout(function() {
      toast.classList.remove('kx-toast-visible');
      setTimeout(function() { toast.remove(); }, 300);
    }, 3000);
  },

  /**
   * Deletes the selected record after user confirmation via modal dialog.
   * Sends POST to kx/view/{ViewName}/delete with key + current state/filter values.
   * Server returns refreshed grid data (rows + OOB pager/state).
   */
  deleteRecord: function(viewName, title, confirmMsg, yesLabel, noLabel) {
    var key = kxGrid.getSelectedKey(viewName);
    if (!key) return;

    kxGrid.showConfirm(title, confirmMsg, yesLabel, noLabel, function() {
      kxDataPanel.requestRefresh(viewName);
      var values = kxGrid.collectValues(viewName, { key: key, start: '0' });
      htmx.ajax('POST', 'kx/view/' + viewName + '/delete', {
        target: '#kx-list-body-' + viewName,
        swap: 'innerHTML',
        values: values,
        headers: { 'X-KittoX': 'true' }
      }).then(function() {
        // Only show toast if no error dialog appeared
        if (!document.querySelector('.kx-msgbox-overlay'))
          kxGrid.showToast(window.KX_STRINGS.appTitle || '', window.KX_STRINGS.dataDeleted || 'Data deleted');
      });
    });
  },

  /**
   * Opens the Form controller for the given operation.
   * For 'add', no selection is required. For 'edit'/'view'/'dup', uses selected key.
   * Fetches form HTML from server and inserts as dialog overlay.
   */
  openForm: function(viewName, op, explicitKey, extraParams) {
    var key = '';
    if (typeof explicitKey === 'string' && explicitKey) {
      key = explicitKey;
    } else if (op !== 'add') {
      key = kxGrid.getSelectedKey(viewName);
      if (!key) return;
    }
    // The view hosts the form of the current record beside the grid: every
    // form operation happens there, never in a dialog (the two would share
    // their element ids).
    if (kxDataPanel.hasRecordPanel(viewName)) {
      kxDataPanel.loadRecord(viewName, op, key, extraParams);
      return;
    }
    var url = 'kx/view/' + viewName + '/form?op=' + op;
    if (key) url += '&key=' + encodeURIComponent(key);
    if (extraParams) url += '&' + extraParams;
    var loadingEl = document.getElementById('kx-loading');
    if (loadingEl) loadingEl.classList.add('kx-busy');
    kxFetchWithTimeout(url, { headers: { 'X-KittoX': 'true' } })
      .then(function(r) {
        // Non-2xx (e.g. 404 from ACL deny / view not found, or a transport
        // failure): surface the error to the user instead of silently parsing
        // the engine's fallback HTML body (which would append an orphan <html>).
        if (!r.ok) { kxReportRequestError(r); return null; }
        return r.text();
      })
      .then(function(html) {
        if (html === null) return;
        if (!kxAcceptResponse(html, 'form')) return;
        var div = document.createElement('div');
        div.innerHTML = html;
        if (div.firstElementChild) {
          var el = div.firstElementChild;
          document.body.appendChild(el);
          // Execute inline scripts (e.g. detail tab loading)
          el.querySelectorAll('script').forEach(function(script) {
            var s = document.createElement('script');
            s.textContent = script.textContent;
            document.head.appendChild(s);
            document.head.removeChild(s);
          });
          // Initialize SunEditor on HTMLMemo fields
          kxForm.initHtmlEditors(viewName);
          // Focus the first editable field so arrow keys don't scroll the grid behind
          var focusable = el.querySelector('input:not([type="hidden"]):not([disabled]):not([readonly]), select:not([disabled]), textarea:not([disabled])');
          if (focusable) focusable.focus();
          else { el.setAttribute('tabindex', '-1'); el.focus(); }
        }
      })
      .catch(function(err) {
        kxReportRequestError(err);
      })
      .finally(function() {
        if (loadingEl) loadingEl.classList.remove('kx-busy');
      });
  },

  /**
   * Refreshes the grid data by re-fetching from the server.
   * Sends current filter and state values; resets to first page.
   */
  refreshData: function(viewName) {
    kxDataPanel.requestRefresh(viewName);
    var values = kxGrid.collectValues(viewName, { start: '0' });
    htmx.ajax('POST', 'kx/view/' + viewName + '/data', {
      target: '#kx-list-body-' + viewName,
      swap: 'innerHTML',
      values: values,
      headers: { 'X-KittoX': 'true' }
    });
  },

  /**
   * Toggles visibility of a group's data rows and swaps the header icon.
   * Used by GroupingList controller for collapsible group headers.
   * @param {string} viewName - View name
   * @param {number} groupIndex - Zero-based group index
   */
  toggleGroup: function(viewName, groupIndex) {
    var rows = document.querySelectorAll('.kx-grp-' + viewName + '-' + groupIndex);
    var header = document.getElementById('kx-grp-hdr-' + viewName + '-' + groupIndex);
    if (!header || rows.length === 0) return;
    var icon = header.querySelector('.kx-group-toggle');
    var visible = rows[0].style.display !== 'none';
    rows.forEach(function(r) { r.style.display = visible ? 'none' : ''; });
    if (icon) icon.innerHTML = visible ? '&#x25B6;' : '&#x25BC;';
  },

  /**
   * Executes a ToolView action from a toolbar button.
   * Reads configuration from data-* attributes on the button element:
   *   data-view: view name
   *   data-tool: tool node name
   *   data-requiresel: "true" if selection is required
   *   data-confirm: optional confirmation message (HTML)
   *   data-autorefresh: "All" or "Current" to refresh grid after execution
   *   data-upload: "true" for upload tools (opens file picker)
   *   data-accept: file accept filter (e.g. ".jpg,.png")
   *
   * For download tools: uses fetch() + blob to trigger file save dialog.
   * For upload tools: opens a file picker, then sends multipart/form-data.
   * For other tools: sends POST and handles response.
   */
  executeTool: function(btn) {
    var viewName = btn.dataset.view;
    var toolName = btn.dataset.tool;
    var requireSel = btn.dataset.requiresel === 'true';
    var confirmMsg = btn.dataset.confirm || '';
    var autoRefresh = btn.dataset.autorefresh || '';
    var isUpload = btn.dataset.upload === 'true';
    var acceptFilter = btn.dataset.accept || '';
    // data-key: form-toolbar buttons carry the open record's key so the tool
    // operates on that record (Kitto1 ServerRecord parity); list-toolbar buttons
    // omit it and fall back to getSelectedKey() when requireSel is true.
    var formKey = btn.dataset.key || '';

    // Check selection if required
    if (requireSel && !formKey) {
      var key = kxGrid.getSelectedKey(viewName);
      if (!key) return;
    }

    function doExecute(file) {
      var url = 'kx/view/' + viewName + '/tool/' + toolName;
      var body;
      var headers = {};
      var loadingEl = document.getElementById('kx-loading');

      if (isUpload && file) {
        // Upload: multipart/form-data with file
        body = new FormData();
        body.append('file', file);
        var vals = kxGrid.collectValues(viewName, {});
        if (formKey) vals.key = formKey;
        else if (requireSel) vals.key = kxGrid.getSelectedKey(viewName);
        for (var k in vals) body.append(k, vals[k]);
        // Don't set Content-Type; browser sets multipart boundary automatically
        headers['X-KittoX'] = 'true';
      } else {
        // Regular tool: URL-encoded form data
        var values = kxGrid.collectValues(viewName, {});
        if (formKey) values.key = formKey;
        else if (requireSel) values.key = kxGrid.getSelectedKey(viewName);
        body = new URLSearchParams();
        for (var k in values) body.append(k, values[k]);
        headers['Content-Type'] = 'application/x-www-form-urlencoded';
        headers['X-KittoX'] = 'true';
      }

      // Show loading overlay
      if (loadingEl) loadingEl.classList.add('kx-busy');

      kxFetchWithTimeout(url, {
        method: 'POST',
        body: body,
        headers: headers
      }).then(function(response) {
        // A failed tool answers with the server's dialog (X-KittoX-Dialog):
        // show it. Turning the body into an Error lost it, and the user read
        // 'Server is not responding' for an SMS without a number or an SMTP
        // server that refused the mail.
        if (!response.ok) { kxReportRequestError(response); return; }
        var disposition = response.headers.get('Content-Disposition');
        if (disposition && disposition.indexOf('attachment') !== -1) {
          // Download file via blob
          var filenameMatch = disposition.match(/filename[^;=\n]*=["']?([^"';\n]*)["']?/);
          var filename = filenameMatch ? filenameMatch[1] : 'download';
          return response.blob().then(function(blob) {
            var blobUrl = URL.createObjectURL(blob);
            var a = document.createElement('a');
            a.href = blobUrl;
            a.download = filename;
            document.body.appendChild(a);
            a.click();
            document.body.removeChild(a);
            URL.revokeObjectURL(blobUrl);
            if (autoRefresh) kxGrid.refreshData(viewName);
          });
        } else {
          // Non-download tool: honor an HX-Trigger showToast header (e.g. a
          // background job that was started), then any inline HTML fragment.
          var trig = response.headers.get('HX-Trigger');
          if (trig) {
            try {
              var evt = JSON.parse(trig);
              if (evt && evt.showToast)
                kxGrid.showToast(window.KX_STRINGS.appTitle || '', evt.showToast);
            } catch (e) { /* ignore malformed trigger */ }
          }
          return response.text().then(function(html) {
            if (kxAcceptResponse(html, 'tool')) {
              var div = document.createElement('div');
              div.innerHTML = html;
              if (div.firstElementChild)
                document.body.appendChild(div.firstElementChild);
            }
            if (autoRefresh) kxGrid.refreshData(viewName);
          });
        }
      }).catch(function(err) {
        kxReportRequestError(err);
      }).finally(function() {
        // Hide loading overlay
        if (loadingEl) loadingEl.classList.remove('kx-busy');
      });
    }

    function startExecution() {
      if (isUpload) {
        // Open file picker, then execute with selected file
        var input = document.createElement('input');
        input.type = 'file';
        if (acceptFilter) input.accept = acceptFilter;
        input.onchange = function() {
          if (input.files && input.files[0]) {
            doExecute(input.files[0]);
          }
        };
        input.click();
      } else {
        doExecute(null);
      }
    }

    if (confirmMsg) {
      kxGrid.showConfirm('Confirm', confirmMsg, 'Yes', 'No', startExecution);
    } else {
      startExecution();
    }
  }
};

/**
 * kxForm — Form dialog helpers for KittoX Form controller.
 * Handles save (POST), cancel (close), and server response processing.
 */
var kxForm = {

  /** Registry of active SunEditor instances keyed by textarea name */
  _htmlEditors: {},

  /**
   * Initializes SunEditor on all .kx-html-editor textareas inside a form.
   * Called after the form dialog HTML is inserted into the DOM.
   */
  initHtmlEditors: function(viewName) {
    if (typeof SUNEDITOR === 'undefined') return;
    var form = document.getElementById('kx-form-' + viewName);
    if (!form) return;
    form.querySelectorAll('textarea.kx-html-editor').forEach(function(ta) {
      if (kxForm._htmlEditors[ta.name]) return; // already initialized
      var isReadOnly = ta.hasAttribute('readonly') || ta.hasAttribute('disabled');
      // Build toolbar from data attributes (HTMLEditor YAML options)
      var buttons = [];
      if (!isReadOnly) {
        if (!ta.dataset.noFont) buttons.push(['font', 'fontSize']);
        else if (!ta.dataset.noFontsize) buttons.push(['fontSize']);
        if (!ta.dataset.noFormat) buttons.push(['bold', 'italic', 'underline', 'strike']);
        if (!ta.dataset.noColors) buttons.push(['fontColor', 'hiliteColor']);
        if (!ta.dataset.noAlign) buttons.push(['align']);
        if (!ta.dataset.noLinks) buttons.push(['link']);
        if (!ta.dataset.noLists) buttons.push(['list']);
        if (!ta.dataset.noSource) buttons.push(['codeView']);
      }
      // Read width from data attribute (ch units, set by Delphi from DisplayWidth)
      var editorWidth = ta.dataset.editorWidth;
      // Calculate editor height: rows * 16 * heightFactor (from Defaults/Layout/Char_Height_Factor).
      // Default factor is 1.0; Kitto1-compatible apps use ~0.8 to match LinesToPixels formula.
      // SunEditor height = editing area only, so subtract toolbar (~40px) + status bar (~25px).
      var rows = parseInt(ta.getAttribute('rows'), 10) || 5;
      var heightFactor = parseFloat(ta.dataset.heightFactor) || 1;
      var totalHeight = Math.round(rows * 16 * heightFactor);
      var editorHeight = Math.max(totalHeight - 65, 50) + 'px';
      var fieldName = ta.name;
      var editor = SUNEDITOR.create(ta, {
        buttonList: buttons,
        defaultTag: 'div',
        height: editorHeight,
        width: editorWidth ? editorWidth + 'ch' : '100%',
        tabDisable: true,
        resizingBar: true,
        showPathLabel: false,
        font: [
          'Arial', 'Comic Sans MS', 'Courier New', 'Georgia',
          'Impact', 'Lucida Console', 'Tahoma, sans-serif',
          'Times New Roman', 'Trebuchet MS', 'Verdana'
        ]
      });
      if (isReadOnly) {
        editor.disable();
      }
      // Attach custom drag-to-resize on the resize bar
      var seRoot = ta.closest('.kx-form-field') ?
        ta.closest('.kx-form-field').querySelector('.sun-editor') : null;
      if (seRoot) {
        seRoot._kxResizeCleanup = attachSunEditorResize(seRoot);
        // SunEditor's editor.disable() adds se-disabled to .se-wrapper-inner
        // (the editing area), NOT to the .sun-editor root. Tag the root
        // ourselves so CSS can hide the empty toolbar + resize bar when readonly.
        if (isReadOnly) seRoot.classList.add('kx-se-readonly');
      }
      // Remove name from original textarea so it won't be serialized by form;
      // syncHtmlEditors will create a hidden input with the correct value.
      ta.removeAttribute('name');
      ta.dataset.fieldName = fieldName;
      kxForm._htmlEditors[fieldName] = editor;
    });
  },

  /**
   * Syncs SunEditor content back into the underlying textarea elements
   * so that the form serialization picks up the HTML content.
   */
  syncHtmlEditors: function(viewName) {
    var form = document.getElementById('kx-form-' + viewName);
    if (!form) return;
    // SunEditor may move the original textarea; use our registry to sync
    Object.keys(kxForm._htmlEditors).forEach(function(name) {
      var editor = kxForm._htmlEditors[name];
      if (!editor) return;
      var content = editor.getContents();
      // Ensure a hidden input inside the form carries the value
      var hidden = form.querySelector('input[type="hidden"][name="' + name + '"]');
      if (!hidden) {
        hidden = document.createElement('input');
        hidden.type = 'hidden';
        hidden.name = name;
        form.appendChild(hidden);
      }
      hidden.value = content;
    });
  },

  /**
   * Destroys SunEditor instances for a form (cleanup on close).
   */
  destroyHtmlEditors: function(viewName) {
    var form = document.getElementById('kx-form-' + viewName);
    if (!form) return;
    // Cleanup resize handlers
    form.querySelectorAll('.sun-editor').forEach(function(se) {
      if (se._kxResizeCleanup) {
        se._kxResizeCleanup();
        delete se._kxResizeCleanup;
      }
    });
    form.querySelectorAll('textarea.kx-html-editor').forEach(function(ta) {
      var key = ta.dataset.fieldName || ta.name;
      var editor = kxForm._htmlEditors[key];
      if (editor) {
        editor.destroy();
        delete kxForm._htmlEditors[key];
      }
    });
  },

  // Common prologue for save/saveCache/saveDetail: syncs HTML editors, locks
  // the Save button to prevent concurrent submits, and validates required
  // fields (switching to the page of the first invalid one on multi-page forms).
  // Returns the save button element (may be null) on success, or false if the
  // caller must abort (save already in progress or validation failed).
  _prepareSave: function(form, viewName) {
    kxForm.syncHtmlEditors(viewName);
    var saveBtn = form.querySelector('.kx-form-btn-save');
    if (saveBtn && saveBtn.disabled) return false;
    if (saveBtn) saveBtn.disabled = true;
    if (!kxForm._validateRequiredFields(form, viewName)) {
      if (saveBtn) saveBtn.disabled = false;
      return false;
    }
    return saveBtn;
  },

  // On multi-page forms (PageBreak), switches to the page containing the first
  // invalid required field. Returns true if the form is valid.
  _validateRequiredFields: function(form, viewName) {
    var inputs = form.querySelectorAll('input[required], select[required], textarea[required]');
    for (var i = 0; i < inputs.length; i++) {
      var field = inputs[i];
      if (field.value || field.type === 'checkbox') continue;

      var page = field.closest('.kx-form-page');
      if (page && page.style.display === 'none') {
        var fieldPages = form.querySelectorAll('.kx-form-page:not(.kx-detail-page)');
        for (var p = 0; p < fieldPages.length; p++) {
          if (fieldPages[p] === page) {
            kxForm.switchPage(viewName, p);
            break;
          }
        }
      }

      // A required large-reference keeps its value in a hidden input that can't
      // be focused or show a validity bubble. Redirect focus + message to the
      // visible (readonly) display input of the same lookup wrapper.
      var reportEl = field;
      if (field.type === 'hidden') {
        var lookupWrap = field.closest('.kx-form-lookup-wrapper');
        var disp = lookupWrap && lookupWrap.querySelector('.kx-form-lookup-display');
        if (disp) reportEl = disp;
      }

      // rAF: wait for reflow so reportValidity() can anchor the tooltip to the
      // now-visible field (display:none elements have 0x0 rect).
      requestAnimationFrame(function() {
        if (reportEl === field) {
          reportEl.focus();
          reportEl.reportValidity();
        } else {
          // reportEl is the readonly display input of a lookup. A readonly input
          // is barred from constraint validation, so lift readonly and force a
          // message to make the bubble appear. Keep both in place until the user
          // leaves the field, otherwise clearing them would hide the bubble.
          var msg = (window.KX_STRINGS && KX_STRINGS.requiredField) || 'Campo obbligatorio';
          reportEl.removeAttribute('readonly');
          reportEl.setCustomValidity(msg);
          reportEl.focus();
          reportEl.reportValidity();
          var restore = function() {
            reportEl.setCustomValidity('');
            reportEl.setAttribute('readonly', '');
            reportEl.removeEventListener('blur', restore);
          };
          reportEl.addEventListener('blur', restore);
        }
      });
      return false;
    }
    return true;
  },

  /**
   * Saves form data by POSTing to the server.
   * Collects all inputs from the form, sends as URL-encoded form data.
   * On success: server returns a script tag that calls onSaveSuccess.
   * On error: server returns an error dialog overlay.
   */
  // Adds the one-shot save flags to the request body. They are not form inputs,
  // so they must be appended explicitly; both a FormData and a URLSearchParams
  // body expose the same append().
  _appendSaveFlags: function(body, flags) {
    if (!flags) return;
    if (flags.saveAll) body.append('_saveAll', 'true');
    if (flags.clone) body.append('_clone', 'true');
  },

  /**
   * Saves the form to the database.
   * The optional flags object carries the intent of this single click:
   *   { saveAll: true } persist the master plus the pending detail changes;
   *   { clone: true }   persist, then insert a copy of the record.
   * Omitting it means a plain save, which on a master-detail form is a
   * save-cache. The intent is passed as an argument on purpose and never
   * stored in the form: it belongs to one request, whereas a hidden input
   * would outlive a failed or aborted attempt and silently change the meaning
   * of the next click (a Confirm would persist and close the form).
   */
  save: function(viewName, op, flags) {
    flags = flags || {};

    // If this form was opened from a detail grid context (any style: Tabs/Bottom/Popup),
    // redirect to saveDetail (detail records save to in-memory store, not to DB).
    // All detail styles use the session store.
    var detailCtx = kxForm._detailContext[viewName];
    if (detailCtx) {
      kxForm.saveDetail(viewName, detailCtx.masterView, detailCtx.tabIndex, op);
      return;
    }

    // Master form with detail tables (any style): Save goes to SaveCache (no DB
    // persist) unless this is a Save All, which persists everything.
    // All detail styles use SaveCache + SaveAll.
    var form = document.getElementById('kx-form-' + viewName);
    if (form && form.dataset.hasDetails === 'true' && !flags.saveAll) {
      kxForm.saveCache(viewName, op);
      return;
    }

    if (!form) return;

    // Refuse if an unresolved notify validation error is pending — the user
    // must change a field (triggering a fresh notify) to clear it.
    if (form.dataset.notifyError) {
      kxGrid.showConfirm('Error', kxEscHtml(form.dataset.notifyError), 'OK', '', null);
      return;
    }

    // Browser validation for required fields (multi-page aware)
    var saveBtn = kxForm._prepareSave(form, viewName);
    if (saveBtn === false) return;

    // Check if any file inputs have files selected (for IsPicture blob upload)
    var fileInputs = form.querySelectorAll('input[type="file"]');
    var hasFiles = false;
    fileInputs.forEach(function(fi) { if (fi.files.length > 0) hasFiles = true; });

    var body, headers;
    if (hasFiles) {
      body = new FormData();
      form.querySelectorAll('input, select, textarea').forEach(function(inp) {
        if (!inp.name) return;
        if (inp.type === 'file') {
          if (inp.files.length > 0) body.append(inp.name, inp.files[0]);
        } else if (inp.type === 'checkbox') {
          body.append(inp.name, inp.checked ? 'true' : 'false');
        } else {
          body.append(inp.name, inp.value);
        }
      });
      kxForm._appendSaveFlags(body, flags);
      // Browser sets Content-Type with multipart boundary automatically
      headers = { 'X-KittoX': 'true' };
    } else {
      body = new URLSearchParams();
      form.querySelectorAll('input, select, textarea').forEach(function(inp) {
        if (!inp.name) return;
        if (inp.type === 'file') return; // skip empty file inputs
        if (inp.type === 'checkbox') {
          body.append(inp.name, inp.checked ? 'true' : 'false');
        } else {
          body.append(inp.name, inp.value);
        }
      });
      kxForm._appendSaveFlags(body, flags);
      headers = { 'Content-Type': 'application/x-www-form-urlencoded', 'X-KittoX': 'true' };
    }

    var loadingEl = document.getElementById('kx-loading');
    if (loadingEl) loadingEl.classList.add('kx-busy');

    kxFetchWithTimeout('kx/view/' + viewName + '/save', {
      method: 'POST',
      body: body,
      headers: headers
    })
    .then(function(r) { if (!r.ok) { kxReportRequestError(r); return null; } return r.text(); })
    .then(function(html) {
      if (kxAcceptResponse(html, 'save')) {
        var div = document.createElement('div');
        div.innerHTML = html;
        // Execute any inline scripts returned by the server
        div.querySelectorAll('script').forEach(function(script) {
          var s = document.createElement('script');
          s.textContent = script.textContent;
          document.head.appendChild(s);
          document.head.removeChild(s);
        });
        // Append non-script elements (e.g. error dialogs)
        while (div.firstElementChild) {
          if (div.firstElementChild.tagName !== 'SCRIPT')
            document.body.appendChild(div.firstElementChild);
          else
            div.removeChild(div.firstElementChild);
        }
      }
    })
    .catch(function(err) {
      kxReportRequestError(err);
    })
    .finally(function() {
      if (loadingEl) loadingEl.classList.remove('kx-busy');
      if (saveBtn) saveBtn.disabled = false;
    });
  },

  /**
   * The form of viewName when it is hosted beside the grid (record panel),
   * null when it is a dialog, a tab or absent.
   */
  _hostedForm: function(viewName) {
    var form = document.getElementById('kx-form-' + viewName);
    return (form && form.closest('.kx-record-body')) ? form : null;
  },

  /**
   * Closes the form dialog without saving. A form hosted beside the grid is
   * not closed: it goes back to the current record in view mode.
   */
  cancel: function(viewName) {
    if (kxForm._hostedForm(viewName)) {
      kxDataPanel.recordChanged(viewName, kxGrid.getSelectedKey(viewName), true);
      return;
    }
    kxForm.destroyHtmlEditors(viewName);
    // Modal form overlay has priority (grid and modal share the same viewName)
    var overlay = document.getElementById('kx-form-overlay-' + viewName);
    if (overlay) {
      overlay.remove();
    } else if (typeof kxTabs !== 'undefined' && document.getElementById('kx-tab-pane-' + viewName)) {
      // Standalone form in tab: close the tab. The store is released by the
      // form-close below, so the tab must not send a second one.
      kxTabs.close(viewName, true);
    } else {
      var el = document.getElementById('kx-' + viewName);
      if (el) el.remove();
    }
    // Notify server to release session store (fire-and-forget)
    fetch('kx/view/' + viewName + '/form-close', {
      method: 'POST', headers: { 'X-KittoX': 'true' }
    }).catch(function() {});
    // Clean up any detail context (set when opening from detail grid)
    delete kxForm._detailContext[viewName];
  },

  /**
   * Called by server response script after successful save.
   * Closes form dialog and refreshes the grid.
   */
  onSaveSuccess: function(viewName) {
    if (kxForm._hostedForm(viewName)) {
      // Hosted beside the grid: the grid reloads and, once swapped, the panel
      // shows the saved record again in view mode (or the first row).
      kxForm.destroyHtmlEditors(viewName);
      kxGrid.showToast(window.KX_STRINGS.appTitle || '', window.KX_STRINGS.dataSaved || 'Data saved');
      kxDataPanel._forceRecord[viewName] = true;
      kxDataPanel.refresh(viewName);
      return;
    }
    kxForm.destroyHtmlEditors(viewName);
    // Modal form overlay has priority (grid and modal share the same viewName)
    var overlay = document.getElementById('kx-form-overlay-' + viewName);
    if (overlay) {
      overlay.remove();
    } else if (typeof kxTabs !== 'undefined' && document.getElementById('kx-tab-pane-' + viewName)) {
      // Standalone form in tab: close the tab
      kxTabs.close(viewName);
    } else {
      var el = document.getElementById('kx-' + viewName);
      if (el) el.remove();
    }
    // Show toast notification
    kxGrid.showToast(window.KX_STRINGS.appTitle || '', window.KX_STRINGS.dataSaved || 'Data saved');
    // Check if this form was opened from a detail grid context
    var ctx = kxForm._detailContext[viewName];
    if (ctx) {
      // Reload the detail tab that spawned this form
      kxForm.loadDetailTab(ctx.masterView, ctx.tabIndex, ctx.masterKey);
      delete kxForm._detailContext[viewName];
    } else if (typeof kxCalendar !== 'undefined' && kxCalendar._instances[viewName]) {
      kxCalendar.refresh(viewName);
    } else {
      kxGrid.refreshData(viewName);
    }
  },

  /**
   * Called by server after saving master only (detail changes still pending).
   * Shows toast, enables Save All button, keeps form open.
   */
  onSaveMasterOnly: function(viewName) {
    kxGrid.showToast(window.KX_STRINGS.appTitle || '', window.KX_STRINGS.dataSaved || 'Data saved');
    // Enable the Save All button
    var form = document.getElementById('kx-form-' + viewName);
    if (form) {
      var saveAllBtn = form.querySelector('.kx-form-btn-saveall');
      if (saveAllBtn) saveAllBtn.disabled = false;
      // Re-enable save button
      var saveBtn = form.querySelector('.kx-form-btn-save');
      if (saveBtn) saveBtn.disabled = false;
    }
  },

  /**
   * Saves form data to the server-side session store (no DB persist).
   * Used by detail forms: Save updates the in-memory store, then switches to ViewMode.
   */
  saveCache: function(viewName, op) {
    var form = document.getElementById('kx-form-' + viewName);
    if (!form) return;

    // Refuse if an unresolved notify validation error is pending — the user
    // must change a field (triggering a fresh notify) to clear it.
    if (form.dataset.notifyError) {
      kxGrid.showConfirm('Error', kxEscHtml(form.dataset.notifyError), 'OK', '', null);
      return;
    }

    // Browser validation for required fields (multi-page aware)
    var saveBtn = kxForm._prepareSave(form, viewName);
    if (saveBtn === false) return;

    var body = new URLSearchParams();
    form.querySelectorAll('input, select, textarea').forEach(function(inp) {
      if (!inp.name) return;
      if (inp.type === 'file') return;
      if (inp.type === 'checkbox') body.append(inp.name, inp.checked ? 'true' : 'false');
      else body.append(inp.name, inp.value);
    });

    var loadingEl = document.getElementById('kx-loading');
    if (loadingEl) loadingEl.classList.add('kx-busy');

    kxFetchWithTimeout('kx/view/' + viewName + '/save-cache', {
      method: 'POST',
      body: body,
      headers: { 'Content-Type': 'application/x-www-form-urlencoded', 'X-KittoX': 'true' }
    })
    .then(function(r) { return r.text(); })
    .then(function(html) {
      if (kxAcceptResponse(html, 'save')) {
        var div = document.createElement('div');
        div.innerHTML = html;
        div.querySelectorAll('script').forEach(function(script) {
          var s = document.createElement('script');
          s.textContent = script.textContent;
          document.head.appendChild(s);
          document.head.removeChild(s);
        });
        while (div.firstElementChild) {
          if (div.firstElementChild.tagName !== 'SCRIPT')
            document.body.appendChild(div.firstElementChild);
          else
            div.removeChild(div.firstElementChild);
        }
      }
    })
    .catch(function(err) {
      kxReportRequestError(err);
    })
    .finally(function() {
      if (loadingEl) loadingEl.classList.remove('kx-busy');
      if (saveBtn) saveBtn.disabled = false;
    });
  },

  /**
   * Called by server after successful save-cache (in-memory, no DB).
   * Switches form to ViewMode, marks pending changes, enables Save All.
   */
  onSaveCacheSuccess: function(viewName) {
    var form = document.getElementById('kx-form-' + viewName);
    if (form) {
      form.dataset.hasPending = 'true';
      // Enable Save All button (rendered disabled by server)
      var saveAllBtn = form.querySelector('.kx-form-btn-saveall');
      if (saveAllBtn) saveAllBtn.disabled = false;
    }
    // Switch to ViewMode (shows Edit + Save All + Close, hides Save + Cancel)
    kxForm.setMode(viewName, 'view');
    // Re-enable save button for next edit cycle
    if (form) {
      var saveBtn = form.querySelector('.kx-form-btn-save');
      if (saveBtn) saveBtn.disabled = false;
    }
    // AfterConfirm rules may have changed the in-memory details
    kxForm.reloadLoadedDetails(viewName);
  },

  /**
   * Reloads every detail panel of the master form that has already been
   * loaded (tabs, bottom panels, an open popup), from the session store.
   * Panels never opened are left alone: they load lazily, already up to date.
   * @param {string} viewName - Master view name
   */
  reloadLoadedDetails: function(viewName) {
    var form = document.getElementById('kx-form-' + viewName);
    var keyInput = form ? form.querySelector('input[name="_key"]') : null;
    var masterKey = keyInput ? keyInput.value : '';
    var prefix = 'kx-detail-' + viewName + '-';
    document.querySelectorAll('[id^="' + prefix + '"]').forEach(function(panel) {
      var suffix = panel.id.substring(prefix.length);
      // Only "<prefix><index>": a longer id belongs to another view or element
      if (!/^\d+$/.test(suffix) || !panel.children.length) return;
      kxForm.loadDetailTab(viewName, parseInt(suffix, 10), masterKey);
    });
  },

  /**
   * Saves the record, then asks the server to insert a copy of it.
   * After a successful save the server returns onCloneSuccess instead of
   * onSaveSuccess.
   */
  saveAndClone: function(viewName, op) {
    kxForm.save(viewName, op, { clone: true });
  },

  /**
   * Saves the master record plus all pending detail changes in one transaction.
   */
  saveAll: function(viewName, op) {
    kxForm.save(viewName, op, { saveAll: true });
  },

  /**
   * Called by server after save with _clone flag.
   * The copy has already been inserted server-side: refreshes the grid and
   * rebinds the open form to the copy (edit mode, new key), keeping the values.
   * newKey is the copy's key as "name=value&..." (URL-encoded values).
   */
  onCloneSuccess: function(viewName, newKey) {
    // Hosted beside the grid: the form stays on the copy, the panel is left alone
    if (kxForm._hostedForm(viewName)) {
      kxDataPanel._skipSync[viewName] = true;
      kxDataPanel._currentKey[viewName] = newKey || '';
    }
    // Refresh underlying grid/calendar
    if (typeof kxCalendar !== 'undefined' && kxCalendar._instances[viewName]) {
      kxCalendar.refresh(viewName);
    } else {
      kxGrid.refreshData(viewName);
    }
    var form = document.getElementById('kx-form-' + viewName);
    if (form) {
      // The copy is persisted: stay in edit mode on it, so a further Save
      // updates the copy instead of inserting yet another record.
      var opInput = form.querySelector('input[name="_op"]');
      if (opInput) opInput.value = 'edit';
      var keyInput = form.querySelector('input[name="_key"]');
      if (keyInput) keyInput.value = newKey || '';
      // Show the copy's own key in any visible key editor
      if (newKey) {
        newKey.split('&').forEach(function(pair) {
          var eq = pair.indexOf('=');
          if (eq < 0) return;
          var n = decodeURIComponent(pair.substring(0, eq));
          var v = decodeURIComponent(pair.substring(eq + 1));
          var inp = form.querySelector('[name="' + n + '"][data-iskey="true"]');
          if (inp) inp.value = v;
        });
      }
      // Re-enable save button
      var saveBtn = form.querySelector('.kx-form-btn-save');
      if (saveBtn) saveBtn.disabled = false;
      // Focus first editable field
      var first = form.querySelector('input:not([type="hidden"]):not([disabled]), select:not([disabled]), textarea:not([disabled])');
      if (first) first.focus();
    }
  },

  /**
   * Called by server after save with _keepopen flag.
   * Refreshes grid, clears ALL form fields, resets to add mode for next entry.
   */
  onSaveKeepOpen: function(viewName) {
    // Hosted beside the grid: the cleared add form stays, the panel is left alone
    if (kxForm._hostedForm(viewName)) kxDataPanel._skipSync[viewName] = true;
    // Refresh underlying grid/calendar
    if (typeof kxCalendar !== 'undefined' && kxCalendar._instances[viewName]) {
      kxCalendar.refresh(viewName);
    } else {
      kxGrid.refreshData(viewName);
    }
    var form = document.getElementById('kx-form-' + viewName);
    if (form) {
      var opInput = form.querySelector('input[name="_op"]');
      if (opInput) opInput.value = 'add';
      var keyInput = form.querySelector('input[name="_key"]');
      if (keyInput) keyInput.value = '';
      // Clear all visible form inputs
      form.querySelectorAll('input:not([type="hidden"]), select, textarea').forEach(function(inp) {
        if (inp.type === 'checkbox') inp.checked = false;
        else inp.value = '';
      });
      // Date/time fields keep their value in a hidden input (kxdate.js).
      if (window.kxDate) kxDate.clearWithin(form);
      // Clear bottom detail panels (new master record has no details yet)
      form.querySelectorAll('.kx-detail-bottom-panel').forEach(function(p) {
        p.innerHTML = '';
      });
      // Re-enable save button
      var saveBtn = form.querySelector('.kx-form-btn-save');
      if (saveBtn) saveBtn.disabled = false;
      // Focus first editable field
      var first = form.querySelector('input:not([type="hidden"]):not([disabled]), select:not([disabled]), textarea:not([disabled])');
      if (first) first.focus();
    }
  },

  /**
   * Saves a detail form to the in-memory session store (not to DB).
   * Posts to kx/view/{masterView}/detail/{detailIndex}/save.
   */
  saveDetail: function(detailView, masterView, detailIndex, op) {
    var form = document.getElementById('kx-form-' + detailView);
    if (!form) return;

    // Refuse if an unresolved notify validation error is pending — the user
    // must change a field (triggering a fresh notify) to clear it.
    if (form.dataset.notifyError) {
      kxGrid.showConfirm('Error', kxEscHtml(form.dataset.notifyError), 'OK', '', null);
      return;
    }

    // Browser validation for required fields (multi-page aware)
    var saveBtn = kxForm._prepareSave(form, detailView);
    if (saveBtn === false) return;

    var body = new URLSearchParams();
    form.querySelectorAll('input, select, textarea').forEach(function(inp) {
      if (!inp.name) return;
      if (inp.type === 'file') return;
      if (inp.type === 'checkbox') {
        body.append(inp.name, inp.checked ? 'true' : 'false');
      } else {
        body.append(inp.name, inp.value);
      }
    });
    body.append('_detailView', detailView);
    var ctx = kxForm._detailContext[detailView];
    if (ctx && ctx.masterKey) body.append('_masterKey', ctx.masterKey);

    var loadingEl = document.getElementById('kx-loading');
    if (loadingEl) loadingEl.classList.add('kx-busy');

    kxFetchWithTimeout('kx/view/' + masterView + '/detail/' + detailIndex + '/save', {
      method: 'POST',
      body: body,
      headers: { 'Content-Type': 'application/x-www-form-urlencoded', 'X-KittoX': 'true' }
    })
    .then(function(r) { return r.text(); })
    .then(function(html) {
      if (kxAcceptResponse(html, 'detail')) {
        var div = document.createElement('div');
        div.innerHTML = html;
        div.querySelectorAll('script').forEach(function(script) {
          var s = document.createElement('script');
          s.textContent = script.textContent;
          document.head.appendChild(s);
          document.head.removeChild(s);
        });
        while (div.firstElementChild) {
          if (div.firstElementChild.tagName !== 'SCRIPT')
            document.body.appendChild(div.firstElementChild);
          else
            div.removeChild(div.firstElementChild);
        }
      }
    })
    .catch(function(err) {
      kxReportRequestError(err);
    })
    .finally(function() {
      if (loadingEl) loadingEl.classList.remove('kx-busy');
      if (saveBtn) saveBtn.disabled = false;
    });
  },

  /**
   * Called by server after successful detail save (in-memory, not DB).
   * Closes detail form modal and reloads detail tab from session store.
   */
  onDetailSaveSuccess: function(detailView, masterView, detailIndex, masterKey) {
    kxForm.destroyHtmlEditors(detailView);
    var overlay = document.getElementById('kx-form-overlay-' + detailView);
    if (overlay) overlay.remove();
    // Reload detail tab from session store
    kxForm.loadDetailTab(masterView, detailIndex, masterKey);
    delete kxForm._detailContext[detailView];
    // Enable Save All on the master form (detail changes are now pending)
    var masterForm = document.getElementById('kx-form-' + masterView);
    if (masterForm) {
      var saveAllBtn = masterForm.querySelector('.kx-form-btn-saveall');
      if (saveAllBtn) saveAllBtn.disabled = false;
    }
  },

  /**
   * Switches a view-mode form to edit mode.
   * Closes the current view overlay and reopens the form in edit mode with the same key.
   */
  /**
   * Switches form between ViewMode and EditMode client-side.
   * Toggles button visibility (kx-btn-viewmode / kx-btn-editmode),
   * enables/disables form fields, updates data-mode attribute.
   */
  setMode: function(viewName, mode) {
    var form = document.getElementById('kx-form-' + viewName);
    if (!form) return;
    var isEdit = (mode === 'edit');

    // Toggle button groups
    form.querySelectorAll('.kx-btn-viewmode').forEach(function(b) {
      b.style.display = isEdit ? 'none' : '';
    });
    form.querySelectorAll('.kx-btn-editmode').forEach(function(b) {
      b.style.display = isEdit ? '' : 'none';
    });
    // Save All (kx-btn-pending): visible only in ViewMode when pending changes exist
    form.querySelectorAll('.kx-btn-pending').forEach(function(b) {
      b.style.display = (!isEdit && form.dataset.hasPending === 'true') ? '' : 'none';
    });

    // When entering edit from view, notify server to apply edit-record rules
    if (isEdit && form.dataset.mode === 'view') {
      fetch('kx/view/' + viewName + '/enter-edit', {
        method: 'POST',
        headers: { 'X-KittoX': 'true' }
      }).catch(function() {});
    }

    // Toggle field disabled state
    form.querySelectorAll('input:not([type=hidden]),select,textarea').forEach(function(inp) {
      // Don't touch fields that were originally readonly (FK fields, etc.)
      if (!inp.dataset.origReadonly) {
        inp.dataset.origReadonly = inp.readOnly ? 'true' : 'false';
      }
      if (inp.dataset.origReadonly === 'true') return;
      // Read-only by design (IsReadOnly, CanUpdate/CanInsert, MODIFY denied):
      // the server renders it disabled and marks the field kx-form-locked; it
      // stays so in edit mode too.
      if (inp.closest('.kx-form-locked')) return;
      inp.disabled = !isEdit;
    });

    // Update mode attribute
    form.dataset.mode = mode;
  },

  /**
   * Cancel in EditMode. For detail forms with pending changes,
   * goes back to ViewMode. Otherwise closes the form.
   */
  cancelEdit: function(viewName) {
    var form = document.getElementById('kx-form-' + viewName);
    if (!form) { kxForm.cancel(viewName); return; }
    // Hosted beside the grid: reload the current record, discarding the edits
    if (kxForm._hostedForm(viewName)) {
      kxDataPanel.recordChanged(viewName, kxGrid.getSelectedKey(viewName), true);
      return;
    }

    var hasDetails = form.dataset.hasDetails === 'true';
    var hasPending = form.dataset.hasPending === 'true';

    if (hasDetails && hasPending) {
      // Detail form with pending changes: go back to ViewMode
      kxForm.setMode(viewName, 'view');
    } else {
      // Simple form or no pending changes: close form
      kxForm.cancel(viewName);
    }
  },

  switchToEdit: function(viewName) {
    // Legacy: reopens form in edit mode via server round-trip.
    // Used by simple forms without detail tables.
    var form = document.getElementById('kx-form-' + viewName);
    var key = form ? form.querySelector('input[name="_key"]').value : '';
    var overlay = document.getElementById('kx-form-overlay-' + viewName)
      || document.getElementById('kx-' + viewName);
    if (overlay) overlay.remove();
    kxGrid.openForm(viewName, 'edit', key);
  },

  /**
   * Deletes the current record from a view-mode form and closes the dialog.
   * Uses the same delete endpoint as the grid, then refreshes the grid.
   */
  deleteAndClose: function(viewName, title, confirmMsg, yesLabel, noLabel) {
    var form = document.getElementById('kx-form-' + viewName);
    var key = form ? form.querySelector('input[name="_key"]').value : '';
    if (!key) return;
    kxGrid.showConfirm(title, confirmMsg, yesLabel, noLabel, function() {
      kxDataPanel.requestRefresh(viewName);
      var values = kxGrid.collectValues(viewName, { key: key, start: '0' });
      htmx.ajax('POST', 'kx/view/' + viewName + '/delete', {
        target: '#kx-list-body-' + viewName,
        swap: 'innerHTML',
        values: values,
        headers: { 'X-KittoX': 'true' }
      });
      // Hosted beside the grid: the grid swap re-aligns the panel (first row)
      if (kxForm._hostedForm(viewName)) kxDataPanel._forceRecord[viewName] = true;
      else kxForm.cancel(viewName);
    });
  },

  /**
   * Opens a lookup for IsLarge reference fields.
   * If the hidden input has data-lookup-view, fetches the referenced model's
   * List view as a modal dialog. Otherwise falls back to in-memory popup.
   * @param {string} viewName - View name
   * @param {string} fieldName - Reference field aliased name (e.g. "EMPLOYEE")
   */
  openLookup: function(viewName, fieldName) {
    var keyInput = document.getElementById('kx-field-' + viewName + '-' + fieldName + '-key');
    if (!keyInput) return;
    var lookupView = keyInput.dataset.lookupView;
    if (!lookupView) {
      // Fallback: use old in-memory popup (for models without IsLookup view)
      kxForm._openLookupPopup(viewName, fieldName, keyInput);
      return;
    }
    var url = 'kx/view/' + lookupView + '/lookup?mode=lookup&cv=' +
      encodeURIComponent(viewName) + '&cf=' + encodeURIComponent(fieldName);
    var loadingEl = document.getElementById('kx-loading');
    if (loadingEl) loadingEl.classList.add('kx-busy');
    kxFetchWithTimeout(url, { headers: { 'X-KittoX': 'true' } })
      .then(function(r) { if (!r.ok) { kxReportRequestError(r); return null; } return r.text(); })
      .then(function(html) {
        if (html === null) return;
        if (!kxAcceptResponse(html, 'lookup')) return;
        var div = document.createElement('div');
        div.innerHTML = html;
        var overlay = div.firstElementChild;
        if (overlay) {
          document.body.appendChild(overlay);
          // Add double-click handler for quick selection
          var alias = 'lkp_' + lookupView;
          var tbody = document.getElementById('kx-list-body-' + alias);
          if (tbody) {
            tbody.addEventListener('dblclick', function(e) {
              var row = e.target.closest('tr[data-key]');
              if (row) {
                kxGrid.select(row, alias);
                kxForm.onLookupSelect(alias);
              }
            });
          }
          // Process any inline HTMX
          htmx.process(overlay);
        }
      })
      .catch(function(err) {
        kxReportRequestError(err);
      })
      .finally(function() {
        if (loadingEl) loadingEl.classList.remove('kx-busy');
      });
  },

  /**
   * Fallback in-memory lookup popup for IsLarge fields without a dedicated
   * IsLookup view. Reads options from data-options JSON attribute.
   */
  _openLookupPopup: function(viewName, fieldName, keyInput) {
    var options;
    try {
      options = JSON.parse(keyInput.dataset.options || '[]');
    } catch(e) {
      options = [];
    }

    var displayInput = document.getElementById('kx-field-' + viewName + '-' + fieldName + '-display');

    // Build searchable popup overlay
    var overlay = document.createElement('div');
    overlay.className = 'kx-dialog-overlay';

    var popup = document.createElement('div');
    popup.className = 'kx-dialog';
    popup.style.width = '380px';
    popup.style.maxHeight = '460px';

    // Header
    popup.innerHTML =
      '<div class="kx-dialog-header">' +
        '<span class="kx-dialog-title">Search</span>' +
        '<button class="kx-dialog-close-btn">' + KX_CLOSE_ICON + '</button>' +
      '</div>';
    popup.querySelector('.kx-dialog-close-btn').addEventListener('click', function() {
      overlay.remove();
    });

    // Body with search + list
    var body = document.createElement('div');
    body.className = 'kx-dialog-body';
    body.style.overflow = 'auto';
    body.style.padding = '0';

    var searchInput = document.createElement('input');
    searchInput.type = 'text';
    searchInput.className = 'kx-form-input';
    searchInput.placeholder = 'Search...';
    searchInput.style.cssText = 'width:100%;border-radius:0;border-left:none;border-right:none;';
    body.appendChild(searchInput);

    var list = document.createElement('div');
    list.style.cssText = 'overflow:auto;flex:1;max-height:320px;';

    function renderOptions(filter) {
      list.innerHTML = '';
      var lowerFilter = (filter || '').toLowerCase();
      options.forEach(function(opt) {
        if (lowerFilter && opt.c.toLowerCase().indexOf(lowerFilter) === -1) return;
        var item = document.createElement('div');
        item.style.cssText = 'padding:6px 12px;cursor:pointer;';
        item.textContent = opt.c;
        item.dataset.key = opt.k;
        if (opt.k === keyInput.value) {
          item.style.fontWeight = '600';
          item.style.background = 'var(--kx-accent-bg)';
        }
        item.addEventListener('click', function() {
          keyInput.value = opt.k;
          if (displayInput) displayInput.value = opt.c;
          overlay.remove();
          // Trigger the server-side field-change cascade (AfterFieldChange
          // rules + AutoAddFields fan-out), matching what the <select>
          // onchange and the dedicated-lookup onLookupSelect paths do.
          if (window.kxForm && typeof kxForm.notifyFieldChange === 'function')
            kxForm.notifyFieldChange(viewName, fieldName);
        });
        item.addEventListener('mouseenter', function() {
          item.style.background = 'var(--kx-accent-bg)';
        });
        item.addEventListener('mouseleave', function() {
          if (opt.k !== keyInput.value)
            item.style.background = '';
        });
        list.appendChild(item);
      });
    }

    renderOptions('');
    searchInput.addEventListener('input', function() {
      renderOptions(searchInput.value);
    });

    body.appendChild(list);
    popup.appendChild(body);
    overlay.appendChild(popup);

    // Close on overlay click: require BOTH mousedown and mouseup on the overlay,
    // otherwise a drag-resize from the popup's corner (mousedown inside popup,
    // mouseup outside) would be interpreted as a click-outside and close it.
    var downOnOverlay = false;
    overlay.addEventListener('mousedown', function(e) {
      downOnOverlay = (e.target === overlay);
    });
    overlay.addEventListener('mouseup', function(e) {
      if (downOnOverlay && e.target === overlay) overlay.remove();
      downOnOverlay = false;
    });

    // Close on Escape key
    searchInput.addEventListener('keydown', function(e) {
      if (e.key === 'Escape') overlay.remove();
    });

    document.body.appendChild(overlay);
    searchInput.focus();
  },

  /**
   * Called when user clicks Select in a lookup dialog or double-clicks a row.
   * Reads the selected key and caption, sets them on the calling form field,
   * and closes the lookup dialog.
   * @param {string} lookupAlias - The aliased view name (e.g. "lkp_Employees")
   */
  onLookupSelect: function(lookupAlias) {
    var keyInput = document.getElementById('kx-selected-key-' + lookupAlias);
    var cvInput = document.getElementById('kx-lookup-cv-' + lookupAlias);
    var cfInput = document.getElementById('kx-lookup-cf-' + lookupAlias);
    if (!keyInput || !cvInput || !cfInput) return;

    var selectedKey = keyInput.value;
    if (!selectedKey) return;

    var callbackView = cvInput.value;
    var callbackField = cfInput.value;

    // Extract the FK value from the key string (e.g. "EMPLOYEE_ID=abc123").
    // A multi-field key ("CLASS=X&ID=Y") is joined with the composite field
    // separator (Config MultiFieldSeparator, default "~"): "X~Y".
    var fkValues = [];
    selectedKey.split('&').forEach(function(part) {
      var eq = part.indexOf('=');
      if (eq >= 0) fkValues.push(decodeURIComponent(part.substring(eq + 1)));
    });
    var fkValue = fkValues.join('~');

    // Read caption from the selected row's data-caption attribute
    var selectedRow = document.querySelector(
      '#kx-list-body-' + lookupAlias + ' .kx-row-selected');
    var caption = selectedRow ? (selectedRow.dataset.caption || '') : '';

    // Set values on the calling form's fields
    var formKeyInput = document.getElementById(
      'kx-field-' + callbackView + '-' + callbackField + '-key');
    var formDisplayInput = document.getElementById(
      'kx-field-' + callbackView + '-' + callbackField + '-display');
    if (formKeyInput) formKeyInput.value = fkValue;
    if (formDisplayInput) formDisplayInput.value = caption;

    // AutoAddFields: fan-out values from the referenced model record into
    // the calling form's derived fields (id pattern: kx-field-{cv}-{alias}).
    var autoAddRaw = selectedRow ? selectedRow.dataset.autoadd : '';
    if (autoAddRaw) {
      try {
        var autoAddData = JSON.parse(autoAddRaw);
        Object.keys(autoAddData).forEach(function(alias) {
          var v = autoAddData[alias];
          var el = document.getElementById('kx-field-' + callbackView + '-' + alias);
          if (!el) return;
          if (el.type === 'checkbox') {
            el.checked = !!v;
          } else if (window.kxDate) {
            // Updates the visible input of a date/time field too.
            kxDate.setValue(el, v);
          } else {
            el.value = (v === null || v === undefined) ? '' : v;
          }
          el.dispatchEvent(new Event('input', { bubbles: true }));
          el.dispatchEvent(new Event('change', { bubbles: true }));
        });
      } catch(e) {
        // Invalid JSON in data-autoadd: ignore silently
      }
    }

    // Close the lookup dialog
    kxForm.closeLookup(lookupAlias);

    // Trigger server-side cascade (FieldChanged → derived fields + rules):
    // covers cases like Iscrizione → Nominativo selection that populates
    // Cognome/Nome/CodiceFiscale via AfterFieldChange rules.
    kxForm.notifyFieldChange(callbackView, callbackField);
  },

  /**
   * Closes a lookup dialog by removing its overlay element.
   * @param {string} lookupAlias - The aliased view name (e.g. "lkp_Employees")
   */
  closeLookup: function(lookupAlias) {
    var overlay = document.getElementById('kx-' + lookupAlias);
    if (overlay) overlay.remove();
  },

  /**
   * Returns true if a date/time/datetime-local input holds a value the server
   * can parse: empty (the user cleared the field) or a complete value with a
   * year of at least 1000 (4 effective digits). Browsers — especially Firefox —
   * fire 'change' while the user is still typing a date segment, producing
   * values like '0002-07-01' that yield TDateTime out of range when sent to the
   * server, triggering spurious rule errors. Mirrors the filter-grid guard in
   * Kitto.Html.List.pas (hx-trigger="change[...]").
   */
  _isCompleteDateTimeInput: function(el) {
    if (!el || !el.type) return true;
    var v = el.value;
    if (v === '' || v == null) return true;
    // Date and time fields (kxdate.js) hold yyyy-mm-dd / hh:nn in the input
    // with the name, whatever the format shown to the user.
    if (el.type === 'date' || (el.classList && el.classList.contains('kx-input-date')))
      return /^[1-9]\d{3}-\d{2}-\d{2}$/.test(v);
    if (el.type === 'time' || (el.classList && el.classList.contains('kx-input-time')))
      return /^\d{2}:\d{2}/.test(v);
    if (el.type === 'datetime-local')
      return /^[1-9]\d{3}-\d{2}-\d{2}T\d{2}:\d{2}/.test(v);
    return true;
  },

  /**
   * Posts the current form to /kx/view/{view}/notify/{field}; the server applies
   * values, runs FieldChanged + AfterFieldChange rules, and returns JSON of the
   * fields whose value changed as a side effect. We then apply those values to
   * the form inputs by id.
   * @param {string} viewName - Calling form's view name
   * @param {string} fieldName - The field that triggered the notification
   *   (matches the AliasedName used in the input id)
   * @param {HTMLElement} [triggerEl] - The input that fired the change event
   *   (optional). When passed, partial date/time/datetime-local values are
   *   filtered out so the server never sees out-of-range TDateTime values.
   */
  notifyFieldChange: function(viewName, fieldName, triggerEl) {
    var form = document.getElementById('kx-form-' + viewName);
    if (!form) return;
    // Skip the whole cycle if the input that fired the event holds a partial
    // date/time value: the user is still typing.
    if (triggerEl && !kxForm._isCompleteDateTimeInput(triggerEl)) return;
    var body = new URLSearchParams();
    form.querySelectorAll('input, select, textarea').forEach(function(inp) {
      if (!inp.name) return;
      if (inp.type === 'file') return;
      // Omit any other date/time/datetime-local input that holds a partial
      // value: the server will preserve the record's current value instead of
      // assigning an out-of-range TDateTime that would trip validation rules.
      if (!kxForm._isCompleteDateTimeInput(inp)) return;
      if (inp.type === 'checkbox') body.append(inp.name, inp.checked ? 'true' : 'false');
      else body.append(inp.name, inp.value);
    });
    kxFetchWithTimeout('kx/view/' + viewName + '/notify/' +
        encodeURIComponent(fieldName), {
      method: 'POST',
      body: body,
      headers: {
        'Content-Type': 'application/x-www-form-urlencoded',
        'X-KittoX': 'true'
      }
    })
    .then(function(r) {
      if (!r.ok) { kxReportRequestError(r); return null; }
      return r.json();
    })
    .then(function(data) {
      if (!data) return;
      // Validation error from a rule (TKRuleImpl.RaiseError): show dialog,
      // skip the field-update fan-out. Mirrors Kitto1 ExtMessageBox.Alert.
      // Tag the form and disable save buttons so Conferma can refuse until
      // the user fixes it — a fresh notify cycle on any field clears the tag.
      if (typeof data._error === 'string') {
        form.dataset.notifyError = data._error;
        form.querySelectorAll('.kx-form-btn-save, .kx-form-btn-saveall').forEach(function(b) {
          b.disabled = true;
          b.title = data._error;
        });
        kxGrid.showConfirm('Error', kxEscHtml(data._error), 'OK', '', null);
        return;
      }
      delete form.dataset.notifyError;
      form.querySelectorAll('.kx-form-btn-save, .kx-form-btn-saveall').forEach(function(b) {
        b.disabled = false;
        b.title = '';
      });
      Object.keys(data).forEach(function(name) {
        var v = data[name];
        if (v && typeof v === 'object' && v._ref) {
          var keyEl = document.getElementById(
            'kx-field-' + viewName + '-' + name + '-key');
          var dispEl = document.getElementById(
            'kx-field-' + viewName + '-' + name + '-display');
          if (keyEl) keyEl.value = (v.key === null || v.key === undefined) ? '' : v.key;
          if (dispEl) dispEl.value = (v.display === null || v.display === undefined) ? '' : v.display;
        } else {
          var el = document.getElementById('kx-field-' + viewName + '-' + name);
          if (!el) return;
          if (el.type === 'checkbox') {
            el.checked = !!v;
          } else if (window.kxDate) {
            // Updates the visible input of a date/time field too.
            kxDate.setValue(el, v);
          } else {
            el.value = (v === null || v === undefined) ? '' : v;
          }
          el.dispatchEvent(new Event('input', { bubbles: true }));
        }
      });
    })
    .catch(function() {
      // Notify is a UX enhancement; silently ignore network/server errors
    });
  },

  /**
   * Switches between unified tabs (form pages + detail tabs).
   * @param {string} viewName - View name (used to scope DOM queries)
   * @param {number} tabIndex - Zero-based tab index to activate
   * @param {number} fieldPageCount - Number of form field pages (detail tabs start after this)
   */
  switchTab: function(viewName, tabIndex, fieldPageCount) {
    var form = document.getElementById('kx-form-' + viewName);
    if (!form) return;
    // Lock the form body size so the dialog doesn't shrink when hiding pages
    var body = form.querySelector('.kx-form-body');
    if (body) {
      body.style.minWidth = body.offsetWidth + 'px';
      body.style.minHeight = body.offsetHeight + 'px';
    }
    // Switch active tab button; scroll it into view when the strip overflows
    var tabs = form.querySelectorAll('.kx-form-tab');
    tabs.forEach(function(t, i) {
      t.classList.toggle('kx-form-tab-active', i === tabIndex);
    });
    if (window.kxTabs) {
      var strip = document.getElementById('kx-form-tabs-' + viewName);
      if (strip) {
        kxTabs.updateStripOverflow(strip);
        kxTabs.scrollButtonIntoView(strip, tabs[tabIndex]);
      }
    }
    // Hide all pages
    form.querySelectorAll('.kx-form-page').forEach(function(p) { p.style.display = 'none'; });
    if (tabIndex < fieldPageCount) {
      // Form field page
      var page = document.getElementById('kx-form-page-' + viewName + '-' + tabIndex);
      if (page) page.style.display = '';
    } else {
      // Detail page — lazy load if empty
      var detailIdx = tabIndex - fieldPageCount;
      var panel = document.getElementById('kx-detail-' + viewName + '-' + detailIdx);
      if (panel) {
        panel.style.display = '';
        if (!panel.children.length) {
          var keyInput = form.querySelector('input[name="_key"]');
          kxForm.loadDetailTab(viewName, detailIdx, keyInput ? keyInput.value : '');
        } else {
          kxGrid.syncCellTitles(panel);
        }
      }
    }
  },

  /**
   * Backward-compatible alias: switches form field pages only.
   * Used by save validation to show the page containing an invalid field.
   * @param {string} viewName - View name
   * @param {number} pageIndex - Zero-based form page index
   */
  switchPage: function(viewName, pageIndex) {
    var form = document.getElementById('kx-form-' + viewName);
    if (!form) return;
    var n = form.querySelectorAll('.kx-form-page:not(.kx-detail-page)').length;
    kxForm.switchTab(viewName, pageIndex, n);
  },

  /**
   * Loads detail tab content via AJAX (lazy loading).
   * Fetches the detail grid HTML from the server and injects it into the tab panel.
   * @param {string} viewName - Master view name
   * @param {number} tabIndex - Zero-based detail table index
   * @param {string} masterKey - URL-encoded master record key string
   */
  loadDetailTab: function(viewName, tabIndex, masterKey) {
    var panelId = 'kx-detail-' + viewName + '-' + tabIndex;
    var panel = document.getElementById(panelId);
    if (!panel) return;
    // Mark as loading
    panel.innerHTML = '<div style="padding:16px;color:var(--kx-text-muted)">Loading...</div>';
    kxFetchWithTimeout('kx/view/' + viewName + '/detail/' + tabIndex + '/data?key=' + encodeURIComponent(masterKey),
        { headers: { 'X-KittoX': 'true' } })
      .then(function(r) { if (!r.ok) { kxReportRequestError(r); return null; } return r.text(); })
      .then(function(html) {
        if (html === null) { panel.innerHTML = ''; return; }
        // Never the engine's fallback body ("200 OK") into the tab.
        if (!kxAcceptResponse(html, 'detail')) { panel.innerHTML = ''; return; }
        panel.innerHTML = html;
        // Process any HTMX directives in the loaded content
        if (typeof htmx !== 'undefined') htmx.process(panel);
        // Loaded via fetch, not an HTMX swap: htmx:afterSwap does not fire,
        // so sync the truncated-cell tooltips here. A hidden panel measures
        // zero width: the tab switch re-syncs it when it becomes visible.
        kxGrid.syncCellTitles(panel);
        // Execute inline scripts
        panel.querySelectorAll('script').forEach(function(script) {
          var s = document.createElement('script');
          s.textContent = script.textContent;
          document.head.appendChild(s);
          document.head.removeChild(s);
        });
      })
      .catch(function(err) {
        panel.innerHTML = '<div style="padding:16px;color:var(--kx-error)">Error loading detail: ' + err.message + '</div>';
      });
  },

  /**
   * Opens a detail grid in a popup dialog (Style: Popup).
   * Creates a modal overlay with the detail grid content loaded via AJAX.
   * @param {string} viewName - Master view name
   * @param {number} detailIndex - Zero-based detail table index
   * @param {string} title - Dialog title (detail display label)
   * @param {number} height - Panel height in pixels
   */
  openDetailPopup: function(viewName, detailIndex, title, height) {
    var form = document.getElementById('kx-form-' + viewName);
    if (!form) return;
    var keyInput = form.querySelector('input[name="_key"]');
    var masterKey = keyInput ? keyInput.value : '';

    // Remove existing popup if any
    var existingPopup = document.getElementById('kx-detail-popup-' + viewName + '-' + detailIndex);
    if (existingPopup) existingPopup.remove();

    // Create dialog overlay
    var overlay = document.createElement('div');
    overlay.id = 'kx-detail-popup-' + viewName + '-' + detailIndex;
    overlay.className = 'kx-dialog-overlay';
    overlay.innerHTML =
      '<div class="kx-dialog" style="width:700px;height:' + (height + 80) + 'px">' +
        '<div class="kx-dialog-header">' +
          '<span class="kx-dialog-title">' + title + '</span>' +
          '<button class="kx-dialog-close-btn" onclick="this.closest(\'.kx-dialog-overlay\').remove();">\u00D7</button>' +
        '</div>' +
        '<div class="kx-dialog-body" style="overflow:auto;padding:0;">' +
          '<div id="kx-detail-' + viewName + '-' + detailIndex + '" ' +
            'style="height:100%;">' +
            '<div style="padding:16px;color:var(--kx-text-muted)">Loading...</div>' +
          '</div>' +
        '</div>' +
      '</div>';
    document.body.appendChild(overlay);

    // Load detail content (dragging is handled automatically by event delegation)
    kxForm.loadDetailTab(viewName, detailIndex, masterKey);
  },

  /**
   * Switches between bottom detail panels (Style: Bottom with multiple details).
   * @param {string} viewName - Master view name
   * @param {number} detailIndex - Zero-based detail index to show
   */
  switchBottomDetail: function(viewName, detailIndex) {
    var form = document.getElementById('kx-form-' + viewName);
    if (!form) return;
    var container = form.querySelector('.kx-detail-bottom-container');
    if (!container) return;
    // Switch active tab
    container.querySelectorAll('.kx-detail-bottom-tabs .kx-form-tab').forEach(function(t, i) {
      t.classList.toggle('kx-form-tab-active', i === detailIndex);
    });
    // Show/hide panels
    container.querySelectorAll('.kx-detail-bottom-panel').forEach(function(p, i) {
      p.style.display = (i === detailIndex) ? '' : 'none';
    });
    // Lazy load if empty
    var panel = document.getElementById('kx-detail-' + viewName + '-' + detailIndex);
    if (panel && !panel.children.length) {
      var keyInput = form.querySelector('input[name="_key"]');
      kxForm.loadDetailTab(viewName, detailIndex, keyInput ? keyInput.value : '');
    } else if (panel) {
      kxGrid.syncCellTitles(panel);
    }
  },

  /**
   * Refreshes all loaded bottom detail panels (after master save).
   * @param {string} viewName - Master view name
   */
  refreshBottomDetails: function(viewName) {
    var form = document.getElementById('kx-form-' + viewName);
    if (!form) return;
    var panels = form.querySelectorAll('.kx-detail-bottom-panel');
    if (!panels.length) return;
    var keyInput = form.querySelector('input[name="_key"]');
    var masterKey = keyInput ? keyInput.value : '';
    panels.forEach(function(panel, i) {
      // Only refresh panels that have been loaded (have content)
      if (panel.children.length) {
        kxForm.loadDetailTab(viewName, i, masterKey);
      }
    });
  },

  /**
   * Context map: tracks which detail grid context a form was opened from.
   * Used by onSaveSuccess to reload the correct detail tab after saving.
   */
  _detailContext: {},

  /**
   * Opens a form from a detail grid context.
   * Registers detail context for post-save refresh, then opens the form.
   * @param {string} detailView - Real detail view name (e.g. "Phases")
   * @param {string} op - Operation: add, edit, view, dup
   * @param {string} aliasView - Detail grid alias (e.g. "dtl_Projects_0")
   * @param {number} tabIndex - Detail tab index
   * @param {string} masterView - Master view name (e.g. "Projects")
   * @param {string} masterKey - URL-encoded master record key
   * @param {string} fkField - FK field name in detail model (for add pre-fill)
   */
  openDetailForm: function(detailView, op, aliasView, tabIndex, masterView, masterKey, fkField) {
    // Register context for post-save refresh (all styles use session store)
    kxForm._detailContext[detailView] = {
      masterView: masterView,
      tabIndex: tabIndex,
      masterKey: masterKey
    };
    // Build FK extra params: fkField always (read-only in form), masterKey for add (pre-fill)
    var extra = '';
    if (fkField) {
      extra = 'fkField=' + encodeURIComponent(fkField);
      if (op === 'add' && masterKey) {
        extra += '&masterKey=' + encodeURIComponent(masterKey);
      }
    }
    // masterView lets the server wire the detail form's store to the master
    // record in session, so {MasterRecord.*} macros in LookupFilter resolve.
    if (masterView) {
      extra += (extra ? '&' : '') + 'masterView=' + encodeURIComponent(masterView);
    }
    // detailIndex says WHICH of the master's detail stores the row belongs to.
    // Without it the server can only look for the record in the database, where
    // a row that has been confirmed but not saved is not.
    if (tabIndex !== undefined && tabIndex !== null && tabIndex !== '') {
      extra += (extra ? '&' : '') + 'detailIndex=' + encodeURIComponent(tabIndex);
    }
    // Get key from alias grid for edit/view/dup
    var key = '';
    if (op !== 'add') {
      key = kxGrid.getSelectedKey(aliasView);
      if (!key) return;
    }
    kxGrid.openForm(detailView, op, key, extra);
  },

  /**
   * Deletes a record from a detail grid, then reloads the detail tab.
   * @param {string} detailView - Real detail view name
   * @param {string} aliasView - Detail grid alias
   * @param {number} tabIndex - Detail tab index
   * @param {string} masterView - Master view name
   * @param {string} masterKey - Master record key
   * @param {string} confirmTitle - Confirmation dialog title
   * @param {string} confirmMsg - Confirmation message
   * @param {string} yesLabel - Yes button label
   * @param {string} noLabel - No button label
   */
  deleteDetailRecord: function(detailView, aliasView, tabIndex, masterView, masterKey,
    confirmTitle, confirmMsg, yesLabel, noLabel) {
    var key = kxGrid.getSelectedKey(aliasView);
    if (!key) return;
    // All detail styles use the session store
    var masterForm = document.getElementById('kx-form-' + masterView);
    kxGrid.showConfirm(confirmTitle, confirmMsg, yesLabel, noLabel, function() {
      var loadingEl = document.getElementById('kx-loading');
      if (loadingEl) loadingEl.classList.add('kx-busy');
      kxFetchWithTimeout('kx/view/' + masterView + '/detail/' + tabIndex + '/delete', {
        method: 'POST',
        body: new URLSearchParams({ key: key }),
        headers: { 'Content-Type': 'application/x-www-form-urlencoded', 'X-KittoX': 'true' }
      })
      .then(function(response) {
        // The response itself, not an Error made from its status: it may carry
        // the server's dialog (the form is no longer open on the server).
        if (!response.ok) { kxReportRequestError(response); return; }
        kxForm.loadDetailTab(masterView, tabIndex, masterKey);
        // Enable Save All on the master form
        if (masterForm) {
          var saveAllBtn = masterForm.querySelector('.kx-form-btn-saveall');
          if (saveAllBtn) saveAllBtn.disabled = false;
        }
      })
      .catch(function(err) {
        kxReportRequestError(err);
      })
      .finally(function() {
        if (loadingEl) loadingEl.classList.remove('kx-busy');
      });
    });
  },

  /**
   * Opens the file picker for an IsPicture blob field.
   * @param {string} viewName - View name
   * @param {string} fieldName - Blob field name
   */
  uploadPicture: function(viewName, fieldName) {
    document.getElementById('kx-pic-file-' + viewName + '-' + fieldName).click();
  },

  /**
   * Handles file selection for an IsPicture blob field.
   * Shows instant client-side preview via FileReader.
   * @param {string} viewName - View name
   * @param {string} fieldName - Blob field name
   */
  onPictureSelected: function(viewName, fieldName) {
    var fileInput = document.getElementById('kx-pic-file-' + viewName + '-' + fieldName);
    var file = fileInput.files[0];
    if (!file) return;
    var reader = new FileReader();
    reader.onload = function(e) {
      var img = document.getElementById('kx-pic-img-' + viewName + '-' + fieldName);
      img.src = e.target.result;
      img.style.display = '';
      // Reset clear flag
      document.getElementById('kx-pic-clear-' + viewName + '-' + fieldName).value = '';
      // Enable download/clear buttons
      var editor = document.getElementById('kx-pic-' + viewName + '-' + fieldName);
      editor.querySelectorAll('.kx-toolbar-btn').forEach(function(btn) { btn.disabled = false; });
    };
    reader.readAsDataURL(file);
  },

  /**
   * Clears the image preview and sets the clear flag for an IsPicture blob field.
   * @param {string} viewName - View name
   * @param {string} fieldName - Blob field name
   */
  clearPicture: function(viewName, fieldName) {
    var img = document.getElementById('kx-pic-img-' + viewName + '-' + fieldName);
    img.src = '';
    img.style.display = 'none';
    document.getElementById('kx-pic-clear-' + viewName + '-' + fieldName).value = '1';
    document.getElementById('kx-pic-file-' + viewName + '-' + fieldName).value = '';
  },

  /**
   * Downloads the blob image for an IsPicture field (opens in new tab).
   * @param {string} viewName - View name
   * @param {string} fieldName - Blob field name
   */
  downloadPicture: function(viewName, fieldName) {
    var form = document.getElementById('kx-form-' + viewName);
    if (!form) return;
    var keyInput = form.querySelector('input[name="_key"]');
    if (keyInput && keyInput.value) {
      window.open('kx/view/' + viewName + '/blob/' + fieldName +
        '?key=' + encodeURIComponent(keyInput.value) + '&download=1');
    }
  },

  /**
   * Opens a full-size preview popup for an IsPicture blob field.
   * The image URL is read directly from the inline thumbnail element (DataURL or server URL),
   * so it works both for newly selected images and for saved records.
   * @param {string} viewName - View name
   * @param {string} fieldName - Blob field name
   * @param {string} title - Dialog title (field display label)
   */
  previewPicture: function(viewName, fieldName, title) {
    var img = document.getElementById('kx-pic-img-' + viewName + '-' + fieldName);
    if (!img || !img.src || img.style.display === 'none') return;
    var url = img.src;
    var vw = Math.max(document.documentElement.clientWidth, window.innerWidth || 0);
    var vh = Math.max(document.documentElement.clientHeight, window.innerHeight || 0);
    var pw = Math.round(Math.min(vw * 0.75, vw - 40));
    var ph = Math.round(Math.min(vh * 0.80, vh - 60));
    var overlay = document.createElement('div');
    overlay.className = 'kx-dialog-overlay';
    var dialog = document.createElement('div');
    dialog.className = 'kx-dialog';
    dialog.style.width = pw + 'px';
    dialog.style.height = ph + 'px';
    var header = document.createElement('div');
    header.className = 'kx-dialog-header';
    var dialogTitle = (title && title.length > 0) ? title : fieldName;
    var titleSpan = document.createElement('span');
    titleSpan.className = 'kx-dialog-title';
    titleSpan.appendChild(document.createTextNode(dialogTitle));
    var closeBtn = document.createElement('button');
    closeBtn.type = 'button';
    closeBtn.className = 'kx-dialog-close-btn';
    closeBtn.innerHTML = KX_CLOSE_ICON;
    closeBtn.addEventListener('click', function() { overlay.remove(); });
    header.appendChild(titleSpan);
    header.appendChild(closeBtn);
    var body = document.createElement('div');
    body.className = 'kx-dialog-body';
    body.style.cssText = 'align-items:center;justify-content:center;background:var(--kx-bg,#f5f5f5)';
    var previewImg = document.createElement('img');
    previewImg.src = url;
    previewImg.style.cssText = 'max-width:100%;max-height:100%;width:auto;height:auto;object-fit:contain;display:block;min-width:0;min-height:0';
    body.appendChild(previewImg);
    dialog.appendChild(header);
    dialog.appendChild(body);
    overlay.appendChild(dialog);
    document.body.appendChild(overlay);
    overlay.addEventListener('click', function(e) { if (e.target === overlay) overlay.remove(); });
  },

  /**
   * Opens the file picker for a FileReference / non-picture blob field.
   * @param {string} viewName - View name
   * @param {string} fieldName - Field name
   */
  uploadFile: function(viewName, fieldName) {
    document.getElementById('kx-file-input-' + viewName + '-' + fieldName).click();
  },

  /**
   * Handles file selection: immediately uploads to the server temp area via AJAX,
   * enabling preview/download before the form is saved.
   * @param {string} viewName - View name
   * @param {string} fieldName - Field name
   * @param {string} fileNameField - Companion field name (may be empty)
   */
  onFileSelected: function(viewName, fieldName, fileNameField) {
    var fileInput = document.getElementById('kx-file-input-' + viewName + '-' + fieldName);
    if (!fileInput || !fileInput.files[0]) return;
    var file = fileInput.files[0];
    var originalName = file.name;
    var nameDisplay = document.getElementById('kx-file-name-' + viewName + '-' + fieldName);
    // Show uploading indicator
    if (nameDisplay) nameDisplay.value = '\u2026'; // ellipsis
    // AJAX upload to temp endpoint
    var formData = new FormData();
    formData.append(fieldName, file);
    fetch('kx/view/' + viewName + '/upload/' + fieldName, { method: 'POST', body: formData })
      .then(function(r) { return r.json(); })
      .then(function(data) {
        if (!data.ok) {
          if (nameDisplay) nameDisplay.value = '';
          fileInput.value = '';
          // Refused by the server (too large, not an accepted type): say why.
          if (data.error) {
            var S = window.KX_STRINGS || {};
            kxGrid.showConfirm(S.errorTitle || 'Error', kxEscHtml(data.error), 'OK', '', null);
          }
          return;
        }
        // Store temp filename (sent back to server on form save)
        var tempField = document.getElementById('kx-file-temp-' + viewName + '-' + fieldName);
        if (tempField) tempField.value = data.temp;
        // Update display with original name
        if (nameDisplay) nameDisplay.value = originalName;
        // Update companion hidden field
        if (fileNameField) {
          var nameField = document.getElementById('kx-file-name-field-' + viewName + '-' + fieldName);
          if (nameField) nameField.value = originalName;
        }
        // Reset clear flag
        var clearFlag = document.getElementById('kx-file-clear-' + viewName + '-' + fieldName);
        if (clearFlag) clearFlag.value = '';
        // Enable all buttons
        var editor = document.getElementById('kx-file-' + viewName + '-' + fieldName);
        if (editor) {
          editor.querySelectorAll('.kx-file-buttons .kx-toolbar-btn').forEach(function(btn) {
            btn.disabled = false;
          });
        }
      })
      .catch(function() { if (nameDisplay) nameDisplay.value = ''; });
  },

  /**
   * Clears the file for a FileReference / non-picture blob field.
   * Resets temp field, sets the clear flag, disables action buttons.
   * @param {string} viewName - View name
   * @param {string} fieldName - Field name
   */
  clearFile: function(viewName, fieldName) {
    var nameDisplay = document.getElementById('kx-file-name-' + viewName + '-' + fieldName);
    if (nameDisplay) nameDisplay.value = '';
    var nameField = document.getElementById('kx-file-name-field-' + viewName + '-' + fieldName);
    if (nameField) nameField.value = '';
    var fileInput = document.getElementById('kx-file-input-' + viewName + '-' + fieldName);
    if (fileInput) fileInput.value = '';
    // Reset temp (abandons the pre-uploaded file; server cleans up by age)
    var tempField = document.getElementById('kx-file-temp-' + viewName + '-' + fieldName);
    if (tempField) tempField.value = '';
    var clearFlag = document.getElementById('kx-file-clear-' + viewName + '-' + fieldName);
    if (clearFlag) clearFlag.value = '1';
    // Disable Download/Clear/Preview; keep Upload enabled (kx-file-upload-btn class)
    var editor = document.getElementById('kx-file-' + viewName + '-' + fieldName);
    if (editor) {
      editor.querySelectorAll('.kx-file-buttons .kx-toolbar-btn:not(.kx-file-upload-btn)').forEach(function(btn) {
        btn.disabled = true;
      });
    }
  },

  /**
   * Downloads the file. Uses temp URL if an AJAX upload is pending, otherwise the DB record.
   * @param {string} viewName - View name
   * @param {string} fieldName - Field name
   */
  downloadFile: function(viewName, fieldName) {
    // Prefer temp file (AJAX-uploaded, not yet saved)
    var tempField = document.getElementById('kx-file-temp-' + viewName + '-' + fieldName);
    if (tempField && tempField.value) {
      var nameDisplay = document.getElementById('kx-file-name-' + viewName + '-' + fieldName);
      var displayName = nameDisplay ? nameDisplay.value : '';
      window.open('kx/view/' + viewName + '/blob/' + fieldName +
        '?temp=' + encodeURIComponent(tempField.value) +
        '&name=' + encodeURIComponent(displayName) +
        '&download=1');
      return;
    }
    // Fall back to saved record
    var form = document.getElementById('kx-form-' + viewName);
    if (!form) return;
    var keyInput = form.querySelector('input[name="_key"]');
    if (keyInput && keyInput.value) {
      window.open('kx/view/' + viewName + '/blob/' + fieldName +
        '?key=' + encodeURIComponent(keyInput.value) + '&download=1');
    }
  },

  /**
   * Opens an inline preview popup.
   * Images scale to fill the popup; other file types (PDF, etc.) use an iframe.
   * The width/height params come from the YAML PreviewWindow config and size the content area.
   * @param {string} viewName - View name
   * @param {string} fieldName - Field name
   * @param {number} width - Content area width in pixels (from PreviewWindow/Width YAML)
   * @param {number} height - Content area height in pixels (from PreviewWindow/Height YAML)
   */
  previewFile: function(viewName, fieldName, width, height, title) {
    var url, displayName;
    // Prefer temp file (AJAX-uploaded, not yet saved)
    var tempField = document.getElementById('kx-file-temp-' + viewName + '-' + fieldName);
    var nameDisplayEl = document.getElementById('kx-file-name-' + viewName + '-' + fieldName);
    displayName = nameDisplayEl ? nameDisplayEl.value : fieldName;
    // Dialog title: field display label from server (Kitto1 behaviour), falls back to filename
    var dialogTitle = (title && title.length > 0) ? title : displayName;
    if (tempField && tempField.value) {
      url = 'kx/view/' + viewName + '/blob/' + fieldName +
        '?temp=' + encodeURIComponent(tempField.value) +
        '&name=' + encodeURIComponent(displayName);
    } else {
      var form = document.getElementById('kx-form-' + viewName);
      if (!form) return;
      var keyInput = form.querySelector('input[name="_key"]');
      if (!keyInput || !keyInput.value) return;
      url = 'kx/view/' + viewName + '/blob/' + fieldName +
        '?key=' + encodeURIComponent(keyInput.value);
    }
    // Size the popup to 75% of the viewport width, 80% height.
    // YAML Width/Height were thumbnail dimensions in Kitto1, not popup dimensions.
    var vw = Math.max(document.documentElement.clientWidth, window.innerWidth || 0);
    var vh = Math.max(document.documentElement.clientHeight, window.innerHeight || 0);
    var pw = Math.round(Math.min(vw * 0.75, vw - 40));
    var ph = Math.round(Math.min(vh * 0.80, vh - 60));

    // Use app-themed dialog classes (inherits CSS variables for dark/light theme)
    var overlay = document.createElement('div');
    overlay.className = 'kx-dialog-overlay';

    var dialog = document.createElement('div');
    dialog.className = 'kx-dialog';
    dialog.style.width = pw + 'px';
    dialog.style.height = ph + 'px';

    // Header: field label as caption (Kitto1 behaviour) + themed close button
    var header = document.createElement('div');
    header.className = 'kx-dialog-header';
    var safeCaption = document.createTextNode(dialogTitle || fieldName);
    var titleSpan = document.createElement('span');
    titleSpan.className = 'kx-dialog-title';
    titleSpan.appendChild(safeCaption);
    var closeBtn = document.createElement('button');
    closeBtn.type = 'button';
    closeBtn.className = 'kx-dialog-close-btn';
    closeBtn.innerHTML = KX_CLOSE_ICON;
    closeBtn.addEventListener('click', function() { overlay.remove(); });
    header.appendChild(titleSpan);
    header.appendChild(closeBtn);

    // Body: flex column, centers image; background matches app surface
    var body = document.createElement('div');
    body.className = 'kx-dialog-body';
    body.style.cssText = 'align-items:center;justify-content:center;background:var(--kx-bg,#f5f5f5)';

    var img = document.createElement('img');
    img.src = url;
    // min-width:0 prevents flex children from overflowing their container
    img.style.cssText = 'max-width:100%;max-height:100%;width:auto;height:auto;' +
      'object-fit:contain;display:block;min-width:0;min-height:0';
    img.onerror = function() {
      // onerror fires both for "not an image" (valid file, e.g. PDF) and for HTTP errors.
      // Use a HEAD request to distinguish the two cases without re-downloading the file.
      img.remove();
      fetch(url, { method: 'HEAD' })
        .then(function(resp) {
          if (resp.ok) {
            // File exists but is not an image — show in iframe (PDF, Office docs, etc.)
            var iframe = document.createElement('iframe');
            iframe.src = url;
            iframe.style.cssText = 'width:100%;height:100%;border:none;display:block;flex:1';
            body.appendChild(iframe);
          } else {
            // HTTP error (404, etc.) — show a clear message instead of an iframe with HTML error
            var errDiv = document.createElement('div');
            errDiv.style.cssText = 'padding:24px;color:var(--kx-text);text-align:center;font-size:1.1em;opacity:0.7';
            errDiv.textContent = resp.status === 404
              ? (window.KX_STRINGS && KX_STRINGS.fileNotFound ? KX_STRINGS.fileNotFound : 'File not found.')
              : 'Error ' + resp.status + ' loading file.';
            body.appendChild(errDiv);
          }
        })
        .catch(function() {
          // Network/CORS error — fallback to iframe
          var iframe = document.createElement('iframe');
          iframe.src = url;
          iframe.style.cssText = 'width:100%;height:100%;border:none;display:block;flex:1';
          body.appendChild(iframe);
        });
    };
    body.appendChild(img);

    dialog.appendChild(header);
    dialog.appendChild(body);
    overlay.appendChild(dialog);
    document.body.appendChild(overlay);
    overlay.addEventListener('click', function(e) { if (e.target === overlay) overlay.remove(); });
  },

  /**
   * Clears the value of an IsLarge reference lookup field.
   * @param {string} viewName - View name
   * @param {string} fieldName - Reference field aliased name (e.g. "EMPLOYEE")
   */
  clearLookup: function(viewName, fieldName) {
    var keyInput = document.getElementById('kx-field-' + viewName + '-' + fieldName + '-key');
    var displayInput = document.getElementById('kx-field-' + viewName + '-' + fieldName + '-display');
    if (keyInput) keyInput.value = '';
    if (displayInput) displayInput.value = '';
  },

  /**
   * On focus: strips the currency symbol so the user edits the raw number, then
   * selects the content so that typing overwrites the amount straight away.
   * Assigning value collapses the selection the browser makes when the field is
   * reached with Tab - which is why a currency field, unlike a plain text or
   * date one, used to be entered with the caret at the end. select() restores
   * it, and holds for a mouse click too: however the field is entered, its
   * content is selected and ready to be overwritten.
   * @param {HTMLInputElement} input - The input element
   * @param {string} symbol - Currency symbol (e.g. '€')
   */
  focusCurrency: function(input, symbol) {
    if (symbol) {
      var val = input.value.trim();
      if (val.indexOf(symbol) === 0) {
        input.value = val.substring(symbol.length).trim();
      }
    }
    input.select();
  },

  /**
   * On blur: formats with decimal places and prepends the currency symbol.
   * @param {HTMLInputElement} input - The input element
   * @param {string} decSep - Locale decimal separator (',' or '.')
   * @param {number} decimals - Number of decimal places (e.g. 2)
   * @param {string} symbol - Currency symbol (e.g. '€')
   */
  formatCurrency: function(input, decSep, decimals, symbol) {
    var val = input.value.trim();
    if (val === '') return;
    // Strip symbol if still present
    if (symbol && val.indexOf(symbol) === 0) {
      val = val.substring(symbol.length).trim();
    }
    // Normalize to dot decimal separator for parsing
    var normalized = val.replace(decSep === ',' ? /,/ : /\./, '.');
    var num = parseFloat(normalized);
    if (isNaN(num)) return;
    // Format with fixed decimal places
    var formatted = num.toFixed(decimals);
    // Convert back to locale decimal separator
    if (decSep !== '.') {
      formatted = formatted.replace('.', decSep);
    }
    // Prepend currency symbol
    if (symbol) {
      formatted = symbol + ' ' + formatted;
    }
    input.value = formatted;
  }
};

/**
 * kxChart — Chart.js integration for KittoX ChartPanel controller.
 * Manages Chart.js instances, initialization, refresh, and cleanup.
 */
/**
 * kxDataPanel - the data-list host (Controller: List) and its presenters.
 * A List can show the same filtered data through several presenters at once:
 * a grid in the Center, a chart in a side region, a calendar... Each presenter
 * loads from its own endpoint (grid rows via HTMX, chart-data and
 * calendar-data as JSON) with the filter panel's current values (f_N), so
 * whoever reloads one of them lets the others follow: the grid reloads through
 * HTMX and afterGridSwap fans out to the chart and the calendar of the same
 * view when the filter changed or a reload was asked for (refresh, delete).
 */
var kxDataPanel = {
  _pending: {},      // viewName -> true when the next grid swap must fan out
  _lastFilter: {},   // viewName -> filter query the other presenters last used

  /** Current values of the view's filter panel, as {f_0: ..., f_1: ...}. */
  filterValues: function(viewName) {
    var values = {};
    var form = document.getElementById('kx-filter-form-' + viewName);
    if (!form) return values;
    form.querySelectorAll('input, select').forEach(function(inp) {
      if (!inp.name) return;
      if (inp.type === 'checkbox') values[inp.name] = inp.checked ? inp.value : '';
      else values[inp.name] = inp.value;
    });
    return values;
  },

  /** The filter values as a query string ('' when there are none). */
  filterQuery: function(viewName) {
    var s = new URLSearchParams(kxDataPanel.filterValues(viewName)).toString();
    return s ? '?' + s : '';
  },

  /** Remembers the filter a presenter was rendered with (called by the presenters' init). */
  track: function(viewName) {
    kxDataPanel._lastFilter[viewName] = kxDataPanel.filterQuery(viewName);
  },

  /** Asks that the next grid swap of the view reloads the other presenters too. */
  requestRefresh: function(viewName) {
    kxDataPanel._pending[viewName] = true;
  },

  /** Reloads the presenters of the view other than the grid, from their JSON endpoints. */
  refreshPresenters: function(viewName) {
    kxDataPanel._lastFilter[viewName] = kxDataPanel.filterQuery(viewName);
    if (typeof kxChart !== 'undefined' && kxChart._instances[viewName]) kxChart.refresh(viewName);
    if (typeof kxCalendar !== 'undefined' && kxCalendar._instances[viewName]) kxCalendar.refresh(viewName);
  },

  /** Called after the grid body of the view was swapped by HTMX. */
  afterGridSwap: function(viewName) {
    var pending = kxDataPanel._pending[viewName];
    delete kxDataPanel._pending[viewName];
    var q = kxDataPanel.filterQuery(viewName);
    var changed = (viewName in kxDataPanel._lastFilter) && kxDataPanel._lastFilter[viewName] !== q;
    if (pending || changed) kxDataPanel.refreshPresenters(viewName);
    // The record panel follows the rows, unless the form asked to be left alone
    if (kxDataPanel._skipSync[viewName]) {
      delete kxDataPanel._skipSync[viewName];
    } else {
      var force = !!kxDataPanel._forceRecord[viewName];
      delete kxDataPanel._forceRecord[viewName];
      kxDataPanel.syncRecordPanel(viewName, force);
    }
  },

  /** Reloads every presenter of the view: the grid via HTMX (which fans out), the others directly. */
  refresh: function(viewName) {
    if (document.getElementById('kx-list-body-' + viewName)) {
      kxDataPanel.requestRefresh(viewName);
      kxGrid.refreshData(viewName);
    } else {
      kxDataPanel.refreshPresenters(viewName);
    }
  },

  // ---- The form of the current record hosted beside the grid
  // (EastController: Form). The List owns the current record: the grid's
  // selection drives which record the panel shows; after every grid swap the
  // panel is re-aligned (same key if still there, else the first row).
  _currentKey: {},    // viewName -> key the record panel shows
  _forceRecord: {},   // viewName -> reload the record on the next grid swap even if the key is unchanged
  _skipSync: {},      // viewName -> leave the panel alone on the next grid swap (keep-open, clone)

  hasRecordPanel: function(viewName) {
    return !!document.getElementById('kx-record-panel-' + viewName);
  },

  /** Loads the form of a record (op view/edit/dup, or add) into the record
   *  panel; extraParams (already encoded) go with it, as in kxForm.openForm. */
  loadRecord: function(viewName, op, key, extraParams) {
    var panel = document.getElementById('kx-record-panel-' + viewName);
    if (!panel) return;
    kxForm.destroyHtmlEditors(viewName);
    var url = 'kx/view/' + viewName + '/form?op=' + op + '&host=1';
    if (key) url += '&key=' + encodeURIComponent(key);
    if (extraParams) url += '&' + extraParams;
    htmx.ajax('GET', url, {
      target: '#kx-record-panel-' + viewName,
      swap: 'innerHTML',
      headers: { 'X-KittoX': 'true' }
    }).then(function() {
      kxForm.initHtmlEditors(viewName);
    });
  },

  showEmptyRecord: function(viewName) {
    var panel = document.getElementById('kx-record-panel-' + viewName);
    if (!panel) return;
    kxForm.destroyHtmlEditors(viewName);
    var empty = document.createElement('div');
    empty.className = 'kx-record-empty';
    empty.textContent = panel.dataset.emptyText || '';
    panel.innerHTML = '';
    panel.appendChild(empty);
  },

  /** The grid's current record changed: show it in the record panel (view mode). */
  recordChanged: function(viewName, key, force) {
    if (!kxDataPanel.hasRecordPanel(viewName)) return;
    if (!force && kxDataPanel._currentKey[viewName] === key) return;
    kxDataPanel._currentKey[viewName] = key;
    if (key) kxDataPanel.loadRecord(viewName, 'view', key);
    else kxDataPanel.showEmptyRecord(viewName);
  },

  /** Emitted by the hosted form at first render: selects the grid's first row. */
  initRecordPanel: function(viewName) {
    delete kxDataPanel._currentKey[viewName];
    kxDataPanel.syncRecordPanel(viewName, false);
  },

  /** Re-aligns the record panel with the grid rows: the current key if still there, else the first row, else empty. */
  syncRecordPanel: function(viewName, force) {
    if (!kxDataPanel.hasRecordPanel(viewName)) return;
    var body = document.getElementById('kx-list-body-' + viewName);
    if (!body) return;
    var key = kxDataPanel._currentKey[viewName];
    var row = null;
    if (key) {
      body.querySelectorAll('tr[data-key]').forEach(function(tr) {
        if (!row && tr.dataset.key === key) row = tr;
      });
    }
    if (!row) row = body.querySelector('tr[data-key]');
    if (force) delete kxDataPanel._currentKey[viewName];
    if (row) kxGrid.select(row, viewName);
    else kxDataPanel.recordChanged(viewName, '', true);
  }
};

var kxChart = {
  _instances: {},  // viewName -> Chart instance

  /**
   * Resolves --kx-tree-leaf-text to an rgb() string via a DOM probe.
   * Functional notations (color-mix(), oklch(), …) are not understood by
   * Chart.js's @kurkle/color parser; reading via getComputedStyle on a
   * temporary element forces the browser to compute the final rgb() value.
   */
  _resolveTextColor: function() {
    var probe = document.createElement('div');
    probe.style.color = 'var(--kx-tree-leaf-text,#333)';
    probe.style.display = 'none';
    document.body.appendChild(probe);
    var c = getComputedStyle(probe).color || '#333';
    document.body.removeChild(probe);
    return c;
  },

  /**
   * Initializes a Chart.js chart on the canvas for the given view.
   * Destroys any previous instance (e.g. when tab is re-opened).
   */
  init: function(viewName, config) {
    var canvas = document.getElementById('kx-chart-canvas-' + viewName);
    if (!canvas) return;
    Chart.defaults.color = kxChart._resolveTextColor();
    // Destroy previous instance if it exists
    if (kxChart._instances[viewName]) {
      kxChart._instances[viewName].destroy();
    }
    var chart = new Chart(canvas.getContext('2d'), config);
    kxChart._instances[viewName] = chart;
    kxDataPanel.track(viewName);
    // Forza la ri-misurazione dopo che il flex layout della dashboard si e' stabilizzato,
    // altrimenti il canvas mantiene dimensioni interne sbagliate dal primo paint
    requestAnimationFrame(function() { chart.resize(); });
  },

  /**
   * Refreshes chart data from the server.
   * Fetches updated labels/data via the JSON endpoint, with the current
   * values of the view's filter panel, and updates the chart with animation.
   */
  refresh: function(viewName) {
    var loadingEl = document.getElementById('kx-loading');
    if (loadingEl) loadingEl.classList.add('kx-busy');
    kxFetchWithTimeout('kx/view/' + viewName + '/chart-data' + kxDataPanel.filterQuery(viewName), {
      headers: { 'X-KittoX': 'true' }
    })
    .then(function(r) { if (!r.ok) { kxReportRequestError(r); return null; } return r.json(); })
    .then(function(data) {
      if (!data) return;
      var chart = kxChart._instances[viewName];
      if (chart) {
        chart.data.labels = data.labels;
        kxChart._setData(chart, data);
        chart.update();  // animated transition
      }
    })
    .catch(function(err) {
      kxReportRequestError(err);
    })
    .finally(function() {
      if (loadingEl) loadingEl.classList.remove('kx-busy');
    });
  },

  /**
   * Writes the values of a chart-data response into the datasets: one array
   * per series in data.datasets when the chart has more series, else data.data
   * into the only dataset.
   */
  _setData: function(chart, data) {
    if (!chart.data.datasets) return;
    if (data.datasets) {
      for (var i = 0; i < data.datasets.length && i < chart.data.datasets.length; i++)
        chart.data.datasets[i].data = data.datasets[i] || [];
    } else if (chart.data.datasets[0]) {
      chart.data.datasets[0].data = data.data || [];
    }
  },

  /**
   * Destroys a chart instance and releases resources.
   * Called when a tab is closed.
   */
  destroy: function(viewName) {
    if (kxChart._instances[viewName]) {
      kxChart._instances[viewName].destroy();
      delete kxChart._instances[viewName];
    }
  }
};

// Live theme refresh: when the user toggles the theme via ThemeSwitcher
// (kxtheme.js dispatches 'kx-theme-changed' on window) re-resolve the text
// color and update every active Chart.js instance. requestAnimationFrame
// gives the browser one frame to apply the new data-theme attribute before
// probing computed styles. Chart.js v4 caches resolved color values per
// instance at creation time, so changing Chart.defaults.color alone has no
// effect on existing charts: we have to write the new color into each
// instance's text-rendering options (legend / title / scale ticks / scale
// titles) and then call update('none').
window.addEventListener('kx-theme-changed', function() {
  requestAnimationFrame(function() {
    if (typeof Chart === 'undefined' || !kxChart._instances) return;
    var c = kxChart._resolveTextColor();
    Chart.defaults.color = c;
    for (var name in kxChart._instances) {
      var chart = kxChart._instances[name];
      if (!chart || !chart.options) continue;
      chart.options.color = c;
      var p = chart.options.plugins;
      if (p) {
        if (p.legend && p.legend.labels) p.legend.labels.color = c;
        if (p.title) p.title.color = c;
      }
      var scales = chart.options.scales;
      if (scales) {
        for (var s in scales) {
          if (scales[s].ticks) scales[s].ticks.color = c;
          if (scales[s].title) scales[s].title.color = c;
        }
      }
      chart.update('none');
    }
  });
});

// kxDashboard — silent polling for views with Controller: Dashboard +
// RefreshInterval > 0. Patches .kx-kpi-value textContent and updates Chart.js
// data in place (no canvas recreation). Requests are serialized to avoid
// racing the framework's view-metadata access from multiple worker threads.
var kxDashboard = {
  _timers: {},
  _lastKpi: {},
  _lastChart: {},

  start: function(viewName, intervalSec) {
    if (kxDashboard._timers[viewName]) return;
    var ms = (intervalSec | 0) * 1000;
    if (ms <= 0) return;
    kxDashboard._timers[viewName] = setInterval(function() { kxDashboard._tick(viewName); }, ms);
  },

  stop: function(viewName) {
    var id = kxDashboard._timers[viewName];
    if (id) { clearInterval(id); delete kxDashboard._timers[viewName]; }
  },

  _tick: function(viewName) {
    if (document.hidden) return;
    var dash = document.getElementById('kx-' + viewName);
    if (!dash) { kxDashboard.stop(viewName); return; }
    var pane = dash.closest('.kx-tab-pane');
    if (pane && pane.style.display === 'none') return;
    kxDashboard._refreshKpi(viewName, dash)
      .catch(function() {})
      .then(function() { return kxDashboard._refreshCharts(viewName, dash); });
  },

  _silentFetch: function(url) {
    return fetch(url, { headers: { 'X-KittoX': 'true' }, credentials: 'same-origin' })
      .then(function(r) { if (!r.ok) throw new Error('HTTP ' + r.status); return r; });
  },

  _refreshKpi: function(viewName, dash) {
    return kxDashboard._silentFetch('kx/view/' + viewName)
      .then(function(r) { return r.text(); })
      .then(function(html) {
        var doc = new DOMParser().parseFromString(html, 'text/html');
        var fresh = doc.querySelectorAll('.kx-kpi-value');
        if (fresh.length === 0) return;
        var snapshot = [];
        fresh.forEach(function(el) { snapshot.push((el.textContent || '').trim()); });
        var hash = snapshot.join('|');
        if (hash === kxDashboard._lastKpi[viewName]) return;
        kxDashboard._lastKpi[viewName] = hash;
        var live = dash.querySelectorAll('.kx-kpi-value');
        live.forEach(function(el, i) {
          if (i < fresh.length) {
            var t = (fresh[i].textContent || '').trim();
            if (t !== (el.textContent || '').trim()) el.textContent = t;
          }
        });
      });
  },

  _refreshCharts: function(dashViewName, dash) {
    var canvases = dash.querySelectorAll('canvas[id^="kx-chart-canvas-"]');
    var names = [];
    canvases.forEach(function(c) { names.push(c.id.replace(/^kx-chart-canvas-/, '')); });
    return names.reduce(function(chain, name) {
      return chain.then(function() { return kxDashboard._refreshOneChart(dashViewName, name); });
    }, Promise.resolve());
  },

  _refreshOneChart: function(dashViewName, chartViewName) {
    var key = dashViewName + '/' + chartViewName;
    return kxDashboard._silentFetch('kx/view/' + chartViewName + '/chart-data' + kxDataPanel.filterQuery(chartViewName))
      .then(function(r) { return r.json(); })
      .then(function(data) {
        if (typeof kxChart === 'undefined' || !kxChart._instances) return;
        var inst = kxChart._instances[chartViewName];
        if (!inst) return;
        var hash = JSON.stringify(data.labels || []) + '|' + JSON.stringify(data.datasets || data.data || []);
        if (kxDashboard._lastChart[key] === hash) return;
        kxDashboard._lastChart[key] = hash;
        inst.data.labels = data.labels || [];
        kxChart._setData(inst, data);
        inst.update('none');
      })
      .catch(function() {});
  }
};

/**
 * kxCalendar — EventCalendar integration for KittoX CalendarPanel controller.
 * Manages EventCalendar instances, event click/date click, and CRUD integration.
 */
var kxCalendar = {
  _instances: {},      // viewName -> EventCalendar instance
  _selectedKey: {},    // viewName -> currently selected event key
  _selectedEl: {},     // viewName -> currently selected DOM element
  _lastClickTime: {},  // viewName -> timestamp of last click (for double-click detection)
  _lastClickKey: {},   // viewName -> key of last clicked event

  /**
   * Initializes an EventCalendar on the container for the given view.
   */
  init: function(viewName, options) {
    var container = document.getElementById('kx-calendar-' + viewName);
    if (!container || typeof EventCalendar === 'undefined') return;

    // Destroy previous instance if it exists
    if (kxCalendar._instances[viewName]) {
      EventCalendar.destroy(kxCalendar._instances[viewName]);
    }
    kxCalendar._selectedKey[viewName] = '';
    kxDataPanel.track(viewName);

    var dataUrl = options.dataUrl || '';
    var eventTypes = options.eventTypes || {};

    var ecOptions = {
      view: options.view || 'timeGridWeek',
      headerToolbar: {
        start: 'prev,next today',
        center: 'title',
        end: 'dayGridMonth,timeGridWeek,timeGridDay'
      },
      slotMinTime: options.slotMinTime || '00:00',
      slotMaxTime: options.slotMaxTime || '24:00',
      nowIndicator: true,
      // Language, week start, button texts and 12/24 hours of the session,
      // sent by the server (Kitto.Html.CalendarPanel), not the browser's.
      locale: options.locale || undefined,
      firstDay: options.firstDay !== undefined ? options.firstDay : 0,
      // Function form: our labels merged into EventCalendar's defaults.
      buttonText: options.buttonText ? function(text) {
        return Object.assign({}, text, options.buttonText);
      } : undefined,
      slotLabelFormat: { hour: 'numeric', minute: '2-digit', hour12: !!options.hour12 },
      eventTimeFormat: { hour: 'numeric', minute: '2-digit', hour12: !!options.hour12 },
      eventStartEditable: false,
      eventDurationEditable: false,
      selectable: false,
      eventSources: [{
        url: dataUrl,
        // The hosting List's filter panel applies to the calendar too.
        extraParams: function() {
          return kxDataPanel.filterValues(viewName);
        }
      }],
      eventContent: function(info) {
        var event = info.event;
        var nodes = [];
        // What an event shows depends on the view. In the month grid there is
        // one line per event, so it carries the time and the title. In the
        // week/day time grids the block's position already tells the time, so
        // the space goes to the title and the notes (e.g. the address).
        var viewType = (info.view && info.view.type) || options.view || '';
        var isTimeGrid = /^timeGrid/.test(viewType);
        if (!isTimeGrid) {
          var timeEl = document.createElement('div');
          timeEl.className = 'ec-event-time';
          timeEl.textContent = info.timeText || '';
          nodes.push(timeEl);
        }
        var titleEl = document.createElement('div');
        titleEl.className = 'ec-event-title';
        titleEl.textContent = event.title || '';
        nodes.push(titleEl);
        var notes = event.extendedProps && event.extendedProps.notes;
        if (isTimeGrid && notes) {
          var notesEl = document.createElement('div');
          notesEl.className = 'ec-event-notes';
          notesEl.textContent = notes;
          nodes.push(notesEl);
        }
        return { domNodes: nodes };
      },
      eventClick: function(info) {
        kxCalendar.onEventClick(viewName, info, options);
      },
      dateClick: function(info) {
        kxCalendar.onDateClick(viewName, info, options);
      }
    };

    var ec = EventCalendar.create(container, ecOptions);
    kxCalendar._instances[viewName] = ec;
  },

  /**
   * Handles single click on an event — selects it (highlight).
   * Double-click opens the edit/view form.
   */
  onEventClick: function(viewName, info, options) {
    var event = info.event;
    var key = (event.extendedProps && event.extendedProps.key) || '';
    if (!key) return;

    // Highlight the clicked event
    kxCalendar._selectEvent(viewName, info.el, key);

    // Double-click detection: open form on second click within 400ms
    var now = Date.now();
    var last = kxCalendar._lastClickTime[viewName] || 0;
    var lastKey = kxCalendar._lastClickKey[viewName] || '';
    kxCalendar._lastClickTime[viewName] = now;
    kxCalendar._lastClickKey[viewName] = key;

    if (key === lastKey && (now - last) < 400) {
      // Double-click — open form
      kxCalendar._lastClickTime[viewName] = 0; // reset to avoid triple-trigger
      var op = options.allowEdit ? 'edit' : (options.allowView ? 'view' : '');
      if (op) kxCalendar._openForm(viewName, op, key);
    }
  },

  /**
   * Handles click on an empty date cell — opens add form.
   */
  onDateClick: function(viewName, info, options) {
    // Deselect any selected event when clicking empty space
    kxCalendar._selectEvent(viewName, null, '');
    if (!options.allowAdd) return;
    // Pass the clicked date as a query parameter for the form to preset
    kxCalendar._openForm(viewName, 'add', '', info.dateStr || '');
  },

  /**
   * Opens add form (from toolbar button).
   */
  openAddForm: function(viewName) {
    kxCalendar._openForm(viewName, 'add', '');
  },

  /**
   * Opens edit form for the currently selected event (from toolbar button).
   */
  openEditForm: function(viewName) {
    var key = kxCalendar._selectedKey[viewName];
    if (!key) return;
    kxCalendar._openForm(viewName, 'edit', key);
  },

  /**
   * Opens view form for the currently selected event (from toolbar button).
   */
  openViewForm: function(viewName) {
    var key = kxCalendar._selectedKey[viewName];
    if (!key) return;
    kxCalendar._openForm(viewName, 'view', key);
  },

  /**
   * Deletes the currently selected event after confirmation.
   */
  deleteEvent: function(viewName, title, confirmMsg, yesLabel, noLabel) {
    var key = kxCalendar._selectedKey[viewName];
    if (!key) return;

    kxGrid.showConfirm(title, confirmMsg, yesLabel, noLabel, function() {
      var loadingEl = document.getElementById('kx-loading');
      if (loadingEl) loadingEl.classList.add('kx-busy');
      kxFetchWithTimeout('kx/view/' + viewName + '/delete', {
        method: 'POST',
        headers: {
          'X-KittoX': 'true',
          'Content-Type': 'application/x-www-form-urlencoded'
        },
        body: 'key=' + encodeURIComponent(key)
      })
      .then(function(r) {
        if (!r.ok) { kxReportRequestError(r); return; }
        kxCalendar._selectedKey[viewName] = '';
        kxCalendar._updateToolbarButtons(viewName);
        kxCalendar.refresh(viewName);
      })
      .catch(function(err) {
        kxReportRequestError(err);
      })
      .finally(function() {
        if (loadingEl) loadingEl.classList.remove('kx-busy');
      });
    });
  },

  /**
   * Internal: opens form dialog with given operation and key.
   */
  _openForm: function(viewName, op, key, dateStr) {
    var url = 'kx/view/' + viewName + '/form?op=' + op;
    if (key) url += '&key=' + encodeURIComponent(key);
    if (dateStr) url += '&date=' + encodeURIComponent(dateStr);
    var loadingEl = document.getElementById('kx-loading');
    if (loadingEl) loadingEl.classList.add('kx-busy');
    kxFetchWithTimeout(url, { headers: { 'X-KittoX': 'true' } })
      .then(function(r) { if (!r.ok) { kxReportRequestError(r); return null; } return r.text(); })
      .then(function(html) {
        if (html === null) return;
        if (!kxAcceptResponse(html, 'form')) return;
        var div = document.createElement('div');
        div.innerHTML = html;
        if (div.firstElementChild) {
          document.body.appendChild(div.firstElementChild);
          kxForm.initHtmlEditors(viewName);
        }
      })
      .catch(function(err) {
        kxReportRequestError(err);
      })
      .finally(function() {
        if (loadingEl) loadingEl.classList.remove('kx-busy');
      });
  },

  /**
   * Refreshes the calendar by re-fetching events from the server.
   */
  refresh: function(viewName) {
    // Clear selection (DOM elements will be recreated by refetch)
    kxCalendar._selectEvent(viewName, null, '');
    var ec = kxCalendar._instances[viewName];
    if (ec) {
      ec.refetchEvents();
    }
  },

  /**
   * Selects (highlights) an event element. Pass null/empty to deselect.
   */
  _selectEvent: function(viewName, el, key) {
    // Remove previous highlight
    var prevEl = kxCalendar._selectedEl[viewName];
    if (prevEl) prevEl.classList.remove('kx-cal-event-selected');

    // Set new selection
    kxCalendar._selectedKey[viewName] = key;
    kxCalendar._selectedEl[viewName] = el;

    if (el) {
      el.classList.add('kx-cal-event-selected');
      // Bring to front among overlapping events
      el.style.zIndex = '10';
      if (prevEl && prevEl !== el) prevEl.style.zIndex = '';
    } else if (prevEl) {
      prevEl.style.zIndex = '';
    }

    kxCalendar._updateToolbarButtons(viewName);
  },

  /**
   * Updates toolbar button states based on current selection.
   */
  _updateToolbarButtons: function(viewName) {
    var toolbar = document.getElementById('kx-cal-toolbar-' + viewName);
    if (!toolbar) return;
    var hasSelection = !!kxCalendar._selectedKey[viewName];
    var buttons = toolbar.querySelectorAll('.kx-cal-requires-selection');
    for (var i = 0; i < buttons.length; i++) {
      buttons[i].disabled = !hasSelection;
    }
  },

  /**
   * Destroys a calendar instance and releases resources.
   */
  destroy: function(viewName) {
    if (kxCalendar._instances[viewName]) {
      EventCalendar.destroy(kxCalendar._instances[viewName]);
      delete kxCalendar._instances[viewName];
      delete kxCalendar._selectedKey[viewName];
      delete kxCalendar._selectedEl[viewName];
      delete kxCalendar._lastClickTime[viewName];
      delete kxCalendar._lastClickKey[viewName];
    }
  }
};

// After HTMX settles, force Chart.js to recalculate dimensions.
// Chart.js v4 uses ResizeObserver (not window resize), so we must call .resize()
// directly on each instance after the flex layout has settled.
(document.body || document.documentElement).addEventListener('htmx:afterSettle', function(evt) {
  if (typeof kxChart !== 'undefined' && Object.keys(kxChart._instances).length > 0) {
    setTimeout(function() {
      for (var name in kxChart._instances) {
        if (kxChart._instances[name]) {
          kxChart._instances[name].resize();
        }
      }
    }, 150);
  }
});

// After HTMX swaps new tbody/card content, clear the row selection and disable buttons.
// Also call htmx.process() so HTMX attributes inside card templates get activated.
(document.body || document.documentElement).addEventListener('htmx:afterSwap', function(evt) {
  var target = evt.detail.target;
  if (target && target.id && target.id.indexOf('kx-list-body-') === 0) {
    // Direct tbody swap (sort, page, filter, delete)
    var viewName = target.id.replace('kx-list-body-', '');
    kxGrid.clearSelection(viewName);
    kxGrid.applyRowClasses(viewName);
    kxGrid.syncCellTitles(target);
    htmx.process(target);
    kxDataPanel.afterGridSwap(viewName);
  } else if (target) {
    // Initial render: target is tab pane containing the grid; find tbodys inside
    target.querySelectorAll('tbody[data-row-class-provider]').forEach(function(tbody) {
      var viewName = tbody.id.replace('kx-list-body-', '');
      kxGrid.applyRowClasses(viewName);
    });
    // Sync tooltips on any tbody present (row-class-provider is optional)
    target.querySelectorAll('tbody[id^="kx-list-body-"]').forEach(function(tbody) {
      kxGrid.syncCellTitles(tbody);
    });
  }
});


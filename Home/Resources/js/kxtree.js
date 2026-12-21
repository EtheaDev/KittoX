/*
  kxtree.js - KittoX tree menu search (TreePanel ShowSearch).

  Copyright 2012-2026 Ethea S.r.l. - Licensed under the Apache License, 2.0
  http://www.apache.org/licenses/LICENSE-2.0

  The search box above the tree filters the menu once the typed text reaches
  data-min-length characters (default 3):
  - a leaf stays visible when its text (or its tooltip, the full view name)
    contains the typed text, ignoring case and accents;
  - a folder disappears only when none of its children is visible, and the
    folders with visible children are opened;
  - below the minimum length (or with Esc) the whole tree comes back with the
    folders open or closed as they were before the search.
  Enter opens the first visible item.
*/
(function () {
  'use strict';

  function normalize(s) {
    return (s || '').normalize('NFD').replace(/[̀-ͯ]/g, '').replace(/`/g, "'").toLowerCase();
  }

  function treeBody(input) {
    var panel = input.closest('.kx-tree-panel');
    return panel ? panel.querySelector('.kx-tree-panel-body') : null;
  }

  // Leaf label text node (the leaf is: icon span + text).
  function labelNode(leaf) {
    for (var i = leaf.childNodes.length - 1; i >= 0; i--) {
      var n = leaf.childNodes[i];
      if (n.nodeType === 3 && n.nodeValue.trim() !== '') return n;
      if (n.nodeType === 1 && n.classList.contains('kx-tree-label')) return null;
    }
    return null;
  }

  function clearHighlight(leaf) {
    if (leaf.dataset.kxLabel === undefined) return;
    // the highlighted label is a span (text + mark + text); put back the original text
    var span = leaf.querySelector(':scope > .kx-tree-label');
    if (span) leaf.replaceChild(document.createTextNode(leaf.dataset.kxLabel), span);
    delete leaf.dataset.kxLabel;
  }

  function highlight(leaf, query) {
    var node = labelNode(leaf);
    if (!node) return;
    var label = node.nodeValue;
    var norm = normalize(label);
    // NFD stripping keeps one character per base letter for Latin text,
    // so positions in the normalized label match the original label.
    if (norm.length !== label.length) return;
    var pos = norm.indexOf(query);
    if (pos < 0) return;
    leaf.dataset.kxLabel = label;
    // one span around the pieces: the leaf is a flex container, and loose
    // text/mark nodes would become separate flex items (gap, wrapping)
    var frag = document.createElement('span');
    frag.className = 'kx-tree-label';
    frag.appendChild(document.createTextNode(label.substring(0, pos)));
    var mark = document.createElement('mark');
    mark.className = 'kx-tree-match';
    mark.textContent = label.substring(pos, pos + query.length);
    frag.appendChild(mark);
    frag.appendChild(document.createTextNode(label.substring(pos + query.length)));
    leaf.replaceChild(frag, node);
  }

  // Returns true when at least one item inside the container stays visible.
  function filterNodes(container, query) {
    var any = false;
    Array.prototype.forEach.call(container.children, function (el) {
      if (el.classList.contains('kx-tree-leaf')) {
        clearHighlight(el);
        var text = normalize(el.textContent) + '\n' + normalize(el.getAttribute('title'));
        var visible = text.indexOf(query) >= 0;
        el.classList.toggle('kx-tree-hidden', !visible);
        if (visible) highlight(el, query);
        any = any || visible;
      } else if (el.classList.contains('kx-tree-folder')) {
        var children = el.querySelector(':scope > .kx-tree-children');
        var visible = children ? filterNodes(children, query) : false;
        el.classList.toggle('kx-tree-hidden', !visible);
        if (visible) el.open = true;
        any = any || visible;
      }
    });
    return any;
  }

  function reset(body) {
    body.querySelectorAll('.kx-tree-hidden').forEach(function (el) { el.classList.remove('kx-tree-hidden'); });
    body.querySelectorAll('.kx-tree-leaf').forEach(clearHighlight);
    body.querySelectorAll('details.kx-tree-folder').forEach(function (d) {
      if (d.dataset.kxOpen !== undefined) {
        d.open = d.dataset.kxOpen === '1';
        delete d.dataset.kxOpen;
      }
    });
    body.classList.remove('kx-tree-filtered');
  }

  function filter(input) {
    var body = treeBody(input);
    if (!body) return;
    var min = parseInt(input.dataset.minLength, 10) || 3;
    var query = normalize(input.value.trim());
    if (query.length < min) {
      if (body.classList.contains('kx-tree-filtered')) reset(body);
      return;
    }
    if (!body.classList.contains('kx-tree-filtered')) {
      // remember which folders were open, to restore them when the search ends
      body.querySelectorAll('details.kx-tree-folder').forEach(function (d) {
        d.dataset.kxOpen = d.open ? '1' : '0';
      });
      body.classList.add('kx-tree-filtered');
    }
    filterNodes(body, query);
  }

  function keydown(event, input) {
    if (event.key === 'Escape') {
      input.value = '';
      filter(input);
    } else if (event.key === 'Enter') {
      var body = treeBody(input);
      if (!body || !body.classList.contains('kx-tree-filtered')) return;
      var leaves = body.querySelectorAll('.kx-tree-leaf');
      for (var i = 0; i < leaves.length; i++) {
        if (!leaves[i].closest('.kx-tree-hidden')) {
          event.preventDefault();
          leaves[i].click();
          return;
        }
      }
    }
  }

  window.kxTree = { filter: filter, keydown: keydown };
})();

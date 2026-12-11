/**
 * kxdate.js — date and time fields in the formats of the session.
 *
 * The server renders every date/time field as a text input carrying the value
 * in a fixed format (date: yyyy-mm-dd, time: hh:nn) and the session formats in
 * data attributes (Kitto.Html.Editors.pas):
 *   date: class kx-input-date, data-kx-date-format (flatpickr tokens),
 *   time: class kx-input-time, data-kx-time-format, data-kx-time-24,
 *   both: data-kx-locale (calendar language), placeholder.
 * This module turns each of them into a flatpickr field: the input with the
 * name keeps the fixed-format value (and becomes hidden), a visible input
 * shows and accepts the session format. The browser's language plays no part.
 *
 * Lifecycle: a MutationObserver initializes the fields that enter the page and
 * destroys the instances of those that leave it, whoever adds or removes them
 * (htmx swaps, dialogs closed from script).
 *
 * Code that writes a value into a date/time field from script must use
 * kxDate.setValue(el, value): writing .value on the hidden input would not
 * update the visible one.
 */
(function () {
  'use strict';

  // English letters of the calendar, aria labels in the order of each language.
  var ARIA_FORMATS = { it: 'j F Y', de: 'j. F Y', es: 'j \\de F \\de Y', pt: 'j \\de F \\de Y' };

  /**
   * Strict parser for flatpickr formats (d j m n Y y H G h i S K and literals).
   * The text must match the format exactly and denote a real date/time;
   * otherwise undefined, so flatpickr empties the field instead of rolling
   * 31/02 over to 03/03. Two-digit years: < 50 -> 20xx, else 19xx (Delphi).
   */
  function strictParse(str, fmt) {
    if (str === null || str === undefined) return undefined;
    if (str instanceof Date) return str;
    str = String(str).trim();
    if (str === '') return undefined;
    var tokens = [];
    var re = '^';
    for (var i = 0; i < fmt.length; i++) {
      var ch = fmt.charAt(i);
      if (ch === '\\') { i++; re += escapeRe(fmt.charAt(i)); continue; }
      if ('djmnYyHGhiSK'.indexOf(ch) >= 0) {
        tokens.push(ch);
        if (ch === 'Y') re += '(\\d{4})';
        else if (ch === 'y') re += '(\\d{2})';
        else if (ch === 'K') re += '([AaPp][Mm])';
        else re += '(\\d{1,2})';
      } else {
        re += escapeRe(ch);
      }
    }
    var m = new RegExp(re + '$').exec(str);
    if (!m) return undefined;
    var now = new Date();
    var d = 1, mo = 1, y = now.getFullYear(), h = 0, mi = 0, s = 0, pm = null;
    var hasDate = false;
    tokens.forEach(function (t, k) {
      var raw = m[k + 1];
      var v = parseInt(raw, 10);
      switch (t) {
        case 'd': case 'j': d = v; hasDate = true; break;
        case 'm': case 'n': mo = v; hasDate = true; break;
        case 'Y': y = v; hasDate = true; break;
        case 'y': y = v < 50 ? 2000 + v : 1900 + v; hasDate = true; break;
        case 'H': h = v; break;
        case 'G': case 'h': h = v; break;
        case 'i': mi = v; break;
        case 'S': s = v; break;
        case 'K': pm = raw.toUpperCase() === 'PM'; break;
      }
    });
    if (pm !== null) {
      if (h < 1 || h > 12) return undefined;
      h = (h % 12) + (pm ? 12 : 0);
    }
    if (h > 23 || mi > 59 || s > 59) return undefined;
    if (!hasDate) {
      var t = new Date(now.getFullYear(), now.getMonth(), now.getDate(), h, mi, s);
      return t;
    }
    if (mo < 1 || mo > 12 || d < 1) return undefined;
    var dt = new Date(y, mo - 1, d, h, mi, s);
    if (dt.getFullYear() !== y || dt.getMonth() !== mo - 1 || dt.getDate() !== d) return undefined;
    return dt;
  }

  function escapeRe(ch) {
    return ch.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
  }

  function localeFor(el) {
    var lang = (el.dataset.kxLocale || '').toLowerCase();
    return (window.flatpickr && flatpickr.l10ns && flatpickr.l10ns[lang]) ? lang : 'default';
  }

  function isField(el) {
    return el && el.tagName === 'INPUT' && el.name &&
      (el.classList.contains('kx-input-date') || el.classList.contains('kx-input-time'));
  }

  function init(el) {
    if (!window.flatpickr || !isField(el) || el._flatpickr) return;
    var isTime = el.classList.contains('kx-input-time');
    var locale = localeFor(el);
    // The visible input takes the classes of the field but the marker one, so
    // that it is never mistaken for a field to initialize.
    var marker = isTime ? 'kx-input-time' : 'kx-input-date';
    var altClass = el.className.split(/\s+/).filter(function (c) {
      return c && c !== marker && c !== 'flatpickr-input';
    }).join(' ') + ' ' + marker + '-alt';
    var opts = {
      altInput: true,
      altInputClass: altClass,
      allowInput: true,
      disableMobile: true,     // never fall back to the native (browser-language) picker
      locale: locale,
      parseDate: strictParse
    };
    if (isTime) {
      // A value typed in the hours/minutes is taken also when the picker is
      // closed by a click outside, not only with Enter; the change is then
      // reported once (see onTimeChange).
      opts.onOpen = function (dates, str, inst) { inst._kxTyped = false; };
      opts.onClose = function (dates, str, inst) {
        commitTypedTime(inst);
        setTimeout(function () { emitIfChanged(el); }, 0);
      };
      opts.enableTime = true;
      opts.noCalendar = true;
      opts.dateFormat = 'H:i';
      opts.altFormat = el.dataset.kxTimeFormat || 'H:i';
      // getAttribute: dataset does not camel-case "-24" (a digit follows the dash).
      opts.time_24hr = el.getAttribute('data-kx-time-24') !== '0';
      opts.enableSeconds = /S/.test(opts.altFormat);
      // A value with seconds (a filter DefaultValue arrives as hh:nn:ss) in a
      // field without them: kept as hh:nn instead of rejected and emptied.
      if (!opts.enableSeconds) el.value = el.value.replace(/^(\d{1,2}:\d{2}):\d{2}$/, '$1');
    } else {
      opts.dateFormat = 'Y-m-d';
      opts.altFormat = el.dataset.kxDateFormat || 'd/m/Y';
      opts.ariaDateFormat = ARIA_FORMATS[locale] || 'F j, Y';
    }
    var fp = flatpickr(el, opts);
    el._kxEmitted = el.value;
    // Minutes and seconds typed by hand apply as soon as they are complete,
    // as the hours do (flatpickr waits for Enter for them).
    if (fp.calendarContainer) fp.calendarContainer._kxFp = fp;
    if (fp.amPM) fitAmPm(fp);
    // Year, hours, minutes, seconds as text boxes (numeric keyboard on phones):
    // a number box does not tell where the caret is, which the left/right
    // arrows need (see onCaretKey).
    [fp.currentYearElement, fp.hourElement, fp.minuteElement, fp.secondElement].forEach(function (b) {
      if (!b) return;
      b.type = 'text';
      b.setAttribute('inputmode', 'numeric');
    });
    if (isTime && fp.timeContainer) {
      fp.timeContainer.addEventListener('input', function (e) {
        var t = e.target;
        fp._kxTyped = true;
        if ((t === fp.minuteElement || t === fp.secondElement) && t.value.length >= 2) commitTypedTime(fp);
      });
    }
    var alt = fp.altInput;
    if (!alt) return;
    // Width and look of the field as rendered (flatpickr does not copy style).
    var st = el.getAttribute('style');
    if (st) alt.setAttribute('style', st);
    if (el.placeholder) alt.placeholder = el.placeholder;
    // Validation belongs to the visible input: the hidden one can neither take
    // the focus nor show the browser's message.
    if (el.required) { alt.required = true; el.required = false; }
    // Enabled/disabled: code that switches a form between view and edit mode
    // (kxForm.setMode) toggles the visible inputs only, as the field with the
    // name is now hidden; the hidden one follows, or its value would not be
    // posted.
    alt.disabled = el.disabled;
    new MutationObserver(function () { el.disabled = alt.disabled; })
      .observe(alt, { attributes: true, attributeFilter: ['disabled'] });
    // Keyboard: while typing is allowed flatpickr leaves the arrows to the text;
    // Alt+Down moves the focus into the calendar (then arrows + Enter).
    if (!isTime) {
      alt.addEventListener('keydown', function (e) {
        if (e.altKey && e.key === 'ArrowDown') {
          e.preventDefault();
          fp.open();
          var c = fp.calendarContainer;
          var day = c.querySelector('.flatpickr-day.selected') || c.querySelector('.flatpickr-day.today') ||
            c.querySelector('.flatpickr-day:not(.prevMonthDay)');
          if (day) day.focus();
        }
      });
    }
  }

  /**
   * Time fields: flatpickr fires 'change' at every click on the up/down
   * arrows, and each one would re-apply a filter or run a field rule on the
   * server. Those events are stopped before they reach the field (capture on
   * the document) and a single 'change' is fired when the picker closes, or
   * after a typed value is committed with the picker closed, only if the
   * value differs from the last one reported.
   */
  function emitIfChanged(el) {
    if (!el._flatpickr || el.value === el._kxEmitted) return;
    el._kxEmitted = el.value;
    var ev = new Event('change', { bubbles: true });
    ev.kxDate = true;
    el.dispatchEvent(ev);
  }

  /**
   * AM/PM box as wide as the wider of the two words of the language, text on
   * the right: switching between AM and PM moves nothing and the picker keeps
   * its width; only the small gap after the minutes changes. Measured with the
   * box's own font (the picker is hidden at this point, so on a canvas).
   */
  var measureCanvas = null;
  function fitAmPm(fp) {
    var box = fp.amPM;
    var words = (fp.l10n && fp.l10n.amPM) || ['AM', 'PM'];
    var cs = getComputedStyle(box);
    measureCanvas = measureCanvas || document.createElement('canvas');
    var ctx = measureCanvas.getContext('2d');
    ctx.font = [cs.fontStyle, cs.fontWeight, cs.fontSize, cs.fontFamily].join(' ');
    var w = 0;
    words.forEach(function (t) { w = Math.max(w, ctx.measureText(t).width); });
    if (!w) return;
    box.style.boxSizing = 'content-box';
    box.style.width = Math.ceil(w) + 'px';
    box.style.textAlign = 'right';
  }

  /**
   * flatpickr applies a value typed in its hour/minute boxes only on Enter:
   * closing the picker with a click outside would drop it. Applies what the
   * boxes hold when it is a valid time different from the current one.
   */
  function commitTypedTime(fp) {
    // Only what was typed in the boxes since the picker opened: otherwise a
    // field emptied by hand would be filled again with what the boxes show.
    if (!fp || !fp.hourElement || !fp.minuteElement || !fp._kxTyped) return;
    fp._kxTyped = false;
    var h = parseInt(fp.hourElement.value, 10);
    var m = parseInt(fp.minuteElement.value, 10);
    var s = fp.secondElement ? parseInt(fp.secondElement.value, 10) : 0;
    if (isNaN(h) || isNaN(m) || isNaN(s) || m < 0 || m > 59 || s < 0 || s > 59) return;
    if (!fp.config.time_24hr && fp.amPM) {
      if (h < 1 || h > 12) return;
      h = (h % 12) + (fp.amPM.textContent === fp.l10n.amPM[1] ? 12 : 0);
    } else if (h < 0 || h > 23) {
      return;
    }
    var cur = fp.selectedDates[0];
    if (cur && cur.getHours() === h && cur.getMinutes() === m && cur.getSeconds() === s) return;
    var d = cur ? new Date(cur.getTime()) : new Date();
    d.setHours(h, m, s, 0);
    fp.setDate(d, true);
  }

  /**
   * A click outside an open time picker: flatpickr puts the hour/minute boxes
   * back to the old value before closing, so what was typed is taken first
   * (capture on the window runs before flatpickr's own handler).
   */
  function onPointerOutside(e) {
    document.querySelectorAll('.flatpickr-calendar.open').forEach(function (c) {
      var fp = c._kxFp;
      if (!fp || c.contains(e.target) || e.target === fp.altInput || e.target === fp.input) return;
      commitTypedTime(fp);
    });
  }

  /**
   * Left/right arrows in the year, hours, minutes, seconds and AM/PM of an open
   * picker. flatpickr takes them for the whole page: in the year they change
   * the day, in the time they always go back to the hours. Here they move the
   * caret in the number, and at its edge go to the previous/next unit of the
   * time (hours <-> minutes <-> seconds <-> AM/PM). Runs on the window in the
   * capture phase, before flatpickr's handler, which is then skipped.
   */
  function onCaretKey(e) {
    if (e.key !== 'ArrowLeft' && e.key !== 'ArrowRight') return;
    if (e.altKey || e.ctrlKey || e.metaKey) return;
    var t = e.target;
    var c = t && t.closest && t.closest('.flatpickr-calendar');
    var fp = c && c._kxFp;
    if (!fp) return;
    if (t === fp.currentYearElement) { e.stopPropagation(); return; }
    var units = [fp.hourElement, fp.minuteElement, fp.secondElement, fp.amPM].filter(Boolean);
    var i = units.indexOf(t);
    if (i < 0) return;
    e.stopPropagation();
    var isBox = t.tagName === 'INPUT';
    var collapsed = isBox && t.selectionStart === t.selectionEnd;
    var atStart = !isBox || (collapsed && t.selectionStart === 0);
    var atEnd = !isBox || (collapsed && t.selectionEnd === t.value.length);
    var next = null;
    if (e.key === 'ArrowLeft' && atStart) next = units[i - 1];
    if (e.key === 'ArrowRight' && atEnd) next = units[i + 1];
    if (!next) return;           // inside the number: the browser moves the caret
    e.preventDefault();
    next.focus();
    if (next.tagName === 'INPUT') {
      var pos = e.key === 'ArrowRight' ? 0 : next.value.length;
      next.setSelectionRange(pos, pos);
    }
  }

  function onTimeChange(e) {
    var el = e.target;
    if (e.kxDate || !el || !el._flatpickr || !el.classList.contains('kx-input-time')) return;
    e.stopPropagation();
    if (!el._flatpickr.isOpen) setTimeout(function () { emitIfChanged(el); }, 0);
  }

  function initWithin(root) {
    if (!root || root.nodeType !== 1) return;
    if (isField(root)) init(root);
    if (root.querySelectorAll)
      root.querySelectorAll('input.kx-input-date, input.kx-input-time').forEach(init);
  }

  function destroyWithin(root) {
    if (!root || root.nodeType !== 1) return;
    if (root._flatpickr) root._flatpickr.destroy();
    if (root.querySelectorAll)
      root.querySelectorAll('input').forEach(function (el) {
        if (el._flatpickr) el._flatpickr.destroy();
      });
  }

  var kxDate = {
    strictParse: strictParse,
    init: init,
    initWithin: initWithin,
    destroyWithin: destroyWithin,

    /**
     * Writes a value (date yyyy-mm-dd, time hh:nn, '' or null to clear) into
     * a field, updating the visible input too. Any other input gets .value.
     */
    setValue: function (el, value) {
      if (!el) return;
      var v = (value === null || value === undefined) ? '' : String(value);
      if (el._flatpickr) {
        if (v === '') el._flatpickr.clear(false);
        else el._flatpickr.setDate(v, false, el.classList.contains('kx-input-time') ? 'H:i' : 'Y-m-d');
        el._kxEmitted = el.value;
      } else {
        el.value = v;
      }
    },

    /** Empties every date/time field inside root. */
    clearWithin: function (root) {
      if (!root || !root.querySelectorAll) return;
      root.querySelectorAll('input').forEach(function (el) {
        if (el._flatpickr) { el._flatpickr.clear(false); el._kxEmitted = el.value; }
      });
    }
  };
  window.kxDate = kxDate;

  function start() {
    document.addEventListener('change', onTimeChange, true);
    window.addEventListener('mousedown', onPointerOutside, true);
    window.addEventListener('touchstart', onPointerOutside, true);
    window.addEventListener('keydown', onCaretKey, true);
    initWithin(document.body);
    new MutationObserver(function (mutations) {
      mutations.forEach(function (m) {
        m.removedNodes.forEach(function (n) {
          // A node only moved within the page stays connected: keep it.
          if (n.nodeType === 1 && !n.isConnected) destroyWithin(n);
        });
        m.addedNodes.forEach(initWithin);
      });
    }).observe(document.body, { childList: true, subtree: true });
  }

  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', start);
  else start();
})();

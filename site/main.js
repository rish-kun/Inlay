// Inlay landing page: tabs in the Annotate showcase, and Copy on the command sample.
(function () {
  'use strict';

  // Tabs. Without this script every panel stays visible, one after another.
  document.querySelectorAll('[role="tablist"]').forEach(function (list) {
    var tabs = Array.prototype.slice.call(list.querySelectorAll('[role="tab"]'));

    function select(tab, byUser, focus) {
      tabs.forEach(function (t) {
        var on = t === tab;
        t.setAttribute('aria-selected', on ? 'true' : 'false');
        t.tabIndex = on ? 0 : -1;
        var panel = document.getElementById(t.getAttribute('aria-controls'));
        if (!panel) return;
        panel.classList.toggle('switched', on && byUser && panel.hidden);
        panel.hidden = !on;
      });
      if (focus) tab.focus();
    }

    tabs.forEach(function (tab, i) {
      tab.addEventListener('click', function () { select(tab, true, false); });
      tab.addEventListener('keydown', function (e) {
        var next = null;
        if (e.key === 'ArrowRight') next = tabs[(i + 1) % tabs.length];
        else if (e.key === 'ArrowLeft') next = tabs[(i - 1 + tabs.length) % tabs.length];
        else if (e.key === 'Home') next = tabs[0];
        else if (e.key === 'End') next = tabs[tabs.length - 1];
        if (next) { e.preventDefault(); select(next, true, true); }
      });
    });

    select(list.querySelector('[aria-selected="true"]') || tabs[0], false, false);
  });

  // The page's own notice, in the shape of Inlay's.
  var toast = document.getElementById('live-toast');
  var hideTimer = 0;
  var toastMark = toast && toast.querySelector('.mark');
  var toastText = toast && toast.querySelector('span');

  function notify(text, ok) {
    if (!toast) return;
    clearTimeout(hideTimer);
    toastMark.style.display = ok ? '' : 'none';
    toastText.textContent = text;
    toast.hidden = false;
    toast.classList.remove('out');
    toast.classList.remove('in');
    void toast.offsetWidth; // restart the entrance
    toast.classList.add('in');
    hideTimer = setTimeout(function () {
      toast.classList.add('out');
      hideTimer = setTimeout(function () { toast.hidden = true; }, 220);
    }, 1800);
  }

  function copyText(text) {
    if (navigator.clipboard && window.isSecureContext) {
      return navigator.clipboard.writeText(text);
    }
    return new Promise(function (resolve, reject) {
      var area = document.createElement('textarea');
      area.value = text;
      area.setAttribute('readonly', '');
      area.style.position = 'fixed';
      area.style.opacity = '0';
      document.body.appendChild(area);
      area.select();
      var done = false;
      try { done = document.execCommand('copy'); } catch (e) { done = false; }
      document.body.removeChild(area);
      if (done) resolve(); else reject(new Error('copy failed'));
    });
  }

  document.querySelectorAll('[data-copy]').forEach(function (button) {
    button.addEventListener('click', function () {
      var source = document.getElementById(button.getAttribute('data-copy'));
      if (!source) return;
      copyText(source.textContent.trim() + '\n').then(
        function () { notify('Copied', true); },
        function () { notify('Couldn’t copy. Select the text instead.', false); }
      );
    });
  });
})();

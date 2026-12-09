// Inlay landing page: page texture, the hero demo, the Annotate tabs, and Copy on the command sample.
// Everything here is an enhancement; the page reads fine without it.
(function () {
  'use strict';

  var root = document.documentElement;
  var darkQuery = window.matchMedia('(prefers-color-scheme: dark)');
  var calmQuery = window.matchMedia('(prefers-reduced-motion: reduce)');

  function onChange(query, fn) {
    if (query.addEventListener) query.addEventListener('change', fn);
    else if (query.addListener) query.addListener(fn);
  }

  // ---------- Texture: halftone fields drawn once, and a grain tile ----------

  function smooth(a, b, x) {
    var t = Math.min(1, Math.max(0, (x - a) / (b - a)));
    return t * t * (3 - 2 * t);
  }

  function lattice(x, y) {
    var n = Math.sin(x * 127.1 + y * 311.7) * 43758.5453;
    return n - Math.floor(n);
  }

  // Soft value noise, so a field's edge reads as a cloud and not a ruler-drawn gradient.
  function noise(x, y) {
    var xi = Math.floor(x), yi = Math.floor(y);
    var xf = x - xi, yf = y - yi;
    var u = xf * xf * (3 - 2 * xf), v = yf * yf * (3 - 2 * yf);
    var a = lattice(xi, yi), b = lattice(xi + 1, yi);
    var c = lattice(xi, yi + 1), d = lattice(xi + 1, yi + 1);
    return a + (b - a) * u + (c - a) * v + (a - b - c + d) * u * v;
  }

  var FIELDS = {
    // Dense in the top corners, clear behind the headline, gone by the product shot.
    hero: function (u, v, w) {
      var off = Math.abs(u - 0.5);
      var side = w < 760 ? smooth(0.36, 0.5, off) * 0.5 : smooth(0.2, 0.5, off);
      var down = 1 - smooth(0.18, 1, v);
      var band = (1 - smooth(0, 0.22, v)) * (0.12 + off * 0.7);
      return Math.max(side * down, band);
    },
    // Grows out of the page edge beside a section heading.
    side: function (u, v) {
      var dy = (v - 0.5) / 0.5;
      return 1 - smooth(0.08, 1, Math.sqrt(u * u + dy * dy));
    }
  };

  // Draws one field off-screen and hands it to the element as a mask, so the dots take the
  // page's ink colour in either theme and the browser can drop the bitmap when it scrolls away.
  function renderField(el) {
    var field = FIELDS[el.getAttribute('data-field')];
    var seed = Number(el.getAttribute('data-seed')) || 1;
    var w = el.clientWidth, h = el.clientHeight;
    if (!field || !w || !h) return;
    var dpr = Math.min(window.devicePixelRatio || 1, 2);
    var canvas = document.createElement('canvas');
    canvas.width = Math.round(w * dpr);
    canvas.height = Math.round(h * dpr);
    var ctx = canvas.getContext('2d');
    if (!ctx) return;
    ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
    ctx.fillStyle = '#000';
    ctx.beginPath();
    // A 45-degree screen: every other row is shifted by one step.
    var step = 5.5, maxRadius = 2.55, row = 0;
    for (var y = 0; y <= h + step; y += step, row++) {
      for (var x = (row % 2) * step; x <= w + step; x += step * 2) {
        var tone = field(x / w, y / h, w, h);
        if (tone <= 0) continue;
        tone *= 0.5 + noise(x * 0.006 + seed * 13.1, y * 0.006 + seed * 7.7);
        if (tone > 1) tone = 1;
        var r = maxRadius * Math.sqrt(tone);
        if (r < 0.42) continue;
        ctx.moveTo(x + r, y);
        ctx.arc(x, y, r, 0, 6.2832);
      }
    }
    ctx.fill();

    function apply(url, isBlob) {
      var old = el.htUrl;
      el.style.webkitMaskImage = el.style.maskImage = 'url(' + url + ')';
      el.classList.add('on');
      if (old) URL.revokeObjectURL(old);
      el.htUrl = isBlob ? url : '';
    }
    if (canvas.toBlob && window.URL && URL.createObjectURL) {
      canvas.toBlob(function (blob) { if (blob) apply(URL.createObjectURL(blob), true); }, 'image/png');
    } else {
      apply(canvas.toDataURL('image/png'), false);
    }
  }

  function addField(parent, className, field, seed) {
    if (!parent) return null;
    var el = document.createElement('div');
    el.className = 'ht ' + className;
    el.setAttribute('data-field', field);
    el.setAttribute('data-seed', seed);
    el.setAttribute('aria-hidden', 'true');
    parent.insertBefore(el, parent.firstChild);
    return el;
  }

  function grainTile(shade, strength) {
    var size = 128 * Math.min(2, Math.ceil(window.devicePixelRatio || 1));
    var canvas = document.createElement('canvas');
    canvas.width = canvas.height = size;
    var ctx = canvas.getContext('2d');
    if (!ctx) return '';
    var image = ctx.createImageData(size, size);
    var data = image.data;
    for (var i = 0; i < data.length; i += 4) {
      data[i] = data[i + 1] = data[i + 2] = shade;
      data[i + 3] = Math.random() < 0.5 ? 0 : Math.random() * strength;
    }
    ctx.putImageData(image, 0, 0);
    return 'url(' + canvas.toDataURL('image/png') + ')';
  }

  (function texture() {
    if (!document.createElement('canvas').getContext) return;
    try {
      root.style.setProperty('--grain-light', grainTile(0, 18));
      root.style.setProperty('--grain-dark', grainTile(255, 12));
    } catch (e) { /* a plain page is fine */ }

    var main = document.getElementById('main');
    var closing = document.querySelector('.closing');
    var fields = [
      addField(main, 'ht-hero', 'hero', 1),
      addField(document.getElementById('features'), 'ht-side', 'side', 2),
      addField(document.getElementById('agents'), 'ht-side ht-right', 'side', 3),
      addField(document.getElementById('light'), 'ht-side', 'side', 4),
      addField(document.getElementById('install'), 'ht-side ht-right', 'side', 5),
      addField(closing, 'ht-side ht-close', 'side', 6),
      addField(closing, 'ht-side ht-close ht-right', 'side', 7)
    ].filter(Boolean);

    function drawAll() { fields.forEach(renderField); }
    drawAll();

    var lastWidth = window.innerWidth, timer = 0;
    window.addEventListener('resize', function () {
      if (window.innerWidth === lastWidth) return;
      lastWidth = window.innerWidth;
      clearTimeout(timer);
      timer = setTimeout(drawAll, 160);
    });
  })();

  // ---------- Hero demo: the still stays until the video has a frame to show ----------

  (function demo() {
    var frame = document.getElementById('demo');
    var toggle = document.getElementById('demo-toggle');
    if (!frame || !toggle) return;
    var stage = frame.parentNode;
    var toggleIcon = toggle.querySelector('use');
    var toggleText = toggle.querySelector('span');
    var video = null, pending = null;
    var inView = false;
    var wantsPlay = !calmQuery.matches; // with reduced motion, nothing plays until asked

    function label() {
      var paused = !video || video.paused;
      toggleText.textContent = paused ? 'Play' : 'Pause';
      toggleIcon.setAttribute('href', paused ? '#i-play' : '#i-pause');
    }

    function sync() {
      if (!video) return;
      if (wantsPlay && inView && !document.hidden) {
        var el = video;
        var playing = el.play();
        // Autoplay can be refused (low power mode, for one): the still and a Play button remain.
        // Only that refusal counts. A play() cut short by our own pause (scrolled away, tab
        // hidden) rejects with AbortError and must not stop it resuming; nor may a stale
        // promise from a video that was replaced (colour scheme changed) touch the new one.
        if (playing && playing.catch) playing.catch(function (err) {
          if (el !== video || !err || err.name !== 'NotAllowedError') return;
          wantsPlay = false;
          label();
        });
      } else {
        video.pause();
      }
    }

    function mount(el) {
      video = el;
      frame.appendChild(el);
      toggle.hidden = false;
      el.addEventListener('playing', function () {
        if (video === el) stage.classList.add('has-video');
        label();
      });
      el.addEventListener('pause', label);
      label();
      sync();
    }

    function unmount() {
      if (video && video.parentNode) video.parentNode.removeChild(video);
      video = null;
      stage.classList.remove('has-video');
      toggle.hidden = true;
    }

    function load() {
      var data = frame.dataset;
      var list = (darkQuery.matches ? [data.videoDark, data.videoLight] : [data.videoLight]).filter(Boolean);
      var attempt = pending = {};
      unmount();

      (function next() {
        if (attempt !== pending) return;
        var src = list.shift();
        if (!src) return;
        var el = document.createElement('video');
        el.muted = true;
        el.defaultMuted = true;
        el.loop = true;
        el.playsInline = true;
        el.setAttribute('muted', '');
        el.setAttribute('playsinline', '');
        el.preload = 'metadata';
        el.setAttribute('aria-label', data.label || 'A short demo of Inlay');
        var settled = false;
        el.addEventListener('loadedmetadata', function () {
          if (settled || attempt !== pending) return;
          settled = true;
          mount(el);
        });
        el.addEventListener('error', function () {
          if (settled) return;
          settled = true;
          next();
        });
        el.src = src;
      })();
    }

    toggle.addEventListener('click', function () {
      if (!video) return;
      wantsPlay = video.paused;
      sync();
    });

    if ('IntersectionObserver' in window) {
      new IntersectionObserver(function (entries) {
        inView = entries[entries.length - 1].isIntersecting;
        sync();
      }, { threshold: 0.2 }).observe(frame);
    } else {
      inView = true;
    }
    document.addEventListener('visibilitychange', sync);
    onChange(calmQuery, function () {
      wantsPlay = !calmQuery.matches;
      sync();
    });
    onChange(darkQuery, load);
    load();
  })();

  // ---------- Tabs. Without this script every panel stays visible, one after another ----------

  function tabsIn(list) {
    return Array.prototype.slice.call(list.querySelectorAll('[role="tab"]'));
  }

  function selectTab(tab, byUser, focus) {
    var list = tab.closest('[role="tablist"]');
    if (!list) return;
    tabsIn(list).forEach(function (t) {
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

  document.querySelectorAll('[role="tablist"]').forEach(function (list) {
    list.addEventListener('click', function (e) {
      var tab = e.target.closest('[role="tab"]');
      if (tab) selectTab(tab, true, false);
    });
    list.addEventListener('keydown', function (e) {
      var tabs = tabsIn(list);
      var i = tabs.indexOf(e.target.closest('[role="tab"]'));
      if (i < 0) return;
      var next = null;
      if (e.key === 'ArrowRight') next = tabs[(i + 1) % tabs.length];
      else if (e.key === 'ArrowLeft') next = tabs[(i - 1 + tabs.length) % tabs.length];
      else if (e.key === 'Home') next = tabs[0];
      else if (e.key === 'End') next = tabs[tabs.length - 1];
      if (next) { e.preventDefault(); selectTab(next, true, true); }
    });
    var first = list.querySelector('[aria-selected="true"]') || tabsIn(list)[0];
    if (first) selectTab(first, false, false);
  });

  // ---------- The page's own notice, in the shape of Inlay's ----------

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

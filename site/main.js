// Inlay landing page: texture, the top bar, the hero demo, tabs, example sessions, reveals, the FAQ and Copy.
// Everything here is an enhancement; the page reads fine without it. Scroll work is one passive
// listener that only reads scrollY and toggles classes; everything else waits on observers.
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
    },
    // A strip across the whole page for the demo to rest on, lighter where the demo covers it.
    shelf: function (u, v) {
      var across = 0.6 + 0.4 * smooth(0.1, 0.5, Math.abs(u - 0.5));
      return smooth(0, 0.3, v) * (1 - smooth(0.6, 1, v)) * across;
    },
    // Dense in the top right corner of a band.
    corner: function (u, v) {
      var dx = 1 - u;
      return 1 - smooth(0.04, 1, Math.sqrt(dx * dx * 0.8 + v * v * 1.25));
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

    var agents = document.getElementById('agents');
    var fields = [
      addField(document.getElementById('main'), 'ht-hero', 'hero', 1),
      addField(document.querySelector('.stage'), 'ht-shelf', 'shelf', 2),
      addField(agents, 'ht-band', 'corner', 3),
      addField(agents, 'ht-band ht-low', 'corner', 4),
      addField(document.getElementById('light'), 'ht-side ht-right', 'side', 5),
      addField(document.getElementById('questions'), 'ht-side', 'side', 6)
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

  // ---------- Top bar: condenses once the page moves, steps aside on a fast scroll down,
  // returns on any scroll up, and marks the section being read ----------

  (function topBar() {
    var bar = document.getElementById('bar');
    var links = document.getElementById('bar-links');
    var menu = document.getElementById('bar-menu');
    if (!bar || !links) return;
    var anchors = Array.prototype.slice.call(links.querySelectorAll('a[href^="#"]'));
    var phone = window.matchMedia('(max-width: 720px)');
    var current = null;
    var holdUntil = 0; // while a link's own scroll is running, the bar stays

    // The menu, on phones.
    function show() { bar.classList.remove('is-hidden'); }
    function focusInBar() { return bar.contains(document.activeElement); }
    function setMenu(open) {
      bar.classList.toggle('menu-open', open);
      if (menu) menu.setAttribute('aria-expanded', open ? 'true' : 'false');
      if (open) show();
    }
    function menuOpen() { return bar.classList.contains('menu-open'); }
    if (menu) {
      menu.hidden = false;
      menu.addEventListener('click', function () { setMenu(!menuOpen()); });
      document.addEventListener('click', function (e) {
        if (menuOpen() && !bar.contains(e.target)) setMenu(false);
      });
      document.addEventListener('keydown', function (e) {
        if (e.key === 'Escape' && menuOpen()) { setMenu(false); menu.focus(); }
      });
      links.addEventListener('click', function (e) {
        if (e.target.closest('a')) setMenu(false);
      });
      // Tabbing on past the menu closes it behind you.
      bar.addEventListener('focusout', function (e) {
        if (menuOpen() && e.relatedTarget && !bar.contains(e.relatedTarget)) setMenu(false);
      });
      onChange(phone, function () { setMenu(false); measure(); });
    }

    // The sliding pill. Link positions are read here, never while scrolling.
    var spans = [], total = 0;
    function measure() {
      total = links.offsetWidth;
      spans = anchors.map(function (a) { return [a.offsetLeft, a.offsetWidth]; });
      place();
    }
    function place() {
      var i = anchors.indexOf(current);
      if (i < 0 || !spans[i] || !total) { links.classList.remove('has-current'); return; }
      links.style.setProperty('--l', spans[i][0] + 'px');
      links.style.setProperty('--r', (total - spans[i][0] - spans[i][1]) + 'px');
      links.classList.add('has-current');
    }
    function setCurrent(anchor) {
      if (anchor === current) return;
      current = anchor;
      anchors.forEach(function (a) {
        if (a === anchor) a.setAttribute('aria-current', 'location');
        else a.removeAttribute('aria-current');
      });
      place();
    }
    measure();

    // Which section sits under a line 40% down the window. The margins are worked out in
    // pixels from the window's height (a percentage may be taken from its width instead),
    // so the observer is rebuilt whenever that height changes.
    var spy = null;
    function watchSections() {
      if (!('IntersectionObserver' in window)) return;
      if (spy) spy.disconnect();
      var byId = {};
      anchors.forEach(function (a) { byId[a.getAttribute('href').slice(1)] = a; });
      var sections = Array.prototype.slice.call(document.querySelectorAll('main > section'));
      var seen = sections.map(function () { return false; });
      var height = window.innerHeight;
      var line = Math.round(height * 0.4);
      spy = new IntersectionObserver(function (entries) {
        entries.forEach(function (entry) {
          seen[sections.indexOf(entry.target)] = entry.isIntersecting;
        });
        var at = seen.lastIndexOf(true);
        if (at >= 0) setCurrent(byId[sections[at].id] || null); // between sections, keep the last
      }, { rootMargin: '-' + line + 'px 0px -' + Math.max(height - line - 1, 0) + 'px 0px' });
      sections.forEach(function (section) { spy.observe(section); });
    }
    watchSections();

    var resizeTimer = 0, lastHeight = window.innerHeight;
    window.addEventListener('resize', function () {
      clearTimeout(resizeTimer);
      resizeTimer = setTimeout(function () {
        measure();
        if (window.innerHeight !== lastHeight) {
          lastHeight = window.innerHeight;
          watchSections();
        }
      }, 150);
    });

    // Scrolling: one frame-paced read of scrollY, class changes only.
    var lastY = window.scrollY, lastT = 0, down = 0, queued = false;
    function frame(now) {
      queued = false;
      var y = window.scrollY;
      var dy = y - lastY;
      var dt = Math.max(now - lastT, 1);
      lastY = y;
      lastT = now;
      bar.classList.toggle('is-scrolled', y > 24);
      // Showing always wins: near the top, on any move up, with the menu open, with focus
      // inside, and while a link's own scroll runs.
      if (y < 200 || dy < 0 || menuOpen() || focusInBar() || now < holdUntil) {
        down = 0;
        show();
        return;
      }
      // Only hiding needs a sustained, quick scroll down. After a pause, or a jump (a restored
      // position, a hash), the distance starts again and this frame's speed is not trusted.
      if (dt > 250) { down = 0; return; }
      down += dy;
      if (down > 140 && dy / dt > 0.9) bar.classList.add('is-hidden');
    }
    window.addEventListener('scroll', function () {
      if (queued) return;
      queued = true;
      requestAnimationFrame(frame);
    }, { passive: true });
    frame(0);

    // A focused control is never left off-screen.
    bar.addEventListener('focusin', show);

    document.addEventListener('click', function (e) {
      var link = e.target.closest && e.target.closest('a[href^="#"]');
      if (!link) return;
      holdUntil = performance.now() + 1500;
      show();
      // A link pressed with a pointer gives its focus up, so the bar is free to step aside
      // again later; one pressed from the keyboard keeps it, and the bar stays with it.
      if (e.detail > 0 && bar.contains(link)) link.blur();
    });
  })();

  // ---------- Reveals: pieces rise into place as they are reached. Anything already on
  // screen is left alone, and nothing is hidden unless this code is running ----------

  (function reveals() {
    if (calmQuery.matches || !('IntersectionObserver' in window)) return;
    var items = Array.prototype.slice.call(document.querySelectorAll('[data-reveal]'));
    var limit = window.innerHeight * 0.96;
    var waiting = items.filter(function (el) {
      if (el.getBoundingClientRect().top < limit) { el.removeAttribute('data-reveal'); return false; }
      return true;
    });
    if (!waiting.length) return;
    root.classList.add('motion');

    function settle(el) {
      el.removeAttribute('data-reveal');
      el.classList.remove('is-in');
      el.style.removeProperty('--i');
    }
    var watcher = new IntersectionObserver(function (entries) {
      var order = 0; // pieces arriving together follow one another
      entries.forEach(function (entry) {
        var el = entry.target;
        if (!entry.isIntersecting && entry.boundingClientRect.top >= 0) return;
        watcher.unobserve(el);
        el.style.setProperty('--i', Math.min(order++, 8));
        el.classList.add('is-in');
        setTimeout(settle, 1700, el);
      });
    }, { rootMargin: '0px 0px -7% 0px', threshold: 0.05 });
    waiting.forEach(function (el) { watcher.observe(el); });
  })();

  // ---------- The strip of modes and shortcuts: a still, wrapped list by default. With motion
  // allowed it scrolls slowly, pauses off-screen and on hover, and has its own Pause button ----------

  (function marquee() {
    var box = document.getElementById('marquee');
    var track = box && box.querySelector('.marquee-track');
    var toggle = document.getElementById('marquee-toggle');
    if (!track) return;
    var live = false, paused = false, watcher = null;

    function label() {
      if (!toggle) return;
      toggle.querySelector('span').textContent = paused ? 'Play' : 'Pause';
      toggle.querySelector('use').setAttribute('href', paused ? '#i-play' : '#i-pause');
      toggle.setAttribute('aria-label', paused ? 'Play the moving strip' : 'Pause the moving strip');
    }

    function stop() {
      Array.prototype.slice.call(track.querySelectorAll('[aria-hidden="true"]')).forEach(function (copy) {
        track.removeChild(copy);
      });
      box.classList.remove('is-live', 'is-off');
      if (toggle) toggle.hidden = true;
      if (watcher) { watcher.disconnect(); watcher = null; }
      live = false;
    }

    function start() {
      stop();
      if (calmQuery.matches) return;
      var items = Array.prototype.slice.call(track.children);
      box.classList.add('is-live');
      var width = track.scrollWidth;
      if (!width) { box.classList.remove('is-live'); return; }
      var copies = Math.max(2, Math.ceil(window.innerWidth / width) + 1);
      for (var c = 1; c < copies; c++) {
        items.forEach(function (item) {
          var copy = item.cloneNode(true);
          copy.setAttribute('aria-hidden', 'true');
          track.appendChild(copy);
        });
      }
      box.style.setProperty('--marquee-x', (-100 / copies) + '%');
      box.style.setProperty('--marquee-s', Math.round(width / 38) + 's');
      live = true;
      if (toggle) { toggle.hidden = false; label(); }
      if ('IntersectionObserver' in window) {
        watcher = new IntersectionObserver(function (entries) {
          box.classList.toggle('is-off', !entries[entries.length - 1].isIntersecting);
        });
        watcher.observe(box);
      }
    }

    if (toggle) {
      toggle.addEventListener('click', function () {
        paused = !paused;
        box.classList.toggle('is-paused', paused);
        label();
      });
    }
    onChange(calmQuery, start); // stops, and starts again only if motion is allowed
    var lastWidth = window.innerWidth, timer = 0;
    window.addEventListener('resize', function () {
      if (window.innerWidth === lastWidth) return;
      lastWidth = window.innerWidth;
      clearTimeout(timer);
      timer = setTimeout(function () { if (live) start(); }, 200);
    });
    start();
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
      if (on && byUser) replay(panel);
    });
    slideTo(list, tab);
    if (focus) tab.focus();
  }

  // An example session plays its checklist again each time it is shown.
  function replay(panel) {
    if (!panel.classList.contains('session')) return;
    panel.classList.remove('play');
    void panel.offsetWidth;
    panel.classList.add('play');
  }

  // The pill behind the selected tab (the same trick as the top bar's).
  function slideTo(list, tab) {
    if (!list.querySelector('.tab-ind') || !list.offsetWidth) return;
    list.style.setProperty('--l', tab.offsetLeft + 'px');
    list.style.setProperty('--r', (list.offsetWidth - tab.offsetLeft - tab.offsetWidth) + 'px');
    list.classList.add('has-ind');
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
    var tabTimer = 0;
    window.addEventListener('resize', function () {
      clearTimeout(tabTimer);
      tabTimer = setTimeout(function () {
        var on = list.querySelector('[aria-selected="true"]');
        if (on) slideTo(list, on);
      }, 150);
    });
  });

  // ---------- The first example session plays when it is first seen ----------

  (function sessions() {
    var box = document.getElementById('sessions');
    if (!box || !('IntersectionObserver' in window)) return;
    var watcher = new IntersectionObserver(function (entries) {
      if (!entries[entries.length - 1].isIntersecting) return;
      watcher.disconnect();
      var shown = box.querySelector('.session:not([hidden])');
      if (shown) replay(shown);
    }, { threshold: 0.3 });
    watcher.observe(box);
  })();

  // ---------- The download button's arrow: one drop-and-return per visit (styles.css plays it,
  // and only when motion is welcome). A visit that starts mid-drop doesn't restart it ----------

  (function downloadArrow() {
    Array.prototype.forEach.call(document.querySelectorAll('.btn-primary'), function (btn) {
      var tile = btn.querySelector('.btn-inlay');
      if (!tile) return;
      function play() {
        if (calmQuery.matches || btn.classList.contains('is-dl')) return;
        btn.classList.add('is-dl');
      }
      btn.addEventListener('pointerenter', function (e) { if (e.pointerType === 'mouse') play(); });
      btn.addEventListener('focus', function () { if (btn.matches(':focus-visible')) play(); });
      tile.addEventListener('animationend', function (e) {
        if (e.target === tile) btn.classList.remove('is-dl');
      });
    });
  })();

  // ---------- The agent's name in the hero: a few turns through the names, then it rests.
  // It holds still while pointed at or focused, and never moves under reduced motion ----------

  (function rotator() {
    var box = document.getElementById('rot');
    if (!box) return;
    var items = Array.prototype.slice.call(box.children);
    if (items.length < 2) return;
    var link = box.closest('a');
    var at = 0, turns = 0, timer = 0;
    var hovered = false, focused = false; // either one holds the name still
    var TURNS = 3;

    // The pill fits the name it shows. The names share one grid cell, so each is measured by its
    // contents (the logo and the text), not its box, which the cell may stretch; the pill's
    // padding and border are added back since the page sizes boxes by their border.
    var range = document.createRange();
    function fit(item) {
      var style = getComputedStyle(box);
      var extra = parseFloat(style.paddingLeft) + parseFloat(style.paddingRight) +
        parseFloat(style.borderLeftWidth) + parseFloat(style.borderRightWidth);
      range.selectNodeContents(item);
      box.style.width = Math.ceil(range.getBoundingClientRect().width + extra) + 'px';
    }
    function refit() { fit(items[at]); }

    function step() {
      if (hovered || focused || document.hidden) return;
      var from = items[at];
      at = (at + 1) % items.length;
      var to = items[at];
      from.classList.remove('is-on');
      from.classList.add('is-out');
      to.classList.remove('is-out');
      to.classList.add('is-on');
      fit(to);
      setTimeout(function () { from.classList.remove('is-out'); }, 450);
      if (at === 0 && ++turns >= TURNS) stop();
    }
    function stop() { clearInterval(timer); timer = 0; }
    function start() {
      stop();
      if (calmQuery.matches || turns >= TURNS) return;
      timer = setInterval(step, 1400);
    }
    function rest() { // back to the first name, at once
      stop();
      items.forEach(function (item, i) {
        item.classList.remove('is-out');
        item.classList.toggle('is-on', i === 0);
      });
      at = 0;
      refit();
    }
    if (link) {
      link.addEventListener('mouseenter', function () { hovered = true; });
      link.addEventListener('mouseleave', function () { hovered = false; });
      link.addEventListener('focusin', function () { focused = true; });
      link.addEventListener('focusout', function () { focused = false; });
    }
    onChange(calmQuery, function () { if (calmQuery.matches) rest(); else start(); });
    // Widths change once the web fonts arrive and when text zoom changes the layout.
    refit();
    if (document.fonts && document.fonts.ready) document.fonts.ready.then(refit);
    window.addEventListener('resize', refit, { passive: true });
    start();
  })();

  // ---------- Rows that scroll sideways on small screens. While a row overflows it is a named,
  // focusable region, so the arrow keys scroll it; when everything fits it is left alone and
  // the tab order is unchanged ----------

  (function scrollers() {
    var rows = Array.prototype.slice.call(document.querySelectorAll('.scroller'));
    if (!rows.length) return;

    function edges(row) {
      row.classList.toggle('at-start', row.scrollLeft <= 2);
      row.classList.toggle('at-end', row.scrollLeft + row.clientWidth >= row.scrollWidth - 2);
    }
    function check(row) {
      var overflows = row.scrollWidth > row.clientWidth + 1;
      row.classList.toggle('can-scroll', overflows);
      if (overflows) {
        row.tabIndex = 0;
        row.setAttribute('role', 'region');
        row.setAttribute('aria-label', row.getAttribute('data-label') || 'Scrolls sideways');
        edges(row);
      } else {
        row.removeAttribute('tabindex');
        row.removeAttribute('role');
        row.removeAttribute('aria-label');
      }
    }
    rows.forEach(function (row) {
      var queued = false;
      row.addEventListener('scroll', function () {
        if (queued) return;
        queued = true;
        requestAnimationFrame(function () { queued = false; edges(row); });
      }, { passive: true });
      check(row);
    });
    var timer = 0;
    function recheck() {
      clearTimeout(timer);
      timer = setTimeout(function () { rows.forEach(check); }, 150);
    }
    window.addEventListener('resize', recheck);
    window.addEventListener('load', recheck);
  })();

  // ---------- Questions open and close at the toast's pace ----------

  (function questions() {
    if (!Element.prototype.animate) return;
    var EASE = 'cubic-bezier(0.2, 0.9, 0.25, 1)';
    document.querySelectorAll('.faq details').forEach(function (item) {
      var summary = item.querySelector('summary');
      var body = item.querySelector('.faq-a');
      if (!summary || !body) return;
      var running = null;
      summary.addEventListener('click', function (e) {
        if (calmQuery.matches) return; // the browser's own instant toggle
        e.preventDefault();
        var opening = !item.open || item.classList.contains('is-closing');
        // Start from wherever the answer is now: mid-way if it was still moving, otherwise
        // fully closed or fully open. Read before the running animation is cancelled.
        var fromHeight = opening ? 0 : body.offsetHeight;
        var fromOpacity = opening ? 0 : 1;
        if (running) {
          fromHeight = body.getBoundingClientRect().height;
          fromOpacity = parseFloat(getComputedStyle(body).opacity);
          if (isNaN(fromOpacity)) fromOpacity = opening ? 0 : 1;
          running.cancel();
          running = null;
        }
        if (opening) {
          item.classList.remove('is-closing');
          item.open = true;
          running = body.animate(
            [{ height: fromHeight + 'px', opacity: fromOpacity }, { height: body.scrollHeight + 'px', opacity: 1 }],
            { duration: 340, easing: EASE });
          running.onfinish = function () { running = null; };
        } else {
          item.classList.add('is-closing');
          running = body.animate(
            [{ height: fromHeight + 'px', opacity: fromOpacity }, { height: '0px', opacity: 0 }],
            { duration: 260, easing: EASE });
          running.onfinish = function () {
            item.open = false;
            item.classList.remove('is-closing');
            running = null;
          };
        }
      });
    });
  })();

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
      copyText(source.textContent.trim()).then(
        function () {
          notify('Copied', true);
          var label = button.getAttribute('data-label') || button.textContent;
          button.setAttribute('data-label', label);
          button.textContent = 'Copied';
          button.classList.add('done');
          clearTimeout(button.resetTimer);
          button.resetTimer = setTimeout(function () {
            button.textContent = label;
            button.classList.remove('done');
          }, 1800);
        },
        function () { notify('Couldn’t copy. Select the text instead.', false); }
      );
    });
  });

  // ---------- The hero icon takes a screenshot of itself: press, flash, corners, its real size
  // in pixels beside it, and the notice. Under reduced motion only the notice shows ----------

  (function iconSnap() {
    var button = document.querySelector('.icon-snap');
    if (!button) return;
    var img = button.querySelector('img');
    var size = button.querySelector('.snap-size');
    var done = 0;
    button.addEventListener('click', function () {
      var px = Math.round(img.getBoundingClientRect().width * (window.devicePixelRatio || 1));
      size.textContent = px + ' \u00d7 ' + px;
      notify('Captured', true);
      if (calmQuery.matches) return;
      button.classList.remove('is-snap');
      void button.offsetWidth; // restart when clicked again mid-way
      button.classList.add('is-snap');
      clearTimeout(done);
      done = setTimeout(function () { button.classList.remove('is-snap'); }, 1700);
    });
  })();

  // ---------- "Install with your agent": copies the install prompt kept in the page ----------

  document.querySelectorAll('[data-agent-prompt]').forEach(function (button) {
    var source = document.getElementById(button.getAttribute('data-agent-prompt'));
    if (!source) return;
    var reset = 0;
    button.addEventListener('click', function () {
      copyText(source.textContent.trim()).then(
        function () {
          notify('Copied. Paste it into your agent.', true);
          button.classList.add('is-copied');
          clearTimeout(reset);
          reset = setTimeout(function () { button.classList.remove('is-copied'); }, 2400);
        },
        function () { notify('Couldn’t copy. Try again.', false); }
      );
    });
  });
})();

// Stop Scroll: lokalny skrypt aplikacji (nie jest pobierany z sieci).
// Z repo przychodzą tylko dane: STOPSCROLL_DATA = { css, rules } z services.json i plików CSS.
(() => {
  const data = STOPSCROLL_DATA;
  const HIDDEN = 'data-stopscroll-hidden';
  const DAY = 864e5;

  const sheet = new CSSStyleSheet();
  sheet.replaceSync(`[${HIDDEN}] { display: none !important; }\n` + data.css);
  const addSheet = () => {
    if (!document.adoptedStyleSheets.includes(sheet)) document.adoptedStyleSheets = [...document.adoptedStyleSheets, sheet];
  };

  const hide = (el) => el.setAttribute(HIDDEN, '');
  const has = (el, item) => el.matches(item) || el.querySelector(item) !== null;

  // Ukrywa wszystko, co stoi za el na stronie (aż do <main>), razem z kółkiem doczytywania.
  // Ukryte kółko nie jest widoczne, więc strona przestaje doczytywać kolejne posty.
  const hideAfter = (el, root) => {
    for (let n = el; n && n !== root; n = n.parentElement)
      for (let s = n.nextElementSibling; s; s = s.nextElementSibling) hide(s);
  };

  const isOld = (el, days, now) => {
    const t = el.querySelector('time[datetime]');
    const when = t ? Date.parse(t.getAttribute('datetime')) : NaN;
    return now - when > days * DAY; // brak daty (NaN) = nie ukrywaj
  };

  // Elementy z dokładnie takim napisem. Łapie też napis pocięty na kawałki
  // (<span>Spon</span><span>sorowane</span>), sprawdzając krótki tekst 2 poziomy wyżej.
  const textNodes = (root, texts) => {
    const wanted = texts.map((t) => t.toLowerCase());
    const found = new Set();
    const walk = root.ownerDocument.createTreeWalker(root, NodeFilter.SHOW_TEXT);
    for (let t; (t = walk.nextNode()); ) {
      if (wanted.includes(t.data.trim().toLowerCase())) {
        found.add(t.parentElement);
        continue;
      }
      for (let e = t.parentElement, i = 0; e && e !== root && i < 3; e = e.parentElement, i++) {
        const s = e.textContent.trim().toLowerCase();
        if (s.length > 40) break;
        if (wanted.includes(s)) {
          found.add(e);
          break;
        }
      }
    }
    return [...found];
  };

  // path = ścieżka + zapytanie, np. "/?variant=following". Zwraca liczbę ukrytych elementów (do testu).
  function apply(path, doc, now) {
    const html = doc.documentElement;
    html.setAttribute('data-stopscroll-path', path); // CSS z repo może celować w konkretne strony
    doc.querySelectorAll(`[${HIDDEN}]`).forEach((el) => el.removeAttribute(HIDDEN));
    let cut = false;
    const root = doc.querySelector('main');
    if (root) {
      for (const rule of data.rules) {
        if (!new RegExp(rule.paths).test(path)) continue;
        const item = rule.item || 'article';
        const items = [...root.querySelectorAll(item)];
        if (!items.length) continue; // strona jeszcze się nie załadowała
        if (rule.olderThanDays) {
          const old = items.filter((el) => isOld(el, rule.olderThanDays, now));
          old.forEach(hide);
          if (rule.cut && old.length) {
            hideAfter(old[0], root);
            cut = true;
          }
        }
        if (rule.keepFirst) hideAfter(items[0], root);
        if (rule.itemsWithText) textNodes(root, rule.itemsWithText).forEach((el) => {
          const it = el.closest(item);
          if (it) hide(it);
        });
        if (rule.blocksWithText) textNodes(root, rule.blocksWithText).forEach((el) => {
          if (el === root || el.closest(item)) return;
          let block = el;
          while (block.parentElement !== root && !has(block.parentElement, item)) block = block.parentElement;
          hide(block);
        });
      }
    }
    html.toggleAttribute('data-stopscroll-cut', cut);
    return doc.querySelectorAll(`[${HIDDEN}]`).length;
  }

  // Autoodtwarzanie następnego: strona sama przeszła z jednego filmu (paths, grupa 1 = id) na inny,
  // a palec nie dotknął ekranu od 4 s. Wtedy wracamy do poprzedniego.
  const TOUCH_MS = 4000;
  function isAutoNext(prev, path, sinceTouch) {
    if (sinceTouch < TOUCH_MS) return false;
    return data.rules.some((rule) => {
      if (!rule.noAutoNext) return false;
      const re = new RegExp(rule.paths);
      const a = re.exec(prev), b = re.exec(path);
      return !!a && !!b && (a[1] ?? a[0]) !== (b[1] ?? b[0]);
    });
  }

  if (data.test) {
    window.__stopscrollApply = apply;
    window.__stopscrollAutoNext = isAutoNext;
    return;
  }

  let lastTouch = 0;
  for (const type of ['pointerdown', 'touchstart', 'keydown'])
    addEventListener(type, () => (lastTouch = Date.now()), { capture: true, passive: true });

  addSheet();
  setInterval(addSheet, 1000);
  let queued = false;
  let prevPath = location.pathname + location.search;
  const run = () => {
    queued = false;
    addSheet();
    try {
      const path = location.pathname + location.search;
      if (path !== prevPath && isAutoNext(prevPath, path, Date.now() - lastTouch)) {
        history.back();
        return;
      }
      prevPath = path;
      apply(path, document, Date.now());
    } catch (e) {
      console.error('stop-scroll', e); // zła reguła z repo nie może zepsuć strony
    }
  };
  new MutationObserver(() => {
    if (!queued) {
      queued = true;
      requestAnimationFrame(run);
    }
  }).observe(document, { childList: true, subtree: true });
})();

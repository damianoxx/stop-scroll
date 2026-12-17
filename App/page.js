// Stop Scrolling: lokalny skrypt aplikacji (nie jest pobierany z sieci).
// Z repo przychodzą tylko dane: STOPSCROLL_DATA = { css, rules } z services.json i plików CSS.
(() => {
  const data = STOPSCROLL_DATA;
  const HIDDEN = 'data-stopscroll-hidden';
  const PATH = 'data-stopscroll-path';
  const CUT = 'data-stopscroll-cut';
  const DAY = 864e5;

  const sheet = new CSSStyleSheet();
  sheet.replaceSync(`[${HIDDEN}] { display: none !important; }\n` + data.css);
  const addSheet = () => {
    if (!document.adoptedStyleSheets.includes(sheet)) document.adoptedStyleSheets = [...document.adoptedStyleSheets, sheet];
  };

  // Atrybut zmieniamy tylko, gdy trzeba: każda zmiana to przeliczenie stylu (przy szybkim przewijaniu = czarny ekran).
  const hide = (el) => el.hasAttribute(HIDDEN) || el.setAttribute(HIDDEN, '');
  const has = (el, item) => el.matches(item) || el.querySelector(item) !== null;
  const regex = new Map();
  const re = (p) => regex.get(p) ?? regex.set(p, new RegExp(p)).get(p);

  // Ukrywa wszystko, co stoi za el na stronie (aż do root), razem z kółkiem doczytywania.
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

  // Jedno przejście po tekście strony dla wszystkich napisów naraz, z pominięciem już ukrytych części.
  // Łapie też napis pocięty na kawałki (<span>Spon</span><span>sorowane</span>): krótki tekst 2 poziomy wyżej.
  // skip = selektor części, do których nie zaglądamy (np. posty, gdy szukamy bloków poza postami).
  const textMatches = (root, wanted, skip) => {
    const found = new Map(); // element -> napis
    const walk = root.ownerDocument.createTreeWalker(root, NodeFilter.SHOW_ELEMENT | NodeFilter.SHOW_TEXT, {
      acceptNode: (n) =>
        n.nodeType === 1 && (n.hasAttribute(HIDDEN) || (skip && n.matches(skip)))
          ? NodeFilter.FILTER_REJECT
          : NodeFilter.FILTER_ACCEPT,
    });
    for (let n; (n = walk.nextNode()); ) {
      if (n.nodeType !== 3) continue;
      const own = n.data.trim().toLowerCase();
      if (!own || own.length > 40) continue;
      if (wanted.has(own)) {
        found.set(n.parentElement, own);
        continue;
      }
      for (let e = n.parentElement, i = 0; e && e !== root && i < 3 && e.childElementCount <= 8; e = e.parentElement, i++) {
        const s = e.textContent.trim().toLowerCase();
        if (s.length > 40) break;
        if (wanted.has(s)) {
          found.set(e, s);
          break;
        }
      }
    }
    return found;
  };
  const lower = (list) => new Set((list ?? []).map((t) => t.toLowerCase()));

  // Snap, którego przeglądarka nie może pokazać ("Otwórz aplikację mobilną, aby wyświetlić"): stuknięcie
  // otwiera oryginalną aplikację (np. snapchat://). Tylko sam adres aplikacji, nigdy strona internetowa.
  const marked = new WeakSet();
  const APP_URL = /^[a-z][a-z0-9+.-]*:\/\/$/;
  function markOpenApp(root, rule) {
    if (!APP_URL.test(rule.openAppURL || '') || /^https?:/i.test(rule.openAppURL)) return;
    for (const [el] of textMatches(root, lower(rule.openAppWithText))) {
      const target = (rule.openAppClosest && el.closest(rule.openAppClosest)) || el.parentElement || el;
      if (marked.has(target)) continue;
      marked.add(target);
      target.setAttribute('data-stopscroll-openapp', '');
      target.addEventListener('click', (e) => {
        e.preventDefault();
        e.stopPropagation();
        if (data.test) window.__stopscrollOpened = rule.openAppURL;
        else location.href = rule.openAppURL; // aplikacja zapyta, czy otworzyć poza nią
      }, true);
    }
  }

  // Posty już sprawdzone pod kątem napisów danej reguły (każdy raz, gdy jest gotowy). Nowa strona = od nowa.
  let checked = new Map(); // reguła -> WeakSet postów
  const checkedFor = (rule) => checked.get(rule) ?? checked.set(rule, new WeakSet()).get(rule);

  // path = ścieżka + zapytanie, np. "/?variant=following".
  function apply(path, doc, now) {
    const html = doc.documentElement;
    if (html.getAttribute(PATH) !== path) {
      html.setAttribute(PATH, path); // CSS z repo może celować w konkretne strony
      doc.querySelectorAll(`[${HIDDEN}]`).forEach((el) => el.removeAttribute(HIDDEN)); // nowa strona: od nowa
      checked = new Map();
    }
    let cut = false;
    const root = doc.querySelector('main') || doc.body; // wiadomości na Instagramie nie mają <main>
    const rules = data.rules.filter((r) => re(r.paths).test(path));
    if (root && rules.length) {
      for (const rule of rules) {
        if (rule.openAppWithText) markOpenApp(root, rule);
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
        // Przeglądarka filmów (np. Reel z wiadomości): pierwszy "slajd" zostaje, kolejne obok niego znikają.
        // Slajd = największy element wokół filmu, w którym jest tylko ten jeden film.
        if (rule.keepFirstSlide) {
          for (const it of items) {
            let slide = it;
            while (slide.parentElement && slide.parentElement !== root && slide.parentElement.querySelectorAll(item).length === 1)
              slide = slide.parentElement;
            if (rule.slideHas && !slide.querySelector(rule.slideHas)) continue; // np. zwykły film w czacie
            for (let s = slide.nextElementSibling; s; s = s.nextElementSibling) hide(s);
            break;
          }
        }
        if (rule.itemsWithText) {
          const want = lower(rule.itemsWithText);
          const done = checkedFor(rule);
          for (const it of items) {
            if (it.hasAttribute(HIDDEN) || done.has(it)) continue;
            if (textMatches(it, want).size) hide(it);
            else if (it.querySelector('time, header, a[href]')) done.add(it); // gotowy i czysty: więcej nie sprawdzamy
          }
        }
        if (rule.blocksWithText) {
          const want = lower(rule.blocksWithText);
          for (const [el] of textMatches(root, want, item)) {
            if (el === root || el.closest(item)) continue;
            let block = el;
            while (block.parentElement !== root && !has(block.parentElement, item)) block = block.parentElement;
            hide(block);
          }
        }
      }
    }
    if (html.hasAttribute(CUT) !== cut) html.toggleAttribute(CUT, cut);
  }

  // Autoodtwarzanie następnego: strona sama przeszła z jednego filmu (paths, grupa 1 = id) na inny,
  // a palec nie dotknął ekranu od 4 s. Wtedy wracamy do poprzedniego.
  const TOUCH_MS = 4000;
  function isAutoNext(prev, path, sinceTouch) {
    if (sinceTouch < TOUCH_MS) return false;
    return data.rules.some((rule) => {
      if (!rule.noAutoNext) return false;
      const a = re(rule.paths).exec(prev), b = re(rule.paths).exec(path);
      return !!a && !!b && (a[1] ?? a[0]) !== (b[1] ?? b[0]);
    });
  }

  // Snapchat Web zakłada, że navigator.serviceWorker istnieje (jest w Safari, nie ma we wbudowanej przeglądarce
  // aplikacji) i bez niego pada ("Coś poszło nie tak"). Atrapa nic nie robi: rejestracja się nie udaje,
  // "ready" nigdy nie nadchodzi, nasłuchiwanie jest puste.
  function stubServiceWorker(nav) {
    if ('serviceWorker' in nav) return;
    const stub = {
      controller: null,
      ready: new Promise(() => {}),
      oncontrollerchange: null,
      onmessage: null,
      onmessageerror: null,
      addEventListener() {},
      removeEventListener() {},
      dispatchEvent: () => false,
      startMessages() {},
      register: () => Promise.reject(new Error('Service workers are not available in this app')),
      getRegistration: () => Promise.resolve(undefined),
      getRegistrations: () => Promise.resolve([]),
    };
    Object.defineProperty(nav, 'serviceWorker', { value: stub, configurable: true });
  }

  // Snapchat Web: przeglądarka ma wyglądać jak komputer także od strony platformy (jak w wersji z widokiem
  // komputerowym, gdzie snapy się otwierały). Układ strony zostaje telefoniczny.
  function desktopPlatform(nav) {
    Object.defineProperty(nav, 'platform', { get: () => 'MacIntel', configurable: true });
  }

  if (data.test) {
    window.__stopscrollApply = apply;
    window.__stopscrollAutoNext = isAutoNext;
    window.__stopscrollStubSW = stubServiceWorker;
    window.__stopscrollDesktopPlatform = desktopPlatform;
    return;
  }
  if (data.stubServiceWorker) stubServiceWorker(navigator);
  if (data.desktopPlatform) desktopPlatform(navigator);

  let lastTouch = 0;
  let lastScroll = 0;
  for (const type of ['pointerdown', 'touchstart', 'keydown'])
    addEventListener(type, () => (lastTouch = Date.now()), { capture: true, passive: true });
  for (const type of ['scroll', 'touchmove'])
    addEventListener(type, () => (lastScroll = Date.now()), { capture: true, passive: true });

  addSheet();
  setInterval(addSheet, 1000);
  let prevPath = location.pathname + location.search;
  const run = () => {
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
  // Najwyżej co 250 ms i nigdy w trakcie przewijania: przeglądarka ma wtedy rysować, nie liczyć
  // (inaczej przy szybkim przewijaniu robi się czarny ekran). Rusza 200 ms po zatrzymaniu palca.
  const GAP = 250;
  const SCROLL_REST = 200;
  let timer = 0;
  let last = 0;
  const tick = () => {
    const sinceScroll = Date.now() - lastScroll;
    if (sinceScroll < SCROLL_REST) {
      timer = setTimeout(tick, SCROLL_REST - sinceScroll);
      return;
    }
    timer = 0;
    last = Date.now();
    run();
  };
  new MutationObserver(() => {
    if (!timer) timer = setTimeout(tick, Math.max(0, GAP - (Date.now() - last)));
  }).observe(document, { childList: true, subtree: true });
})();

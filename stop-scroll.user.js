// ==UserScript==
// @name         Stop Scroll
// @version      1.0
// @match        *://*.instagram.com/*
// @match        *://*.youtube.com/*
// @run-at       document-start
// @inject-into  content
// @grant        GM.xmlHttpRequest
// @grant        GM.getValue
// @grant        GM.setValue
// ==/UserScript==
(async () => {
  // Wklej tu adres "Raw" swojego pliku rules.css z GitHub Gist (bez długiego kodu rewizji).
  const RULES_URL = '';

  const BASE = `
    a[href="/reels/"],
    ytm-pivot-bar-item-renderer:has(.pivot-shorts),
    ytm-reel-shelf-renderer,
    ytm-rich-section-renderer:has(a[href^="/shorts/"]),
    grid-shelf-view-model:has(a[href^="/shorts/"]),
    ytm-video-with-context-renderer:has(a[href^="/shorts/"]) { display: none !important; }
  `;

  // Zwraca nowy adres albo null, gdy strona jest dozwolona.
  function target(host, path) {
    const ig = host.endsWith('instagram.com');
    const one = path.match(ig ? /^\/reels\/([\w-]+)\/?$/ : /^\/shorts\/([\w-]+)/);
    if (one) return ig ? `/p/${one[1]}/` : `/watch?v=${one[1]}`;
    return (ig ? /^\/reels(\/|$)/ : /^\/shorts\/?$/).test(path) ? '/' : null;
  }
  console.assert(target('www.instagram.com', '/reels/') === '/');
  console.assert(target('www.instagram.com', '/reels/Ab_1/') === '/p/Ab_1/');
  console.assert(target('www.instagram.com', '/reel/Ab_1/') === null);
  console.assert(target('m.youtube.com', '/shorts/x-9') === '/watch?v=x-9');
  console.assert(target('m.youtube.com', '/watch') === null);

  const guard = () => {
    const to = target(location.hostname, location.pathname);
    if (to) location.replace(to);
  };
  guard();
  setInterval(guard, 500); // obie strony zmieniają adres bez przeładowania

  const base = document.createElement('style');
  const extra = document.createElement('style');
  base.textContent = BASE;
  document.documentElement.append(base, extra);

  if (!RULES_URL) return;
  extra.textContent = await GM.getValue('css', '');
  GM.xmlHttpRequest({
    url: `${RULES_URL}?t=${Date.now()}`,
    onload: (r) => {
      if (r.status !== 200) return; // zostaje ostatnia dobra kopia
      extra.textContent = r.responseText;
      GM.setValue('css', r.responseText);
    },
  });
})();

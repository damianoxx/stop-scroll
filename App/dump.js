// Stop Scrolling: budowa strony do poprawiania reguł. Lokalny skrypt aplikacji.
// BEZ treści: bez tekstów (tylko ich długość), zdjęć, opisów (aria-label/title tylko "jest"),
// a w adresach linków nazwy kont i numery zamienione na *.
function stopscrollDump(root, here) {
  const KEEP = /^(p|reel|reels|explore|search|direct|inbox|stories|accounts|watch|shorts|feed|subscriptions|results|web|spotlight|discover|channel|playlist|ads|about|people|tags|locations|following)$/;
  const SKIP = new Set(['SCRIPT', 'STYLE', 'NOSCRIPT', 'LINK', 'META', 'TEMPLATE']);
  const maskPath = (p) => p.split('/').map((s) => (!s || KEEP.test(s) ? s : '*')).join('/');
  const mask = (href) => {
    try {
      const u = new URL(href, here);
      const query = [...u.searchParams.keys()].map((k) => k + '=*').join('&');
      return (u.host === new URL(here).host ? '' : u.host) + maskPath(u.pathname) + (query ? '?' + query : '');
    } catch (e) {
      return '*';
    }
  };
  const line = (el) => {
    let s = el.tagName.toLowerCase();
    if (el.id && !/\d{3}/.test(el.id)) s += '#' + el.id;
    for (const c of el.classList) s += '.' + c;
    for (const a of ['role', 'type', 'data-testid', 'section-identifier', 'page-subtype'])
      if (el.hasAttribute(a)) s += `[${a}=${el.getAttribute(a)}]`;
    for (const a of ['aria-label', 'title', 'datetime', 'src', 'data-stopscroll-hidden'])
      if (el.hasAttribute(a)) s += `[${a}]`;
    if (el.hasAttribute('href')) s += `[href=${mask(el.getAttribute('href'))}]`;
    let text = 0;
    for (const n of el.childNodes) if (n.nodeType === 3) text += n.data.trim().length;
    if (text) s += ` (tekst: ${text} zn.)`;
    return s;
  };
  const out = [`Stop Scrolling | ${mask(here)} | ${new Date().toISOString().slice(0, 16)}`];
  const MAX = 4000;
  const walk = (el, depth) => {
    if (out.length >= MAX || depth > 60) return;
    const kids = [...el.children].filter((k) => !SKIP.has(k.tagName));
    for (let i = 0; i < kids.length && out.length < MAX; i++) {
      const me = line(kids[i]);
      let same = 0; // takie same elementy obok siebie (np. 30 postów): pokaż pierwszy i liczbę
      while (i + same + 1 < kids.length && line(kids[i + same + 1]) === me) same++;
      out.push('  '.repeat(depth) + me + (same ? `  ×${same + 1}` : ''));
      if (kids[i].tagName !== 'svg') walk(kids[i], depth + 1);
      i += same;
    }
  };
  walk(root, 0);
  if (out.length >= MAX) out.push('… (ucięte)');
  return out.join('\n');
}
typeof document !== 'undefined' && document.body ? stopscrollDump(document.body, location.href) : '';

// Google Analytics events for what page views cannot show. gtag exists only on the live site (see
// scripts/apply_layout.rb), so this does nothing on previews and local copies. No names or addresses are sent.
function track(name, details) {
  if (typeof window.gtag === 'function') window.gtag('event', name, details || {});
}

// "17-2" for the Volume 17, Issue 2 PDF that a reader address names.
function issueId(address) {
  var found = /omphalina-volume-(\d+)-issue-(\d+)-/.exec(address || '');
  return found ? found[1] + '-' + found[2] : '';
}

// Membership and contact email links.
document.addEventListener('click', function (event) {
  if (event.target.closest('a[href^="mailto:"]')) track('email_click');
});

// Turns on Bootstrap tooltips (social icons). Runs after the deferred Bootstrap bundle; links keep their aria-label.
document.addEventListener('DOMContentLoaded', function () {
  if (!window.bootstrap) return;
  document.querySelectorAll('[data-bs-toggle="tooltip"]').forEach(function (el) {
    new window.bootstrap.Tooltip(el);
  });
});

// Footer: show the "Next foray" line only while that foray is ongoing or still ahead. ?today=YYYY-MM-DD sets the date
// being compared (used to capture repeatable screenshots); the line stays hidden without JavaScript.
document.addEventListener('DOMContentLoaded', function () {
  var line = document.querySelector('.footer-next-foray');
  if (!line) return;
  var override = new URLSearchParams(window.location.search).get('today');
  var now = new Date();
  var today = /^\d{4}-\d{2}-\d{2}$/.test(override || '') ? override
    : now.getFullYear() + '-' + String(now.getMonth() + 1).padStart(2, '0') + '-' + String(now.getDate()).padStart(2, '0');
  if (line.dataset.end >= today) line.hidden = false;
});

// Omphalina "Read online": the button opens the PDF reader further down the page and then closes it again. On narrow
// screens the link is followed instead, so the reader gets the whole window. Without JavaScript it is an ordinary link.
document.addEventListener('DOMContentLoaded', function () {
  var box = document.getElementById('pdf-reader');
  var link = document.querySelector('a[data-reader]');
  if (!box || !link) return;
  var full = box.querySelector('[data-reader-fullscreen]');
  var closedLabel = link.innerHTML;
  var still = window.matchMedia('(prefers-reduced-motion: reduce)');
  var frame = null;

  function reveal() {
    if (box.classList.contains('is-open')) box.scrollIntoView({ behavior: still.matches ? 'auto' : 'smooth', block: 'start' });
  }

  function setOpen(open) {
    box.classList.toggle('is-open', open);
    link.setAttribute('aria-expanded', String(open));
    if (!open) {
      link.innerHTML = closedLabel;
      return;
    }
    link.textContent = 'Close reader';
    // Scroll once the reader has its full height.
    if (still.matches) reveal();
    else box.addEventListener('transitionend', function done(event) {
      if (event.target !== box || event.propertyName !== 'max-height') return;
      box.removeEventListener('transitionend', done);
      reveal();
    });
  }

  link.setAttribute('aria-controls', box.id);
  var address = link.getAttribute('href');
  function load(src) {
    frame = document.createElement('iframe');
    frame.title = link.dataset.reader + ', PDF reader';
    frame.allow = 'fullscreen';
    frame.src = src;
    box.appendChild(frame);
    full.hidden = !document.fullscreenEnabled;
  }
  link.addEventListener('click', function (event) {
    if (event.ctrlKey || event.metaKey || event.shiftKey) return;
    var open = box.classList.contains('is-open');
    // A click made by this script comes from an address ending in "#page-N", such as a foray report link.
    // Narrow screens do not click for the visitor, so there the address alone says they came from such a link.
    var fromLink = !event.isTrusted || (window.matchMedia('(max-width: 700px)').matches && /^#page-\d+$/.test(window.location.hash));
    if (!open) track('reader_open', { issue_id: issueId(address), reader_source: fromLink ? 'link_to_page' : 'button' });
    if (!open && window.matchMedia('(max-width: 700px)').matches) return;
    event.preventDefault();
    if (!frame) load(link.href);
    setOpen(!open);
  });

  // "Page 7" in the contributors list turns the reader to that page. Narrow screens follow the link to the reader.
  document.addEventListener('click', function (event) {
    var jump = event.target.closest('a[data-reader-page]');
    if (!jump || event.ctrlKey || event.metaKey || event.shiftKey) return;
    var details = { issue_id: issueId(address), reader_page: Number(jump.dataset.readerPage) };
    track('contribution_view', details);
    if (!box.classList.contains('is-open')) track('reader_open', { issue_id: details.issue_id, reader_source: 'contribution' });
    if (window.matchMedia('(max-width: 700px)').matches) return;
    event.preventDefault();
    var page = Number(jump.dataset.readerPage);
    var viewer = frame && frame.contentWindow.PDFViewerApplication;
    if (viewer && viewer.pdfDocument) viewer.page = page;
    else {
      if (frame) frame.remove();
      load(address + '#page=' + page);
    }
    if (box.classList.contains('is-open')) reveal();
    else setOpen(true);
  });
  full.addEventListener('click', function () { if (frame) frame.requestFullscreen(); });

  // A link to "#page-7" opens the reader there. On narrow screens it only points the button at that page.
  var wanted = /^#page-(\d+)$/.exec(window.location.hash);
  if (!wanted) return;
  link.href += '#page=' + wanted[1];
  if (!window.matchMedia('(max-width: 700px)').matches) { link.click(); return; }
  link.firstChild.textContent = 'Read online from page ' + wanted[1];
  link.scrollIntoView({ block: 'center' });
});

// Says in words what the new-tab icon shows, for links that do not already say it.
document.addEventListener('DOMContentLoaded', function () {
  document.querySelectorAll('a[target="_blank"]').forEach(function (a) {
    var label = a.getAttribute('aria-label');
    var alts = Array.prototype.map.call(a.querySelectorAll('img[alt]'), function (img) { return img.alt; }).join(' ');
    if (/new (tab|window)/i.test([a.textContent, label, alts].join(' '))) return;
    if (label) a.setAttribute('aria-label', label + ' (opens in a new tab)');
    else a.insertAdjacentHTML('beforeend', '<span class="visually-hidden"> (opens in a new tab)</span>');
  });
});

// Contributor pages: the contribution lists become Bootstrap tabs, and "#photographs" opens that tab. Without
// JavaScript they stay as headed sections, one after another.
document.addEventListener('DOMContentLoaded', function () {
  var box = document.querySelector('[data-contributions]');
  if (!box || !window.bootstrap) return;
  var list = box.querySelector('[role="tablist"]');
  var panes = box.querySelector('[role="tabpanel"]').parentNode;
  list.hidden = false;
  panes.classList.add('tab-content');
  box.classList.add('is-tabbed');

  function showFromHash() {
    var button = list.querySelector('[data-bs-target="' + window.location.hash.replace(/[^#a-z]/g, '') + '"]');
    if (button) window.bootstrap.Tab.getOrCreateInstance(button).show();
  }
  list.addEventListener('shown.bs.tab', function (event) {
    track('tab_view', { tab_name: event.target.dataset.bsTarget.slice(1) });
    window.history.replaceState(null, '', window.location.pathname + event.target.dataset.bsTarget);
  });
  window.addEventListener('hashchange', showFromHash);
  showFromHash();
});

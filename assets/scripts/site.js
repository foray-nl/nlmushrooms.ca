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
  var inner = box.querySelector('.pdf-reader-inner');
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
      if (event.target !== box || event.propertyName !== 'grid-template-rows') return;
      box.removeEventListener('transitionend', done);
      reveal();
    });
  }

  link.setAttribute('aria-controls', box.id);
  link.addEventListener('click', function (event) {
    if (event.ctrlKey || event.metaKey || event.shiftKey) return;
    var open = box.classList.contains('is-open');
    if (!open && window.matchMedia('(max-width: 700px)').matches) return;
    event.preventDefault();
    if (!frame) {
      frame = document.createElement('iframe');
      frame.title = link.dataset.reader + ', PDF reader';
      frame.allow = 'fullscreen';
      frame.src = link.href;
      inner.appendChild(frame);
      full.hidden = !document.fullscreenEnabled;
    }
    setOpen(!open);
  });
  full.addEventListener('click', function () { if (frame) frame.requestFullscreen(); });
});

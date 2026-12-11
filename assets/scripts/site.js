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

// Omphalina "Read online": open the PDF reader in a frame on the issue page. On narrow screens the link is followed
// instead, so the reader gets the whole window. Without JavaScript it is an ordinary link.
document.addEventListener('DOMContentLoaded', function () {
  var box = document.querySelector('.pdf-reader');
  var link = document.querySelector('a[data-reader]');
  if (!box || !link) return;
  var full = box.querySelector('[data-reader-fullscreen]');
  var frame = null;
  link.addEventListener('click', function (event) {
    if (event.ctrlKey || event.metaKey || event.shiftKey || window.matchMedia('(max-width: 700px)').matches) return;
    event.preventDefault();
    if (!frame) {
      frame = document.createElement('iframe');
      frame.title = link.dataset.reader + ', PDF reader';
      frame.allow = 'fullscreen';
      frame.src = link.href;
      box.appendChild(frame);
      full.hidden = !document.fullscreenEnabled;
    }
    box.hidden = false;
    box.scrollIntoView({ block: 'start' });
    frame.focus();
  });
  full.addEventListener('click', function () { if (frame) frame.requestFullscreen(); });
  box.querySelector('[data-reader-close]').addEventListener('click', function () {
    box.hidden = true;
    link.focus();
  });
});

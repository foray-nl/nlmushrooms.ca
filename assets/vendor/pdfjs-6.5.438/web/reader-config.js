// Added by scripts/vendor_pdfjs.sh: load only the pages being read, no PDF scripting, no sample file.
(function () {
  function configure() {
    var options = window.PDFViewerApplicationOptions;
    options.set('disableAutoFetch', true);
    options.set('disableStream', true);
    options.set('enableScripting', false);
    options.set('defaultUrl', '');
  }
  document.addEventListener('webviewerloaded', configure);
  // Framed in an issue page, the viewer announces itself on that page's document instead.
  try { if (window.parent !== window) window.parent.document.addEventListener('webviewerloaded', configure, { once: true }); } catch (e) {}
})();

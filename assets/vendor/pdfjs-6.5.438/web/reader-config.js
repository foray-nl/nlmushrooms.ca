// Added by scripts/vendor_pdfjs.sh: load only the pages being read, no PDF scripting, no sample file.
(function () {
  function configure() {
    var options = window.PDFViewerApplicationOptions;
    options.set('disableAutoFetch', true);
    options.set('disableStream', true);
    options.set('enableScripting', false);
    options.set('annotationEditorMode', -1); // no highlight, draw or text tools: this is for reading
    options.set('disablePageLabels', true); // plain page numbers, not labels such as "TitlePg1"
    options.set('defaultUrl', '');
  }
  // Netlify compresses PDFs, and PDF.js cannot fetch single pages of a compressed file: it would download the whole
  // issue first. Browsers ask for byte ranges uncompressed, so ask that way from the start and report the full length.
  var nativeFetch = window.fetch;
  window.fetch = async function (input, init) {
    var headers = new Headers(init && init.headers);
    if (!/\.pdf$/i.test(String((input && input.url) || input).split(/[?#]/)[0]) || headers.has('Range')) return nativeFetch(input, init);
    headers.set('Range', 'bytes=0-');
    var response = await nativeFetch(input, Object.assign({}, init, { headers: headers }));
    var total = response.status === 206 && /\/(\d+)$/.exec(response.headers.get('Content-Range') || '');
    if (!total) return response;
    var full = new Headers(response.headers);
    full.set('Content-Length', total[1]);
    full.set('Accept-Ranges', 'bytes');
    full.delete('Content-Range');
    full.delete('Content-Encoding');
    var whole = new Response(response.body, { status: 200, headers: full });
    Object.defineProperty(whole, 'url', { value: response.url });
    return whole;
  };
  document.addEventListener('webviewerloaded', configure);
  // Framed in an issue page, the viewer announces itself on that page's document instead.
  try { if (window.parent !== window) window.parent.document.addEventListener('webviewerloaded', configure, { once: true }); } catch (e) {}
})();

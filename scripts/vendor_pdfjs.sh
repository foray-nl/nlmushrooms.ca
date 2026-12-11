#!/usr/bin/env bash
# Vendors Mozilla's PDF.js viewer (the "Read online" reader on issue pages) into assets/vendor/pdfjs-VERSION/.
# To upgrade: set VERSION and SHA256 from the GitHub release, run this, update PDF_READER in
# scripts/omphalina_pages.rb, and delete the old folder. The folder name is versioned because /assets/vendor/* is
# cached for a year.
set -euo pipefail
VERSION=6.5.438
SHA256=55138aa33b5f1f6f68809895338b947f395f344eb6381d424b2420d6daa6a844 # legacy build, for older browsers
root="$(cd "$(dirname "$0")/.." && pwd)"
dest="$root/assets/vendor/pdfjs-$VERSION"
work="$(mktemp -d)"

curl -fsSL -o "$work/dist.zip" "https://github.com/mozilla/pdf.js/releases/download/v$VERSION/pdfjs-$VERSION-legacy-dist.zip"
echo "$SHA256  $work/dist.zip" | sha256sum -c -
mkdir -p "$dest"
unzip -q -o "$work/dist.zip" -d "$dest"

# Not needed to read a PDF: source maps, the debugger, the sample file, form scripting and most interface languages.
find "$dest" -name '*.map' -delete
rm "$dest"/web/debugger.* "$dest"/web/compressed.tracemonkey-pldi-09.pdf "$dest"/build/pdf.sandbox.mjs
find "$dest/web/locale" -mindepth 1 -maxdepth 1 -type d ! -name en-US ! -name en-CA ! -name fr -exec rm -r {} +
python3 - "$dest/web" <<'PY'
import json, pathlib, sys
web = pathlib.Path(sys.argv[1])
locales = web / 'locale' / 'locale.json'
locales.write_text(json.dumps({k: v for k, v in json.loads(locales.read_text()).items() if k in ('en-us', 'en-ca', 'fr')}))
# Load only the pages being read (issues run to 60 MB), no PDF scripting, no sample file; keep it out of search.
page = web / 'viewer.html'
(web / 'reader-config.js').write_text("""// Added by scripts/vendor_pdfjs.sh: load only the pages being read, no PDF scripting, no sample file.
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
    if (!/\\.pdf$/i.test(String((input && input.url) || input).split(/[?#]/)[0]) || headers.has('Range')) return nativeFetch(input, init);
    headers.set('Range', 'bytes=0-');
    var response = await nativeFetch(input, Object.assign({}, init, { headers: headers }));
    var total = response.status === 206 && /\\/(\\d+)$/.exec(response.headers.get('Content-Range') || '');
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
""")
tags = '<meta name="robots" content="noindex">\n<script src="reader-config.js"></script>\n</head>'
page.write_text(page.read_text().replace('</head>', tags, 1))
PY
echo "vendored PDF.js $VERSION into assets/vendor/pdfjs-$VERSION"

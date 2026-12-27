# Shelf selections should not rebuild or retain the shelf

One checkbox changed a set membership but built and reconciled every row
again. Selection now changes the activated control, count and action buttons.
A real data refresh still reconciles the complete ordered list and prunes
missing selections. The page releases its root and click handler on exit;
delayed shelf refreshes belong to that page (already-requested file saves
still complete). A single row and a bulk operation now both recheck the
displayed book after confirmation. This protects a refreshed client; it is
not an atomic compare-and-delete protocol with the server.

**Regression:** with an existing Playwright module and Chromium executable,
use a disposable home and run `RAVE_SHELF_BENCH=1 node test/hosted-ui.test.cjs
<source-root> <temporary-output>`. The runner creates a synthetic shelf,
books and audio roots; all page requests are intercepted. The test activates
16 checkboxes in a 400-book shelf, checks order, accessible state, focus,
keyboard reversal and selection surviving a reorder/removal. Four route
exits must release the old shelf root after diagnostic collection. Never
force garbage collection in the product. Confirming a changed single or
bulk selection must send no deletion; a fresh unchanged review must work.

Runtime evidence is the isolated Chromium renderer only: template parses,
synchronous click time, sampled renderer RSS and renderer CPU over an
observed five seconds. These are not measurements of the whole native app,
Windows WebView or the Node service. No real library, provider or download
is used. No row cap or delay is introduced.

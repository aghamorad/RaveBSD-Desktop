# Stale shelf, search and status results; hidden failures
## Summary
Actual hosted Chromium rendered the production markup against fully intercepted local synthetic routes. Ten regression checks failed at b56daa5 (including uncaught errors); after correction all twelve scenarios passed.
## Root cause
Zero free bytes was treated as absent and replaced with another drive's free space. A failed shelf load silently left a blank or stale page, and older responses overwrote newer ones. A clicked delete dialog used mutable selected IDs after review. JSON parse failure on HTTP 200 silently became an empty success. Failed startup and SLUM refresh did not surface a usable error. Truncated search streams could retain perpetual progress. 
## Detection & prevention
Track the current page/request generation; refuse any stale operation, retain clear error/retry and distinguish partial search from completion. Bind a deletion to the reviewed visible records and recheck when the shelf changes, with actual server-side file identity checks separate. Test exact returned free bytes including zero. Require a terminal NDJSON result, bounded line, and cancel superseded fetch. Exercise the real interface using synthetic local routes; the fixture never reaches any live provider or real library.
## Evidence
Run from the root with an installed Playwright and its Chromium (or set PLAYWRIGHT_MODULE and CHROMIUM_EXECUTABLE): `node test/hosted-ui.test.cjs "$PWD" /tmp/rave-ui-proof`. Baseline and corrective logs plus 1350×850 and 390×700 pixel captures in private project handoff. This is browser-hosted UI evidence, not native Mac or Windows packaged acceptance.

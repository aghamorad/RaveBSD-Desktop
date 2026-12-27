# Concurrent shelf reads repeated a blocking path scan

Each request previously synchronously tested every shelf pathname, including when several reads arrived together. Readers of one snapshot now share one pass. Each later independent read still checks the filesystem. The pass yields before starting and between approximately 2 ms groups without sleeping; a single slow filesystem call can still block. Changed shelf collections invalidate stale work. Only missing paths or non-directory ancestors count as moved; permission or I/O errors do not discard rows. This optimizes moved detection, not the separate per-item file identity and archive-size checks.

Run `node test/shelf-scan-runtime.test.mjs`: overlapping and later reads, replacement with same row ID, denied access, actual unlink and keep/discard modes. The timer, expiry and space checks remain active.

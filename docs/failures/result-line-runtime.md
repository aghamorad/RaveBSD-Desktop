# Outgoing results recomputed each visitor’s shelf membership per result

A response with N results and M shelf items repeatedly normalized up to N×M book names on Node’s event loop. Queued-job visibility had the same nested scan. The response now builds lookups only for IDs and title keys requested on one synchronous JSON line. It neither caches another visitor’s view nor carries state to a later stream event. Singletons retain the inexpensive original lookup.

Regression: `node test/result-line-runtime.test.mjs` uses private temporary folders and invented shelf rows. It verifies exact first-visible job, current membership, title formatting, ownership changes, moved and removed rows, and under two accesses to a representative shelf title per result batch.

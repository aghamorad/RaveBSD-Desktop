# A metadata check or suffix range was counted as a saved book
## Summary
Actual disposable local service received a HEAD request, a single final-byte range, and a complete GET for three synthetic shelf items. The previous engine set savedAt for all three: `[true,true,true]`. This could make opted-in server cleanup remove a file despite no complete transfer.
## Root cause and correction
Response source-stream `end` was treated as successful delivery and a range ending at the last byte qualified even if it began there. HEAD also read and marked the file. HEAD sends headers only, a partial range cannot count as a full transfer, and full GET records a transfer only after successful pipeline completion. ZIP completion and HEAD follow the same distinction. The UI explicitly explains that a server transfer is not proof of a durable device save.
## Detection & prevention
Run the ordinary isolated regression `node --test test/shelf-transfer-completion.test.mjs`: corrected flags `[false,false,true]`; original synthetic bytes remain. No actual user library, download, or external provider is used. Physical client behavior and optional cleanup remain separate acceptance cases.

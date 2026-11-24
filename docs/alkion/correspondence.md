# Alkion ↔ Animus correspondence seam (retired)

Retired 2026-11-24 by the [legacy UI removal plan](../plans/2026-11-23-legacy-ui-removal.md).
The synthetic `alkion-correspondence/1` seam lived in
`app/lib/transfer/correspondence.dart`, which is gone with the rest of the
Reps transfer code ([transfer](transfer.md)). It recorded metadata-only claims
for imported source origins; no app action, endpoint or transport used it.

The table and any rows already stored in a profile are unchanged; the
[legacy store removal](../plans/2026-11-23-legacy-store-removal.md) decides the
schema. The full contract remains in this file's git history (last at
`9ba8d297`) and in the dated [acceptance record](acceptance.md).

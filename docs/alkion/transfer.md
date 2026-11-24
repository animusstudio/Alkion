# Alkion synthetic transfer (retired)

Retired 2026-11-24 by the [legacy UI removal plan](../plans/2026-11-23-legacy-ui-removal.md).
The app no longer contains the Reps `reps-export` version 1 transfer code
(`app/lib/transfer/`): the full and history readers, staging and selection,
reimport reconciliation, the historical-measurement seam and the incoming
evidence quarantine. The host tools that used it (`alkion-history-recovery`,
`alkion-import-history`, `alkion-transfer-recovery`, `alkion-backup-recovery`)
are gone too. The in-app Reps import was already retired on 2026-11-08
([import guide](reps-import.md)).

Stored rows that older builds imported stay in existing profiles and display as
before; the [legacy store removal](../plans/2026-11-23-legacy-store-removal.md)
decides their schema. A later migration into Alkion writes catalog-native data
and starts from git history.

The full contract, including its sections on staging, selection and crash
behavior, reimport reconciliation, the historical-measurement seam and incoming
evidence quarantine, remains in this file's git history (last at `9ba8d297`)
and in the dated [acceptance record](acceptance.md).

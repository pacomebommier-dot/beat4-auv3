# Recovery V15.58 — stage R1 (2026-12-16)

Status: TRAVAIL / DIAGNOSTIC, no release authorization, no physical PASS.
User clarification: gates are development/delivery controls, not runtime dependencies.
Restore the historical musical engine and only introduce proven functional fixes. Preserve actual user data and do not rewrite GOLDEN or historical artifacts.

Baseline BEAT 0.5.39 commit f2b283ec91c2594e6c0c94a1372b0c4794386862; AUM V15.58, RELAY 0.1.6, DUCK 0.1.2 historical paired candidate. R1 keeps existing binaries; never rebuild under the same version. Governance commits 91b81f4 and d48e8a5 retained, no runtime changes. AUM V15.58 source SHA256 16df7e4b87cc23dd927223a2cc0d8b80947d4b7f99ed613986ab27cfd9d44a24.
V15.75 physical regression: SET ON/OFF and BPM work; SONG selection, CC, commands, sound mostly fail. With AUM V15.58 and recent IPAs, CC work but SONG selection fails. C09 commit f2a809b made ordinary musical requests and KICK dependent on B4O/VERIFY. Local reproduction: no proofs for 60 s -> zero activation, missing M3 -> no VERIFY, legacy unbound -> no activation. Exact physical failure path in V15.75 not measured. No weakening of preset data preservation intended.

## R1 staged replay (no new candidate)
| Stage | Before -> after | Scope | Status |
|---|---|---|---|
| C01/C02 | 2/12 -> 12/12 | Q40 SON4, DRUM ch15, SPOT12, provenance | replayed V15.59; late feedback still open |
| C03A | 5/9 -> 9/9 | STOP LOCAL1 FX/DRY-WET | replayed V15.60 |
| C03B | 8/17 -> 17/17 | committed ENC1 recall survives STOP | replayed V15.61 |
| C04A | 3/6 -> 6/6 | live ownership SPOT/FADER1 | replayed V15.61 |
| C04B | 3/9 -> 9/9 | QUEUE replacement and late RELAY | replayed V15.62 |
| C05 | 7/17 -> 17/17 | MAJ/YELLOW | replayed V15.63; STOP duration 200ms provisional |
| C06A/B | not yet replayed in R1 | tempo OFF / equal tempo, KICK DUCK chain | retain test/fix for separate verified stage, do not mix with R1 |
| C07 | not yet replayed in R1 | RELAY overlap and identity | inspect minimally; no new inter-app protocol unless proven necessary |
| C08 | not yet replayed in R1 | KOALA, SUB fallback, FLOOR | isolate defect and preserve earlier behavior |
| C09 | not integrated | bank persistence and startup | reject global gate; retain functional ordering and SAVE preservation, design minimal nonblocking-safe solution only after reproducing remaining defect |
| C10 | not integrated | producer identity, consolidation | no blanket merge; pick only evidenced necessary corrections |

All 70 restricted script assertions replayed on reconstructed V15.63, all intermediate hashes matched archived hashes. V15.63 SHA256 b01e4c8b5a7bcbb0e75b316bec32fbde0fdbc14e9c1bb9f11b8951435516923f. 4093/4097 original archive objects identical; only title, M2/M3 code, M4 channel filter differ. Full BEAT state and musical configuration exactly identical; no new lineage/seed. No compiled Mozaic or physical proof. V15.61 is first narrow physical diagnostic for main requested fixes, V15.62/.63 follow only after baseline tests. Existing archives are retained as-is; do not overwrite or promote.

32 historical native executable tests PASS locally (unmodified base); 22 governance tests PASS locally, CI golden-tool-tests PASS; delivery rejected at independent authorization as expected, no receipt. Recovery workflow verifies unchanged runtime source in R1 and runs portable tests/sanitizers; it does not produce IPA. Stage gate must be explicitly revised with evidence before further native edits.

## Acceptance
Compare old pair and diagnostic in isolated copies, protect latest user save, check opening/SONG/PC/SET/PLAY/STOP/BPM/KICK/CC before any specific fix. Next test Q40, LOCAL1 STOP with/without preset, LOCAL1 PLAY and QUEUE/RELAY, repeats, manual priority, all prior functions. No SAVE on production copy during diagnosis. Any regression blocks advancement. Real Mozaic and iPad proof separate from simulated PASS; no release before signed authorization and user validation. No runtime gate globally blocking unrelated actions; report missing preset state without manufacturing data. No new artistic values, no loss of presets, no silent fallback to an unrelated preset. Maintain GOLDEN V05 references and request explicit update for any required changes to rules. 

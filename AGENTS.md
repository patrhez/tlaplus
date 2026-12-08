# Workspace Instructions (TLA+ Learning Project)

This repository is an incremental, hands-on TLA+ / PlusCal learning project modeling an **Order + Inventory Deduction + Downstream Idempotent Reward Fulfillment** system.

## Before Starting Work in a New Session
1. Read `docs/PROGRESS.md` and `docs/README.md` first to understand the current phase, already-confirmed user preferences, and next steps.
2. Do not re-ask preferences already recorded in `docs/PROGRESS.md`.

## Tooling & Verification
- Use `Makefile` targets (`make translate`, `make check`, `make run SPEC=...`, `make version`) — it automatically locates Homebrew OpenJDK (`/opt/homebrew/opt/openjdk/bin/java`) and `tools/tla2tools.jar`.
- Every new `.tla` spec must be translated (if PlusCal) and verified with TLC before finishing a phase.
- Keep both intentional-bug specs (for demonstrating TLC counterexamples) and fixed specs cleanly separated so the user can re-run either anytime.

## Documentation Discipline
After completing any phase:
1. Add a phase study note in `docs/` (following `01-`, `02-`, `03-` numbering) explaining the design, TLC traces, and PlusCal ↔ TLA+ takeaways.
2. Update the phase status table and index in `docs/README.md`.
3. Update `docs/PROGRESS.md` (current status snapshot, checklist, and session log) so future sessions stay seamlessly in sync.

# ADR-0007: Safe save recovery

- **Status:** Proposed (P1-C of the technical audit)
- **Date:** 2026-12-07

## Context

`SaveManager.save_game` writes `slot.json.tmp`, renames the current save to `.bak`, then renames the `.tmp` into place.
The write is crash-safe only in the sense that a copy exists, but nothing ever *used* it:

- A kill between `rename(save -> .bak)` and `rename(.tmp -> save)` leaves no `slot.json`; `load_game` returned `{}`
  and the valid `.bak` was orphaned.
- A corrupted or truncated `slot.json` (full disk, power loss) returned `{}` even with a valid `.bak`.
- The next `save_game` then renamed the corrupt file over the only good `.bak`.
- A truncated `.tmp` could be committed because the written file was never validated.
- `delete_save` left `.tmp` and `.bak` behind, so a deleted slot could be "resurrected" by any recovery logic.

## Decisions

1. **Validate before commit:** after writing the `.tmp`, re-read and validate it (`is_valid_document`); abort and keep the
   current save if invalid.
2. **Recovery order on load:** `slot.json` -> `slot.json.bak` -> `slot.json.tmp`; the first *valid* document wins
   (the `.tmp` is only trusted when it is a complete valid document). Any recovery is logged with `LogService`.
3. **Heal on recovery:** the corrupt main file (if any) is moved to `slot.json.corrupt` for diagnostics (one copy kept) and the
   recovered file becomes `slot.json`.
4. **Never overwrite a good backup with a bad save:** `save_game` only rotates the current file to `.bak` if it is valid;
   otherwise it is moved to `.corrupt` and the existing `.bak` is preserved.
5. **`delete_save` removes every variant** (`.json`, `.tmp`, `.bak`, `.corrupt`). `has_save` is true when a main file or a backup exists.
6. No format or schema change: documents written by the previous version load unchanged; `SAVE_SCHEMA_VERSION` stays 1.

## Consequences

- Public API unchanged except the new `get_save_file_path(slot)` (absolute path, used by tests/tools).
- Recovery can restore a save one write older than the player expects; this is preferable to losing progress.
- Not validated: behaviour on real Android storage (scoped storage, process kill timing). Tests simulate crash states by constructing the files.

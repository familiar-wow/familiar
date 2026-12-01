# ADR 0009: Changing auras through ForeverAuras' import window

- **Status:** Accepted (2026-12-01)
- **Date:** 2026-12-01
- **Deciders:** @Smidelis, @hermes-smidelis

## Context

Players set up much of their interface as auras: ForeverAuras, the fork of WeakAuras that runs in WoW Forever. The tools `auras` and `aura` (FAM-71) let the brain read them, so it can explain why an aura shows or not. The next question is always "then change it". Editing an aura by hand means finding the right trigger, condition or code among hundreds of settings.

ADR 0007 keeps the `wow` server read-only: "A tool that acts in the game or on the PC needs its own decision." AGENTS.md rule 1 allows Familiar to act only after the player clicks for it.

ForeverAuras has an API for other addons, `ForeverAurasAPI`, used by tools that share aura packs. It can export an aura as an import string (`ExportAura`), decode one (`DecodeAuraString`), and open its import window with one (`ImportAura`). There the player sees the aura and decides. For an aura that already exists the window offers **Update** or **Import as Copy**, and preselects the copy unless the aura was updated before. The API refuses in combat and while another import window is open, and reports the imported aura's id when the player decides.

## Decision

- **One tool changes auras, `aura_edit`, and only through the import window.** The brain names an aura and a list of changes: a path the `aura` tool shows, with a value (text, number or boolean) to set it, or without one to remove it. The addon exports the aura through the API, applies the change to that copy, encodes it as ForeverAuras' own export does (LibSerialize and LibDeflate, which come with ForeverAuras, behind `!WA:2!`), and calls `ImportAura`. The changes apply in the order given. The change takes effect only when the player chooses Update in the window and imports.
- **Familiar never writes ForeverAuras' saved variables** and calls none of its other functions. It copies none of its code (ForeverAuras is GPL-2, AGENTS.md rule 4).
- **What stays fixed:** an aura's `id`, `uid`, `parent` and `controlledChildren`, so an update stays an update of the same aura. A change has to fit in about 4 KB on its way down (the font bank, ADR 0005).
- **The brain learns the outcome later.** The tool returns once the window is open and tells the brain to ask the player for Update. When the player decides, the next `aura` read for that aura says `lastImport`: `updated`, `copied` (with the copy's id; the aura itself is unchanged) or `declined`. A refused attempt keeps the last outcome.
- **ForeverAuras only.** WeakAuras, where it still runs, is read but not changed.
- Brain-written custom code is allowed. It shows in the import window like any shared aura's code, and the player decides on it there.

## Alternatives

- **Write the saved auras directly.** No window, no click: against rule 1, and a broken aura could stop ForeverAuras from loading.
- **Hand the player an import string to paste.** Works with any version, but the brain cannot build the string (compression and serialization), and the player would copy kilobytes out of the chat window.
- **Call ForeverAuras' internal `WeakAuras.Import` with a table.** It skips encoding, but it is not the API ForeverAuras offers other addons, and it may change without notice.
- **Read only.** Safe, but the brain could only describe a change; the player would still have to find and make it.

## Consequences

- The `wow` server is no longer read-only. `aura_edit` opens a window in the game; the changes it proposes take effect only with the player's click. Whoever holds the server's token (ADR 0007) can now offer an aura change, still only taking effect with that click.
- Exporting goes through ForeverAuras' own export, which may tidy the aura it exports: give it a `uid` if it has none, and drop custom-trigger code of a trigger that is not custom. That is ForeverAuras' behaviour on every export, not a change Familiar proposes.
- A player who chooses Import as Copy gets a second aura; the brain learns its id and can say so.
- The encoding follows ForeverAuras' export format. If ForeverAuras changes it, `ImportAura` refuses the string and the tool reports that; nothing breaks in the game.
- Encoding is tested against stand-ins of the two libraries, not the real ones; the first real import in the game is the check.
- Further tools that act in the game follow the same pattern: through a window or dialog of the game or an addon, where the player confirms.

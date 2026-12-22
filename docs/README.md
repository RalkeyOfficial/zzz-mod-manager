# Developer documentation

Reference material for people working *on* ZZZ Mod Manager. For using the app, see
the root [`README.md`](../README.md).

## Contents

| Document | Covers |
|---|---|
| [`app-architecture.md`](app-architecture.md) | The **layers of `lib/`**: the service layer, the platform abstraction, our GameBanana client, and the one markdown style sheet |
| [`marketplace.md`](marketplace.md) | The **native GameBanana browser**: the grid, a mod's page and a creator's page, the filter bar's chips and menus, infinite scroll and the `Mod/Multi` enrichment, the card's badges and its one button, the stack of pages over the grid, the empty states, and what an install does on the way through |
| [`library-screen.md`](library-screen.md) | The **Library's three views**: the character view (the character list, a character's header, the card and its status badge, the row above the grid, One at a time, notes, the details panel), the All mods table with its filters, Folder missing rows and bulk actions, the Updates page with its coverage strip, newer files and the mods it can't check, a mod's page with its History tab, and the dialogs reached from a mod |
| [`loadouts.md`](loadouts.md) | **Saved setups of which mods are on**: what a loadout stores and why by `uid`, its own `loadouts.json` that is never written over when it can't be read, saving with Undo, Apply making the set the whole setup and what it does with mods that are gone, being written or clashing, taking a character out, Add to loadout from All mods, and what reads Applied |
| [`command-palette.md`](command-palette.md) | The **command palette on Ctrl K** and the title bar's search field: what it lists and in what order, the keys and why Space waits for an arrow key, what each result runs, what it does while other work runs, and the All mods tag filter it sets |
| [`notifications.md`](notifications.md) | **What the app tells the user in passing**: whether to speak at all, the headline-and-subject rule, the kinds, the card and its leading slot, the stack and its clock |
| [`downloads.md`](downloads.md) | **Fetching mod archives**: the spawned-isolate pump and the measurements behind it, resume policy, backpressure, the stall timeout, the background queue, Pause, the panel that shows it, the install questions that wait there, and archive passwords |
| [`agent-members.md`](agent-members.md) | **Agents made of several characters** (Sunbringer: Eldreda, Lindverne, Dracaene): members as roster data, what a mod records, where its member comes from, what clashes and the confirm popup, member tabs in the Library, and the member step in Browse's picker |
| [`metadata-schema.md`](metadata-schema.md) | The **file format** of a mod's `metadata.json` sidecar: every field, save and round-trip semantics, schema versioning and the migration hook |
| [`migrations.md`](migrations.md) | **Reading data an older version wrote** — every migration, tolerance and cleanup across all three stores, why they are read-side rather than a numbered folder, and where to add one |
| [`origin-tracking.md`](origin-tracking.md) | What the app **knows about where a mod came from**: the confidence model, every route that writes an `origin` block, the offline backfill, the resolve flow, and the installed-mods index |
| [`metadata-autofill.md`](metadata-autofill.md) | What a marketplace install **copies from a mod page** into the new mod: description, character, tags and gallery |
| [`update-checks.md`](update-checks.md) | How the app decides a mod **has a newer version published**: the comparator, the confidence-aware verdicts, the whole-library pass and the two surfaces that show a result |
| [`applying-updates.md`](applying-updates.md) | How a newer download is **written over an installed mod**: the wipe and rewrite, patch detection, putting a recorded patch back, replaying the install layout, snapshots and rollback |
| [`update-runs.md`](update-runs.md) | How every update and reinstall **runs in the background**, one mod's included: the jobs in the download queue, the download, unpack and install lanes and the measurement behind their limits, questions, Undo, the halt, Cancel all and Try again |
| [`cant-save-a-mod.md`](cant-save-a-mod.md) | **For users**, opened by the app's How to fix it: a full drive, a file held open and a folder Zenith may not change. The app opens it at its own version's release tag (`AppConstants.cantSaveGuideUrl`) |
| [`importing-mods.md`](importing-mods.md) | **Importing dropped or pasted mods**: the order of the questions, the review that shows each mod's name and character before anything is copied, Keep both, Update it (a local update, and what the mod is recorded as afterwards), Turn on after import and the Importing dialog |
| [`key-editing.md`](key-editing.md) | **Editing a mod's in-game keys** in Edit info: where the rows come from, labels in `config.json`, recording a key combination and its 3DMigoto spelling, what the `.ini` editor guarantees, the `;zenith:` marker that keeps the author's keys, Remove and Restore, why there is no Add a key, and what an update does to all of it |
| [`shader-fixes.md`](shader-fixes.md) | **Mods that replace the game's shaders**: how ZZMI finds a replacement, what mods actually ship, how an install lays it out, and copying files into and out of ZZMI's shader folder |
| [`patch-destinations.md`](patch-destinations.md) | **Which mod folder a patch is installed into**: the filename fingerprint, the author's declared requirement, what each is measured to be worth, and why the list is ordered rather than narrowed |
| [`disk-usage.md`](disk-usage.md) | **What the app is keeping on disk**, in Settings' Storage section: its six categories and why they are disjoint, apparent size versus free space, the shared directory walk, and what the reclaim may delete |
| [`deleting-mods.md`](deleting-mods.md) | **Deleting a mod**: the folder goes to the system trash on each platform (`gio trash`, the Recycle Bin), the order of the steps and why the folder moves before any setting is cleared, the saved-versions checkbox, what happens when the trash cannot take it and why Delete for good is a second step, and the bulk Delete |
| [`first-run.md`](first-run.md) | **The first-run setup**: its steps per platform and when anything is written, where it looks for ZZMI and what a found install's card says, the Linux launching step with its Recommended Proton builds and the suggested prefix, the library folder, and moving mods already in ZZMI's Mods folder into the library |
| [`dev-sandbox.md`](dev-sandbox.md) | **The development build's sandbox**: which build is one, the sandbox folder and what it holds, settings kept only in its `config.json`, the fence on library and ZZMI folders, the setup scripts, the Claude Code deny rules, and what it doesn't cover |
| [`configuration.md`](configuration.md) | The app's **own settings**: `config.json`, the SharedPreferences mirror, the dual-storage pattern, how to add a setting, and the Settings page's sections |
| [`app-updates.md`](app-updates.md) | The **app's own update check**: why it runs only when pressed, what it asks GitHub, how it compares versions, and what it never does |
| [`logging.md`](logging.md) | **What the app records about itself**: the levels and tags, what each area logs, the rotating file and its header, and what redaction does and does not promise |
| [`mod-reload.md`](mod-reload.md) | **Why the app does not press F10 for you**: what 3DMigoto actually needs, what was measured on Wayland, and why the feature was removed rather than fixed |
| [`desktop-integration.md`](desktop-integration.md) | **The window itself** — the application id, the desktop entry and the icon that depends on it, and the drawn title bar and what keeps the window resizable |
| [`launch-game.md`](launch-game.md) | **Launch game**: the XXMI Launcher beside ZZMI and its arguments, how Windows and Linux (Wine, or Proton directly or through umu-run) start it, what is refused, and on Linux the locks that keep the screen awake while the game runs |
| [`gamebanana-api.md`](gamebanana-api.md) | The **remote protocol**: which of the two APIs to use, browsing/filtering/sorting, the mod and file objects, NSFW handling, downloads, the category tree, and the gotchas |
| [`writing-conventions.md`](writing-conventions.md) | How to write anything meant for a person to read: present-tense prose, and reporting finished work as user experience |

## Related files outside this directory

| File | Covers |
|---|---|
| [`../CLAUDE.md`](../CLAUDE.md) | Repo-wide rules: language policy, packaging, changelog conventions |
| [`../mod_manager_flutter/CLAUDE.md`](../mod_manager_flutter/CLAUDE.md) | The app's rules, its dev workflow, and the index into this directory. **Rules and pointers only** — anything that needs explaining belongs in a doc here |
| [`../CHANGELOG.md`](../CHANGELOG.md) | Release history (Keep a Changelog / SemVer) |
| [`../BUILD_WINDOWS_GUIDE.md`](../BUILD_WINDOWS_GUIDE.md) | Windows build and packaging |

## Conventions

- **New developer docs go in this directory**, not the repo root. The root has
  accumulated a dozen one-off markdown files and is no longer navigable.
- **The `CLAUDE.md` files carry context, rules and pointers — nothing else, and
  under 200 lines each.** They are loaded into context on every session, so length
  there is a running cost in a way length here is not. Anything that needs
  *explaining* — a measurement, a rejected alternative, the reasoning behind a
  rule — belongs in a doc in this directory, with `CLAUDE.md` stating the rule in
  a line or two and linking to it. The app's `CLAUDE.md` reached 771 lines by
  absorbing exactly that material.
- **English only**, per the language rule in `CLAUDE.md`. Some older root-level
  documents are in Ukrainian (`*_UK.md`) and predate that rule.
- **One subject per document, and the scope line at the top is what decides.** A fact
  that fits none of them wants a *new* file, not the nearest existing one. When a doc
  starts needing a section about something its scope line doesn't name, that section
  is the beginning of the next doc.
- **Document what the code does, in the present tense.** Mark anything planned clearly
  as planned, and only where it constrains what exists today. **No status logs** — a
  "what has shipped so far" section is a changelog, and
  [`../CHANGELOG.md`](../CHANGELOG.md) already owns that. A reference that quietly
  describes unbuilt behaviour is worse than no reference.
- **Every doc must stand on its own.** Don't cite temporary planning or scratch files
  for the substance of a claim — restate the rule or rationale here instead, quoting
  it if that's clearest. Planning files get deleted as their contents ship, taking
  the meaning (and leaving a dead link) with them. Linking to durable things — the
  code, `CLAUDE.md`, other docs in this directory — is fine.

## Legacy root-level documents

These predate this directory and are **not maintained**. They describe past
migrations and one-off investigations, and may be inaccurate about current
behaviour. Kept for history; don't treat them as reference:

`CHANGES_SUMMARY.md`, `IMPLEMENTATION_SUMMARY_UK.md`, `MARKETPLACE_IMPROVEMENTS.md`,
`LINUX_MARKETPLACE_SETUP.md`, `WINDOWS_COMPATIBILITY_ANALYSIS_UK.md`,
`WINDOWS_IMPLEMENTATION_GUIDE.md`, `QUICK_START_WINDOWS_UK.md`,
`GAMEBANANA_BODY.md`, and `mod_manager_flutter/KEYBINDS_*.md`.

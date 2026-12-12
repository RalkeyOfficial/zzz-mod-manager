# Reading data an older version wrote

**Scope:** every place this app copes with data it did not write in the shape it
writes today — the per-mod sidecar, `config.json`, and the app-data directories.
What each individual format *is* belongs to its own doc
([`metadata-schema.md`](metadata-schema.md),
[`configuration.md`](configuration.md)); this is the index of what happens to
the old shapes, and the one rule they all follow.

## There is no `migrations/` folder, and that is a decision

The familiar shape — a numbered directory of scripts, a table recording which
have run — assumes **one store that advances monotonically**. One database, at
one version; run 001, 002, 003, write down where you got to.

None of that holds here:

- **The data lives inside the things being managed.** A library is ~80
  independent `metadata.json` files, one per mod folder, each at whatever
  version last touched it.
- **Old data arrives after the upgrade.** A mod folder is copied from a friend,
  restored from a zip, pulled out of a backup, or dropped in by hand — so a v1
  sidecar can turn up tomorrow, on a library that "finished migrating" months
  ago. There is no point at which a migration is *done*, so there is nothing to
  record having run.
- **The library may be read-only.** A step that must complete before the app
  can proceed would make an unwritable folder fatal. Every migration here
  returns usable values **in memory** whether or not the write lands.

So migrations are **read-side**: the code that reads a format understands every
shape that format has ever had, and the newer shape is written the next time
something saves for its own reasons. A folder upgrades when it is touched, and a
folder nobody touches keeps working.

Three properties follow, and every entry below has all three:

| Property | Why it is forced |
|---|---|
| **Idempotent** | it runs on every scan, forever — there is no "already done" flag to check |
| **Offline** | scans happen at launch with no network, so a migration may never make a request |
| **Non-fatal** | an unwritable folder still has to produce a working mod |

`ModMetadataRepository.loadOrMigrate()` is where most of them hang, reached from
`ModManagerService._buildModInfo()` on every scan.
[`metadata-schema.md` §4](metadata-schema.md#the-migration-hook) has the shape
in detail, including why two of them are **siblings on opposite branches**
rather than a pipeline.

## The migrations

| What | Where | From → to | Notes |
|---|---|---|---|
| Character tag in `config.json` and image in `<appData>/mod_images/` → the mod's own sidecar | `loadOrMigrate`, no-sidecar branch | pre-2.0.0 → 2.0.0 | Writes the sidecar, then deletes the legacy image — **in that order**, since the copy is referenced by nothing until the sidecar names it |
| `source_url` → an `origin` block at `inferred` confidence | `loadOrMigrate`, has-sidecar branch (`OriginBackfill`) | 2.2.2 → 3.0.0 | Writes only when it actually derives something. Pure and filesystem-free, so it is tested on its own ([`origin-tracking.md`](origin-tracking.md#3-the-offline-backfill)). **This is the key's only reader** — nothing writes a `source_url`, and it leaves a file once the block names a mod ([`metadata-schema.md` §4.1](metadata-schema.md#41-a-key-that-is-only-read)) |
| A mod folder gets a `uid` | `loadOrMigrate`, **both** branches | 2.2.2 → 3.0.0 | The only one that touches every mod: the others fire on evidence, this one on absence. See [`metadata-schema.md`](metadata-schema.md#uid--the-identity-a-rename-cannot-take-away) |
| Each layer of `origin.downloads` gets a `uid` | `loadOrMigrate`, has-sidecar branch, after the backfill | dev builds only | A folder without a sidecar has no stack. A layer read without a uid, or with one a lower layer already has, is given one. The ingest and the stack operations give one to every layer they add, the backfill's base included, so of the records the app writes only one from a development build before layer uids existed needs this. **Never removed with those readers**: a value not shaped like a minted uid, or a repeated one, is read as none whatever wrote it, and this is what names that layer again. See [`metadata-schema.md`](metadata-schema.md#the-origin-block) |
| A patch's file roles → relative to the base | `loadOrMigrate`, has-sidecar branch, in the same write as the layer uids; again at the start of every write that moves files | dev builds only | Every patch recording a path takes the role of the lowest patch recording it, so `replaced` means the base has a version of it. Safe on any record the app wrote, since the lowest patch at a path was placed directly over the base. See [`metadata-schema.md`](metadata-schema.md#the-file-record-files-per-download-patch_files-for-the-folder) |
| `.zzz-mod-manager/replaced/<page id>/` stores → `layers/<uid>/` | `loadOrMigrate`, has-sidecar branch, only when `replaced/` exists, after the layer uids and roles | dev builds only | An entry is moved only when one patch records its path and the entry is that patch's, which makes it the base's version; anything else is dropped and logged, since after a base update one store held the new base's copies of every patch's paths and another the old base's, and nothing in the folder says which. An entry whose target is already held is dropped, so a run that stops part-way is finished by the next scan, and `replaced/` goes once it is empty. A dropped copy makes a later Take out say the file under it was never saved |
| `save_mods_path` → `zzmi_path` in `config.json` | `ConfigService.zzmiPath` | 2.2.2 → 3.0.0 | With no `zzmi_path`, the ZZMI folder reads as the parent of `save_mods_path`, and the next save writes it. `save_mods_path` is written too, as the links folder worked out from `zzmi_path`, so a downgrade finds its links. A links folder not named `Mods` (in any case) gives way to its parent's `Mods`, so links already in it are not the app's; ZZMI loads only from `Mods` unless `d3dx.ini` is edited by hand ([`configuration.md`](configuration.md#picking-the-zzmi-folder)) |
| Flat `origin` block + `companions` → the `downloads` stack | `ModOrigin.migrateFlatBlock` | dev builds only | The flat shape never shipped, so this reads sidecars written by development builds and nothing else. No version bump: the next save emits a stack |

## Tolerances, which are not migrations

Each of these lets an old or unknown shape through unchanged, rather than
converting it. They are listed because they answer the same question — *what
happens to data this build did not write?* — and because deleting one looks
harmless.

| What | Where | Rule |
|---|---|---|
| A sidecar with no `schema_version` | `ModMetadata.assumedSchemaVersion` | Assumed **1**, the literal first format — never "current", which would stamp the newest version onto the oldest files |
| Sidecar keys this build does not know | `ModMetadata.extra` | Carried through reads and writes untouched, so an older build never strips a newer one's data. **2.2.2 does not do this**, which is what makes running 3.0.0 and then downgrading lossy |
| `ingest.patch_files` | `ModIngest._paths` | Stays a plain `string[]` **permanently**. A released build reading objects there would see no patch files at all and flatten a patch on the next base update |
| A layer of `origin.downloads` with no `file_name` / `file_uploaded_at` | `ModDownload.fromJson` | Read as none. A file still on its page is named from the page; one deleted from it reads "No longer on its page", or by its `version_label` when one is kept. They are written by the next write that records a file on the layer, an install, update or reinstall or a pick of a different file in the tracking dialog. A re-pick of the file on record that changes nothing else writes nothing, since Save stays off for it, and the update check, which reads the page while the file is still listed, does not write them either, so such a layer keeps none until one of those writes ([`metadata-schema.md`](metadata-schema.md#the-origin-block)) |
| An unrecognised `InstalledFileRole` | `InstalledFileRole.parse` | Resolves to `replaced`, the one lenient parse in this codebase that resolves *upward*: `added` licenses a delete |
| A `config.json` key this build does not know, or one it expects and does not find | `ConfigService.loadFromFile` | Every read is `containsKey`-guarded, so absent keys take their defaults and new keys are pure additions. **The one store with no version field** — see the gap below |
| A sidecar with no `character_member` | `ModManagerService._buildModInfo` | The mod is filed under the whole agent, as every mod written before members existed is. Nothing is written; the user moves it to a member ([`agent-members.md`](agent-members.md) §4) |
| A `character_member` the mod's agent doesn't list (a roster change, a hand edit) | `storedMember`, from `_buildModInfo` and `replaceUserFields` | Read as none, the whole agent, never an error. The key stays in the file until the next write of the mod's user fields, which drops it. A value that is not a string reads as none too, and the next write of any kind drops it |
| A mod with no saved character: no sidecar `character_id` and no legacy `mod_character_tags` entry | `ModManagerService._buildModInfo` | Appears under **Unassigned**, where 2.2.2 placed it by guessing a character from its folder name on every scan. Nothing is written. The user files every such mod at once with Settings › Automatic tagging › **Detect tags for all mods**, which saves what it detects, or one at a time by dropping it on a character or through Edit info ([`library-screen.md`](library-screen.md#2-the-character-list)) |

## Cleanups, in the same family

Not migrations either: they remove data that a migration or a rename left
unreachable. Grouped here because each one exists for the same underlying
reason — **app-data keyed by folder name, and a rename outside the app is not an
event this app can see.**

| What | Where | When |
|---|---|---|
| Legacy images no mod can reach | `ModMetadataRepository.sweepLegacyImages` | after every scan |
| `mod_character_tags` entries for mods that are gone | `ConfigService.cleanupInvalidTags` | after every scan |
| A `.zzz-mod-manager/layers/` or `replaced/` store arriving inside an imported folder | `LayerStore.discardAll` | at ingest |

Saved versions are **not** in this list, and that is the point of them being
keyed by `uid`: a rename cannot strand them, so there is nothing to clean up
([`applying-updates.md`](applying-updates.md#snapshots-live-outside-modspath)).

## Known gaps

- **`config.json` has no `schema_version`, and one bad value fails the whole
  load.** `loadFromFile` decodes the file inside a single `try`, so a value
  whose *type* changed would throw and the entire config would silently fail to
  load — resetting the user's library paths rather than migrating them. Nothing
  has changed type, so this is latent; it is the one store that could not detect
  that it should migrate.
- **`favorite_mods` is never pruned**, where `mod_character_tags` is, and
  `active_mods` is pruned only when a dangling link gives it away. A mod deleted
  outside the app leaves its entry behind.

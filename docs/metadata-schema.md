# Mod metadata schema

Reference for the **on-disk format** of the data the app records about a mod: the
per-mod `metadata.json` sidecar, what every field means, how it is read and written,
and how the format is versioned and migrated.

**This documents what the code does today.** Where behaviour is planned but not
implemented, it says so — nothing here describes a format that doesn't exist yet.

> Scope: the file format and the rules for touching it. The app's *own* settings —
> `config.json`, the SharedPreferences mirror, the dual-storage pattern — are
> [`configuration.md`](configuration.md); the dividing line there is ownership rather
> than file format: if deleting it would lose information about a mod, it is here; if
> it would only reset a preference, it is there. What the app *does* with the
> `origin` block — the confidence model, the backfill, the resolve flow — is
> [`origin-tracking.md`](origin-tracking.md), and what an install fills in from a mod
> page is [`metadata-autofill.md`](metadata-autofill.md).

Related: [`../CLAUDE.md`](../CLAUDE.md) for the service/layer architecture.

---

## 1. Where data lives, and why it's split

Four storage surfaces, three of them current:

| Surface | Path | Owns |
|---|---|---|
| **Per-mod sidecar** | `<mod>/.zzz-mod-manager/metadata.json` | Everything *intrinsic* to a mod: description, source URL, tags, character, gallery images |
| **App config file** | `<appData>/config.json` | Everything *per-install*: folder paths, which mods are active, favourites, theme, language, sort modes — documented in [`configuration.md`](configuration.md) |
| **SharedPreferences** | platform-managed | A mirror of `config.json`, see [`configuration.md`](configuration.md) |
| **Legacy image dir** | `<appData>/mod_images/<mod>.png` | *Deprecated.* Read once and migrated into the sidecar, never written to |

`<appData>` resolves via `PathHelper.getAppDataPath()`:

- Linux — `$XDG_DATA_HOME/zzz-mod-manager`, defaulting to `~/.local/share/zzz-mod-manager`
- Windows — `%APPDATA%\zzz-mod-manager`
- A development build — `<sandbox root>/app-data`, such as `~/.local/share/zenith-dev/app-data` ([`dev-sandbox.md`](dev-sandbox.md))

### The split rule

> **Intrinsic to the mod → sidecar. Specific to this installation → `config.json`.**

The reason is that the sidecar lives *inside the mod folder*, so it travels with the mod: rename the folder and the metadata follows; zip the folder and send it to someone and your description, tags, and images arrive with it.
Per-install state must **not** travel — whether a mod is active depends on this machine's symlinks, and a favourite or a note is this user's opinion.

Consequence to keep in mind: a mod folder can arrive carrying a sidecar written by
a *different user, possibly on a different app version*. Sidecars are effectively
a public interchange format, not private storage.

---

## 2. `metadata.json` — the per-mod sidecar

Modelled by `ModMetadata` (`lib/models/mod_metadata.dart`) and written through
three layers, split by responsibility:

| Layer | File | Owns |
|---|---|---|
| `ModMetadataService` | `services/mod_metadata_service.dart` | Where a sidecar lives and how to read/write it. No opinions, no collaborators. |
| `ModMetadataRepository` | `services/mod_metadata_repository.dart` | The **rules** — legacy migration, what "no character" means on disk, which image paths are storable, and recording the origin block. |
| `ModManagerService` | `services/mod_manager_service.dart` | Assembles a `ModInfo` from the above plus link state and config. Delegates; holds no metadata logic. |

Everything the repository needs is injected — the mods path, the legacy image
path, and the `config.json` tag mirror (as the narrow `ModCharacterTagStore`
role, *not* the whole `ConfigService`, which writes to real app-data on
construction). So the rules are testable against a temp dir with no app state:
see `test/mod_metadata_repository_test.dart`. Keep it that way — the riskiest
logic (the `source_url` → `mod_id` parse, the confidence tiers) reaches disk
through `loadOrMigrate()`, and ships under test. The decisions themselves are
pushed one level further out into `OriginBackfill`, which has no filesystem
dependency at all: see `test/origin_backfill_test.dart` and
[`origin-tracking.md`](origin-tracking.md#3-the-offline-backfill).

```
<mod folder>/
└── .zzz-mod-manager/
    ├── metadata.json
    ├── images/
    │   ├── 01.png
    │   └── 02.jpg
    ├── thumbnails/                  ← card-sized copies, never listed in `images`
    │   ├── 01.png
    │   └── 02.png
    └── layers/                      ← §5
        └── 3f9a0c2e/
            └── Textures/Body.dds.orig
```

```json
{
  "schema_version": 2,
  "uid": "a1b2c3d4e5f60718293a4b5c6d7e8f90",
  "description": "Ellen swimsuit retexture.\n\nSupports **markdown**.",
  "author": "frostbyte",
  "tags": ["swimsuit", "4k"],
  "character_id": "ellen",
  "images": [".zzz-mod-manager/images/01.png", "Preview.png"],
  "origin": {
    "provenance": "downloaded",
    "ingest": { "mode": "separate", "folders": ["Ellen Swimsuit"] },
    "installed_at": "2026-08-01T12:34:56.000Z",
    "downloads": [
      {
        "role": "base",
        "uid": "3f9a0c2e",
        "mod_id": 123456,
        "mod_id_confidence": "exact",
        "name": "Ellen Swimsuit",
        "file_id": 1433843,
        "version_confidence": "exact",
        "archive_md5": "9e107d9d372bb6826bd81d3542a419d6"
      }
    ]
  }
}
```

| Field | Type | Written when | Meaning |
|---|---|---|---|
| `schema_version` | `int` | always | On-disk format version. Missing → assumed `ModMetadata.assumedSchemaVersion`. See [§4](#4-versioning-and-migration). |
| `uid` | `string?` | non-null only | This folder's **identity**, for what has to outlive its name. Opaque, machine-owned, written at install and migrated onto everything else by the scan. See below. |
| `description` | `string?` | non-null only | Free-form, **rendered as markdown** in the UI (`utils/markdown_description.dart`). Users can paste rich text and get markdown — see the clipboard-HTML note in `CLAUDE.md`. |
| `author` | `string?` | non-null only | Who made the mod, as the user wants it shown. Written by Edit info and by an install from the mod page's submitter ([`metadata-autofill.md`](metadata-autofill.md)); shown in place of the submitter of a page the session holds. Cleared by saving it empty. |
| `source_url` | `string?` | **read-only legacy** | The mod's page URL as older builds wrote it. Nothing produces it now; it is the offline backfill's only input, and it is written back only while the `origin` block names no mod — see [§4.1](#41-a-key-that-is-only-read). |
| `tags` | `string[]` | **always** (even `[]`) | Arbitrary user tags. Shown as badges on the Library's details panel and edited in *Edit info*; the metadata autofill fills them from the mod page when empty. All mods can be narrowed to one, picked in the command palette ([`command-palette.md`](command-palette.md) §8). |
| `character_id` | `string?` | non-null only | Canonical character/category id. Normalised through `canonicalCharacterId()` (`utils/zzz_characters.dart`) on read. |
| `character_member` | `string?` | non-null only | The member of `character_id`'s agent the mod changes, such as `eldreda` for Sunbringer; absent means the whole agent ([`agent-members.md`](agent-members.md) §4). Written only when set. Set only to a member the agent lists (`storedMember()`). A stored member the agent doesn't list (a roster change, a hand edit) is read as none. Additive, so `schema_version` stays 2. Not mirrored to `config.json`'s `mod_character_tags`. |
| `images` | `string[]` | **always** (even `[]`) | Gallery, **relative to the mod folder root**. First entry is the cover. |
| `origin` | `object?` | non-null only | Where the mod came from. **Machine-owned** — see below. |

### `uid` — the identity a rename cannot take away

**The folder name is this app's identity for a mod, and it is the right one almost everywhere.**
`config.json` keys `active_mods`, `favorite_mods`, `mod_notes` and `mod_character_tags` by it, and `renameMod` migrates all four — which works because a rename *through the app* is an event the app can see.

A rename in a file manager is not. No hook runs, nothing migrates, and anything
filed under the old name is stranded silently. What that costs depends on what
was filed there:

| Filed under the name | Cost of an outside rename |
|---|---|
| favourite star, note, active link, character tag | a star, a note, a dangling link, a tag the sidecar already carries |
| **saved versions** (`<appData>/backups`) | every rollback point for that mod, unreachable **and** exempt from pruning, because retention protects each name-group's newest entry forever |

So saved versions key by `uid` and a rename becomes a non-event, inside the app
or outside it. `ModUid` (`services/mod_uid.dart`) is the only thing that ever
assigns one.

- **Opaque, and never parsed.** 32 hex characters from `Random.secure()`. Not
  derived from the folder name, the install date or the origin block: a derived
  id changes when the thing it derives from changes, which is the failure being
  fixed.
- **Assigned at install, and to everything else on the scan.** Three callers,
  and which one runs is the whole of the policy:

  | When | Call | Why that one |
  |---|---|---|
  | a mod is installed | `ModUid.assign` | the folder is new, so any uid *inside* it came from whoever shared it |
  | a mod is scanned and has none | `ModUid.assign`, via `loadOrMigrate` | the catch-up for a library that predates this |
  | a snapshot is about to be taken | `ModUid.ensure` | the guarantee — no identity, no snapshot, and so no write |

  **An inbound uid is dropped, exactly as the inbound `origin` block is**, and
  for the same reason: the ingest copies `.zzz-mod-manager/` wholesale on
  purpose (so a shared folder keeps its author's description and gallery), so a
  folder can arrive holding someone else's identity. Inheriting it would give
  two mods one identity the moment the same shared folder is installed twice —
  and one snapshot group between them, where an update to either prunes the
  other's history.
- **The scan pass is the migration**, in the shape [§4](#the-migration-hook)
  requires of one: idempotent (a mod that has one costs a read) and offline. It
  is the whole library rather than the mods that look like they need it, because
  what needs it is a *later* event — the first snapshot, taken long after any
  rename that would have stranded it.
- **Machine-owned, so it is carried through every save**
  (`replaceUserFields`, `copyWith`, `withOrigin`). A new machine-owned field
  left off those lists is erased by the first description edit — see
  [§3](#modinfoorigin-is-read-only-and-why-that-was-allowed) for the same hole
  paid for once already with `origin`.
- **Additive, so it does not bump `schema_version`.** Absence is unambiguous
  ("has not needed one"), unlike the 1 → 2 case in
  [§4](#when-to-bump-it).

Two things it deliberately does not fix:

- **A folder duplicated in a file manager carries a duplicated uid**, and both
  copies then claim one history — where an update to either prunes the other's.
  The *install* path is not this case (it assigns rather than inheriting); a
  copy made outside the app is, and the scan is where it would have to be
  caught. Filed, and pinned by a test so it is a known shape rather than a
  surprise.
- **A deleted sidecar orphans the history it named.** The mod takes a fresh uid on its next scan,
  and the old group is cleared the next time the user clears the saved versions of mods they no longer have, in Settings' Storage section.

### The `origin` block

Written by `ModMetadataRepository.recordOrigin()` and amended by `updateOrigin()`,
modelled by `ModOrigin` (`lib/models/mod_origin.dart`). Every sub-field is optional
except `provenance`, and **anything equal to its read-side default is omitted**, so
the common block is the four keys shown above rather than fifteen mostly-null ones.

**A folder is a stack of downloads plus the facts a folder has exactly one of**,
and the split between the two is the only structural decision in the block. What
a folder has one of sits on `origin`; everything that describes *a download*
lives on an entry in `downloads`.

| On the folder | Meaning |
|---|---|
| `source` | Which service, e.g. `gamebanana`. One folder, one service: a stack whose layers came from different sites is not a shape this app installs. |
| `provenance` | `downloaded` \| `imported_archive` \| `imported_folder`. How the folder got here. |
| `installed_at` / `installed_at_is_proxy` | When, and whether that was observed or derived from file mtimes. One folder, one install date. |
| `tracking` | `auto` \| `off` (the user declared the mod local). **Never per layer** — "it's my own" is a statement about the folder, a per-layer mute would be a second switch on one card, and the installed-mods index depends on there being exactly one. |
| `ingest` | `mode` (`separate`/`combined`), `folders` (archive-relative **basenames**), `sibling_group`, `patch_shaped` (this download **replaces rather than adds** — either it brought `.ini` files and none of the content they reference, or it brought game assets and no `.ini` to load them; see [`applying-updates.md` §2](applying-updates.md#2-patch-detection). Knowable only at install), and `patch_files` (below). The layout is the folder's because it is what the mod's own `.ini` paths were written against. |
| `downloads` | **The stack, bottom-most first.** Absent when empty, which is every mod the offline backfill could derive nothing about. |

| On each download | Meaning |
|---|---|
| `role` | `base` at index 0, `patch` above it. **Redundant with the position**, which is the authority — see below. |
| `uid` | **What names the layer within its folder**: 8 lowercase hex characters, unique in the stack, opaque and never parsed. A page id cannot be that name: a patch dragged in from disk has none, and one page can be the base and a patch at once. It stays with the layer through a reorder, an update of that layer and a rebind; a base replaced by its own update keeps the old base's. Given by the ingest and by the stack operation that adds a layer (`withBase`, `withBaseInserted`, `withLayerOnTop`, `withPatches`), which gives a fresh one to an added layer whose uid another layer already has, so no operation leaves two layers with one; and by the scan to a layer read without one. A value that is not 8 to 32 lowercase hex characters, or one a lower layer already has, is read as none and replaced on the next scan. Additive, so `schema_version` stays 2. |
| `mod_id` / `file_id` | Remote handles. A mod publishes many files, so both are needed to say what is installed. `mod_id` may be absent: a patch written in from a local archive has no page, and the layer is still worth recording. |
| `name` | The mod page's title as the app last saw it, **for display only**: written by the install, the tracking dialog and every update check, rewritten when the page's title changes, and cleared when the layer is rebound to another mod. Never read to work out which mod a layer is; `mod_id` is that. See [`origin-tracking.md` §10](origin-tracking.md#where-it-is-shown). |
| `mod_id_confidence` / `version_confidence` | `exact` \| `user` \| `inferred` \| `assumed_latest` \| `unknown`. Identity and version resolve independently, so they carry separate confidences. What each tier means and who may write it: [`origin-tracking.md`](origin-tracking.md#1-two-axes-confidence-and-provenance). |
| `version` / `version_label` | `version` is a version string; `version_label` is the author's free-text *variant* marker ("white hair ver"). **Never conflate them** — that makes two variants of one release look like two releases. |
| `file_name` / `file_uploaded_at` | The filename and upload date GameBanana listed for `file_id`, **for display only**. Kept because "You have" reads them off the page's file list, and a file its author deleted from the page leaves nothing there to read; from these the update dialogs and the Updates page still name the file, saying it is no longer on its page only when the update check found it gone ([`update-checks.md`](update-checks.md) §3). Written with `file_id` by every write that records a file off a page (an install, an update or reinstall, a patch placed from either, a file picked in the tracking dialog or recorded by its bulk pass, a layer named with its file), replaced by the next such write, and cleared with `file_id` by "I don't know which file", Mark as current, "Update it" from a dropped folder ([`importing-mods.md`](importing-mods.md)) and a rebind. Absent on a layer written before they existed, which reads as none; additive, so `schema_version` stays 2. |
| `archive_md5` | md5 of the archive **this layer** came from. |
| `baseline_remote_date` | For `assumed_latest`: only flag remote files newer than this. Per layer, because the downloads arrived at different times. |
| `updates_dismissed_until` | "I have seen what this mod published up to here and I don't want it." A **date rather than a file id**, so it expires by itself the moment something newer appears; cleared when that layer is rebound. Per layer, and that is the point: waving away the patch's release must not silence the mod it patches. Not the same as `tracking: "off"`, which silences the folder forever. See [`update-checks.md`](update-checks.md#4-dismissing-an-update). |
| `files` | Which files this layer laid down (below). |

### `role` is written from the position, and loses to it on read

The list is ordered bottom-up, so index 0 is the `base` and everything above it
is a `patch`. The tag is written from the index every time; on read, a tag that
disagrees with its index **loses**, and the disagreement is logged under the
`sidecar` tag.

It is stored for two reasons. A sidecar is a file people open and share, so a
hand edit that reordered the list would otherwise change what every entry means
in silence — and `"role": "patch"` on the second entry tells a reader what the
ordering means without their having to know the rule.

**`base` is not "is a whole mod".** For a folder the app recognised as
patch-shaped and whose real base nobody has named, the patch is the bottom of the
stack that exists and carries that role; `ingest.patch_shaped` is the separate
fact that the folder's own ingest was a patch, which position cannot express.

### What the stack replaced, and why

The block used to keep **one** download in `origin`'s own fields and the rest in
a `companions` list with a role *relative* to it — and which one landed where was
**install order**. Patch a mod and the mod was primary; install the patch first
and name the mod afterwards and the patch was. The folders were physically
identical and the records were mirror images, so every reader paid to undo it,
and one operation — taking a patch back out — could not be expressed at all for
one of the two orderings.

Reading a block in that shape still works: with no `downloads` key,
`ModOrigin.migrateFlatBlock` reads it as `[base companions…, own, patch
companions…]` — the ordering the old code already derived at read time, which is
what makes the migration lossless rather than a guess. The next save emits a
stack. It needs no version bump: the flat shape never shipped (2.2.2 predates the
whole `origin` block), so the only sidecars in it were written by development
builds.

### The file record: `files` per download, `patch_files` for the folder

**Which files each download in this folder laid down**, in the spelling they have
on disk. Absent when empty, which is every sidecar written before this existed.

```json
"ingest": {
  "mode": "separate",
  "folders": ["Ellen Swimsuit"],
  "patch_files": ["Textures/Body.dds"]
},
"downloads": [
  {
    "role": "base", "mod_id": 585282,
    "files": [
      { "path": "ellen.ini", "role": "added", "bytes": 2048 },
      { "path": "Textures/Body.dds", "role": "added", "bytes": 5242880 }
    ]
  },
  {
    "role": "patch", "mod_id": 605460,
    "files": [
      { "path": "Textures/Body.dds", "role": "replaced", "bytes": 4194304 }
    ]
  }
]
```

It is what makes a mixed folder rebuildable: writing a newer *base* into it means
taking the patch out, writing the base, and placing the patch back on top, and none
of that is possible without knowing which files are the patch's. Like
`patch_shaped`, it **cannot be worked out later** — a mixed folder is
indistinguishable from an ordinary one — and it is recorded rather than
re-downloaded because a patch's mod page can be gone by the time the base updates.

**Per download, on the layer that wrote it.** One flat list on the folder cannot
say whose a file is, and a folder can legitimately hold two patches, two from one page included ([`origin-tracking.md`](origin-tracking.md#two-layers-of-one-page)).
Without the attribution, only "remove every patch" is expressible.

Three fields, and each earns its place:

| Field | Means |
|---|---|
| `path` | Relative to the mod folder root, `/`-separated, **on-disk spelling**. These paths open and delete files; a lower-cased one deletes nothing on Linux and leaves a second copy behind. Normalise at the point of comparison instead. |
| `role` | `added` — nothing was at this path, so it goes when the download does. `replaced` — the download wrote over something, which has to come back. On a patch it is relative to the base: `replaced` means the base has a version of this path, and every patch recording one path carries the same role, that of the lowest of them. A patch placed over another patch's `added` file records `added` too, since taking both out leaves nothing there. The scan and every write that moves files bring a record that disagrees into line. |
| `bytes` | Size when written. Absent when it could not be read, which is **not** the same as an empty file: this exists so a folder's downloads can be weighed, never so a file can be verified. |

**An unrecognised `role` reads as `replaced`, which inverts the usual rule and
for the same reason it exists.** Every other lenient parse here resolves an
unknown to the weakest claim, because the risk is acting on a permission we do
not have. Here the weak answer is the dangerous one: `added` is what licenses a
**delete**. Leaving a file behind is recoverable; deleting the mod's own file is
not.

**`patch_files` stays a plain `string[]`, permanently**, and is written as the
union of every layer above the bottom of the stack (`derivedPatchFiles`,
`services/folder_downloads.dart`). That is compatibility rather than duplication:
`ModIngest` filters that key to strings, so an already-released build reading
per-download objects there would see *no* patch files and flatten the patch away
on the next base update. New code never reads it as the source of truth, and a
folder with no per-layer registries is left with whatever `patch_files` it
already had rather than having it rebuilt to nothing.
Taking out the last patch that lists its files empties it, since what it named left with that patch (`withoutPatchLayer`, `services/patch_record.dart`); a hand-written list beside patches that list no files of their own is kept.

Two things follow from all of it, and both bite:

- **It describes what the app wrote**, so it goes stale if the folder is edited by
  hand. Read with an existence check: a path that is gone is reported and skipped,
  never restored.
- **Empty is "unknown", never "this download wrote nothing".** Everything
  installed before the record existed has none, so no reader may treat absence as
  a claim.

See [`applying-updates.md` §6](applying-updates.md#which-files-are-the-patchs).

### `.zzz-mod-manager/layers/` — each layer's own version of a shared file

Not part of `metadata.json`, but it lives in the same directory and the sidecar's registry is what explains it: one folder per layer `uid`, holding that layer's version of each file another layer is on top of, under its real path with a **`.orig`** suffix.

Why it is in the mod folder rather than beside the snapshots, why every stored file is renamed, which version is where, and when a store no layer names is swept away are all in [`applying-updates.md` §5](applying-updates.md#every-layers-own-version-is-kept-in-the-folder).
Development builds kept a `replaced/<page id>/` here instead; the scan converts it ([`migrations.md`](migrations.md)).
Beside the stores, `layers/moving.json` exists while a reorder of the patches moves files, after one that stopped part-way, and after one whose delete of it failed: each path whose top changes (`pairs`, each `path` as spelled on disk with the uids of the layer on top before, `from`, and after, `to`), and whether the mod was on when the reorder started (`was_on`, false when missing). The next write that moves files in the folder reads it first, deletes it once nothing is left to put back, and then turns the mod back on when `was_on` is true ([`applying-updates.md` §5](applying-updates.md#every-layers-own-version-is-kept-in-the-folder)).

**No `schema_version` bump for any of this.** `origin` itself has not shipped, and
the rule in [§4](#4-versioning-and-migration) is that the whole unreleased cycle
is one format: a library goes from 1 to 2 in a single step and never observes
anything in between.

Three rules are load-bearing rather than stylistic:

- **An unrecognised confidence value parses to `unknown`, never upward.** A
  future build inventing a stronger tier must not be read by this build as a
  claim it can act on.
- **`ModOrigin.fromJson` never throws, for any input.** A sidecar travels with
  its folder, so one can arrive from a stranger holding `"mod_id": "123"`. A
  throwing cast would propagate into `ModMetadataService.read`, which catches and
  returns null — and since that method cannot tell "missing" from "corrupt", the
  sidecar would then be **replaced wholesale on the next save**, destroying the
  user's own description, tags and images.
- **On any ingest we did not download ourselves, the inbound `origin` is
  dropped.** `_copyDirectory` copies a source folder's `.zzz-mod-manager/`
  wholesale, so a mod passed around on Discord arrives carrying someone else's
  block — a claim about a remote file we never made, on the field that decides
  which mod page this folder is checked against and which file the Update button
  would write over it. `recordOrigin` enforces this *by construction*: it never
  reads or merges the inbound block, and `ModMetadata.withOrigin()` replaces the
  field outright. There is no branch where a stranger's block survives, and so
  none to get wrong. The user-facing fields are kept — those travelling is the
  whole point of a sidecar.

`archive_md5` deserves its own warning: it is a **matching key, never an
integrity or authenticity claim**. It exists only because GameBanana publishes
one per file, which is what lets a *hand-supplied* archive be identified exactly.
md5 is cryptographically broken and deliberate collisions are constructible —
harmless here precisely because a match grants no trust: it sets a version label,
skips no security check, and doesn't change what gets extracted. Never render a
match as "verified" or with a shield icon; the honest phrasing is "byte-identical
to file X on the mod page". If real integrity is ever wanted, add sha256 alongside
rather than reinterpreting this field.

### Field rules that aren't obvious from the type

- **`source_url` is not written, and nothing reads it but the backfill.** It held
  the mod's page as free text the user could edit — a second answer to "which mod
  is this?" beside the [`origin` block](#the-origin-block)'s `mod_id`, editable
  where the answer that actually drives the update check was not. The block
  answers it now and every link the app shows is built from it
  (`utils/url_utils.dart`), so nothing here produces a url at all. What the key
  still does is [§4.1](#41-a-key-that-is-only-read).
- **`images` entries are relative paths, always.** Two valid shapes: a file we
  imported (`.zzz-mod-manager/images/01.png`) or a file the mod author shipped
  (`Preview.png`). On load they're resolved to absolute paths and **silently
  dropped if the file no longer exists**, so a stale entry degrades rather than
  erroring. `ModMetadataRepository.save()` discards any path that resolves outside the mod
  folder — call `ModMetadataService.importImageFile()` first to bring it inside.
- **Imported images are named `NN.<ext>`**, numbered by
  `_nextImageIndex()` (max existing number + 1). The extension follows the source
  file, so the gallery is a mix of `.png`/`.jpg`.
- **An imported still image wider than a card gets a thumbnail** at
  `.zzz-mod-manager/thumbnails/NN.png`, `AppConstants.modCardDecodeWidth` wide
  (`services/cover_thumbnail.dart`). It is derived state: not listed in `images`,
  written best-effort, deleted with its image by `removeManagedImage()`, and every
  card reads it through `coverFileFor()`, which falls back to the original when it
  is missing. Only an import writes one: a cover imported by an older version
  keeps loading from the original until it is re-added through the edit dialog,
  so a `thumbnails/` folder with fewer entries than `images/` is the expected
  state of an upgraded library. The gallery viewer and the lightbox always read
  the original. A
  shipped `Preview.png` never gets one — the app writes nothing beside a mod
  author's files — and neither does a `.gif` or `.webp`, whose copy would keep one
  frame of an animation.
- **`character_id` empty or `"unknown"` is normalised to `null` on save.** Treat
  "no character" as absence, never as the literal string `unknown` on disk. This
  holds on *every* route in: `ModMetadataRepository.save()`, `setCharacter()` (which also
  drops the `config.json` mirror rather than storing the placeholder), and the
  legacy migration, which maps a `config.json` value of `"unknown"` to absence
  instead of copying it into a new sidecar. The placeholder is a **runtime**
  convention — `_buildModInfo()` substitutes it for the UI — and it must not
  round-trip back to disk from there.
- **`character_member` goes with `character_id`.** `replaceUserFields()` keeps it only when the character's agent lists it, and `setCharacter()` takes it as an optional `member`, so a retag that names none files the mod under the whole agent and a member never survives a move to another agent.
- **A missing cover doesn't mean no image.** When `images` yields nothing,
  `_buildModInfo()` falls back to scanning the folder for
  `AppConstants.imageFileNames` (`Preview.png`, `preview.png`, `thumbnail.png`,
  `icon.png`), which is why a mod can display a thumbnail while its `images`
  array is empty on disk. The fallback is resolved at scan time, but it is **not**
  purely runtime: `_findModImage()` returns a path *inside* the mod folder, so the
  next metadata save relativises it to `Preview.png` and writes it into `images`.
  In other words the array is empty only until the user's first edit.

### Save semantics: three classes of field

`ModMetadataRepository.save()` builds the sidecar **from scratch** out of
the in-memory `ModInfo` rather than patching the existing file. That is
deliberate and must stay: `copyWith`-style merging can't tell "unchanged" from
"the user cleared this field", so merging would make emptying a description
impossible.

But full replacement is only correct for fields `ModInfo` actually carries. The
sidecar really has **three** classes of field, and only the first may be sourced
from `ModInfo`:

| Class | Examples | Save behaviour |
|---|---|---|
| **User-editable** | `description`, `author`, `tags`, `character_id`, `character_member`, `images` | Replaced wholesale from `ModInfo` — clearing must work |
| **Machine-owned** | `schema_version`, `origin`, `source_url` | Carried over from the file on disk, never sourced from `ModInfo` |
| **Unknown / future** | any key this build doesn't recognise | Passed through verbatim via `ModMetadata.extra` |

`source_url` is in the second class rather than the first, which reads oddly for
a field a user once typed: nothing sources it any more, and a save that dropped
it would take the backfill's only input away mid-scan ([§4.1](#41-a-key-that-is-only-read)).

All three are handled by one method, `ModMetadata.replaceUserFields()`, which is
what `ModMetadataRepository.save()` calls on the copy read from disk:

```dart
final existing = await _metadataService.read(modFolder);
final metadata = (existing ?? const ModMetadata()).replaceUserFields(
  description: …, author: …, tags: …, characterId: …, characterMember: …, images: …,
);
```

It replaces every user-editable field wholesale (so clearing still works) and
carries `schemaVersion`, `origin` and `extra` over from `this`. The design does the
remembering for you, in both directions:

- **Every parameter is required**, so adding a user-editable field is a *compile
  error* at each save site — which is what you want, since a forgotten one is
  erased on the first edit.
- **The method never touches machine-owned fields**, so adding one (the origin
  block) needed no change here at all.

`save()` is not the only caller. `applyRemoteMetadata()`
([`metadata-autofill.md`](metadata-autofill.md)) goes through the same method with no
`ModInfo` in sight, passing the existing value for every field it is not filling.
That is the mechanism working as designed: a user-editable field is replaced
wholesale by *whoever* writes, so the way to leave one alone is to hand back what was
already there — never to omit it.

### Unknown keys: `extra` and `knownKeys`

`ModMetadata.knownKeys` is the set of keys this build understands.
`fromJson` routes everything else into `Map<String, dynamic> extra`, and `toJson`
re-emits those entries **after** the known keys — so a file this build wrote
comes back out unchanged, byte for byte.

That ordering is a convenience, not a contract: a *newer* build's file with its
own keys interleaved mid-object gets them collected to the end on the next save.
Harmless, but don't build anything that depends on key order.

Two rules:

- **Adding a typed field means adding its key to `knownKeys`.** Miss it and the
  field round-trips through `extra` *as well*, shadowing the typed one. The test
  `knownKeys matches the full set of typed keys` guards this by asserting set
  *equality* against a fully-populated fixture — a subset check would not, since
  most keys are emitted conditionally and a new field left null emits nothing.
  The fixture is therefore part of the guard: **add the new key there too**, or
  the test is blind to it.
- **`toJson` filters `extra` against `knownKeys`, not against what it just
  emitted.** This is load-bearing, not belt-and-braces: three known keys are
  written conditionally (`if (description != null)`), so filtering the other way
  would let a stale `extra['description']` reappear in the output precisely when
  the user *cleared* the description — resurrecting the field the
  full-replacement design exists to let them delete.

`extra` is opaque: never inspected. It is also `Map.unmodifiable` on every path
it arrives through (`fromJson`, `copyWith`, and the const default), so mutating
it throws rather than quietly editing a map shared with another instance.

#### Consequence: an inbound sidecar's unknown keys persist

This cuts both ways. `_copyDirectory()` copies a source folder's `.zzz-mod-manager/`
in wholesale, so a mod folder from Discord or a friend arrives carrying **someone
else's** sidecar. An earlier build stripped anything it didn't recognise on the first
metadata edit — which accidentally scrubbed a foreign `origin` block. Now it is
preserved faithfully, forever.

That is why dropping the inbound `origin` on any ingest we did not download ourselves
is **load-bearing** rather than merely prudent, and why it is enforced by
construction ([above](#the-origin-block)). Without it, a stranger's folder asserts
`exact` confidence we never established — the tier at which the app stops hedging,
points the update check at a mod page nobody chose, and offers to write a file
from it over the user's folder.

#### The failure mode this prevents

Before `replaceUserFields` and `extra` landed, a machine-owned or unrecognised
field was destroyed by an **unrelated** user action — which made it look like data
vanished at random. Kept here because it's the reason the rules above exist:

1. A mod is installed from the marketplace; the sidecar gets an `origin` block. ✅
2. A scan runs. `_buildModInfo()` builds a `ModInfo`, which has no `origin` field,
   so it isn't carried into memory. Disk is still intact.
3. A week later the user edits the mod's **description**.
4. The save path constructs a fresh `ModMetadata` from `ModInfo`. There is no
   `origin` to pass, so it's absent.
5. `write()` overwrites `metadata.json`. **The origin block is gone** and the mod
   silently reverts to untracked.

#### Known gap: a corrupt sidecar is still replaced wholesale

`read()` returns `null` for both "no file" and "unparseable file", so a corrupt
`metadata.json` is overwritten entirely on the next save — unknown keys included.
Unlike the case above this destroys *everything*, not just the tail.

Not fixed, deliberately: a real fix needs a policy decision (refuse the write and
surface an error? side-copy to `metadata.corrupt-<ts>.json`?) and changing
`read()`'s signature, which ripples into `loadOrMigrate()` — it reads
`null` as "migrate me" — and `autoTagAllMods()`. Half-fixing it on a read path,
by writing a backup file during a scan, is worse than leaving it documented. The
behaviour is pinned by a test so it stays deliberate.

#### Rules when adding a field

- **User-editable field?** Add it to `ModMetadata`, `ModInfo`, *and*
  `ModMetadata.knownKeys`, then add the parameter to `replaceUserFields()`. The
  last step breaks the build at every save site until each one passes it — which
  is the point.
- **Machine-owned field?** Add it to `ModMetadata` and `knownKeys`, and carry it
  in `replaceUserFields()`'s body alongside `schemaVersion`, `origin` and `extra`. Do
  **not** route it through `ModInfo` — that's what makes it vulnerable to step 4
  above. Save sites need no change.

### Never-recreate rule

`ModMetadataService.write()` and the image helpers bail out if the mod folder
doesn't exist, instead of relying on `create(recursive: true)`. This prevents the
**"ghost folder" bug**: a mod renamed out from under a still-open edit dialog would
otherwise be re-materialised as a folder containing nothing but our sidecar.
Preserve this guard in any new write path.

### One read-then-write per folder at a time

A write puts back the whole sidecar it read, so two writers that interleave on one folder leave only the later one's changes: a check saving a page title while the user saves Edit info would put back the description from before the edit.
Writers run whenever they like (a check nobody pressed, a dialog, a scan), so the order cannot be arranged by the callers.

- **Every read-then-write of a sidecar runs inside `lockSidecar`** (`services/mod_metadata_service.dart`), which queues it behind any earlier one for the same folder. Different folders do not wait for each other. A new write path that reads, changes and writes a sidecar goes through it too.
- **A locked section never takes the lock again**, directly or through a method that does. The queue is not re-entrant, so the inner call waits for the outer one to finish and the outer one waits for the inner: it hangs, with no error and nothing in the log.
- A failed writer does not hold up the next one.

### A save replaces the file whole

A save writes `metadata.json.tmp`, flushed to disk, and renames it over `metadata.json` (`utils/replace_file.dart`), so one killed part-way leaves the old sidecar whole, `uid` and `origin` included. A leftover `.tmp` is never read, and the next save writes over it.

- **On Windows the rename fails while anything has the file open**, the app's own scan included, so a save that finds it in use tries once more after 100 ms.
- **The rename needs the folder to be writable, not the file.** On Linux a read-only `metadata.json` is replaced all the same.
- **`checkWritable` says whether a save would work**, by replacing the file with its own bytes. A write that changes a mod's files asks it first ([`applying-updates.md`](applying-updates.md) §6).

### Nothing in a sidecar that says nothing

The rule was **no `.zzz-mod-manager` directory at all** for a mod with nothing
worth saving: users who never touch metadata shouldn't find new files appearing
inside their mods.

**Every mod now gets one, because every mod gets a `uid`** — and that is a
change of scope rather than of principle. What the rule protects against is a
file that carries no information; an identity is information, and it is the one
piece a mod cannot acquire later without having already lost something. A folder
that waits for its first snapshot to be identified is a folder whose history any
rename in the meantime has stranded, silently, with no way to tell that from a
deletion. So `loadOrMigrate()` writes for every mod, once, and `isEmpty` counts
a uid as content.

The user answering "not from GameBanana / it's my own" is the other thing that
has to be recorded somewhere
([`origin-tracking.md`](origin-tracking.md#what-it-is-allowed-to-write)).

What has not changed: **nothing else is invented to fill a file.** No origin
block is written for a mod whose `source_url` names no mod page, no
`character_id` is written for an untagged mod, and a second scan of a mod with
nothing to derive is a read and no write at all.

---

## 3. `ModMetadata` vs `ModInfo`

Easy to confuse, since their fields overlap almost entirely:

| | `ModMetadata` | `ModInfo` |
|---|---|---|
| Defined in | `models/mod_metadata.dart` | `models/character_info.dart` |
| Role | **On-disk shape** of the sidecar | **Runtime view** of a mod for the UI |
| Paths | relative to the mod folder | absolute |
| Extra fields | — | `id`, `name`, `isActive`, `isFavorite`, `keybinds`, `imagePath` |
| Persisted? | yes, it *is* the file format | no |

`ModInfo` is assembled by `ModManagerService._buildModInfo()` from three sources:
the sidecar, the filesystem (active-link state, image existence), and
`config.json` (favourites, legacy character tag).

`ModInfo` has **no** `toJson`/`fromJson`, and must not gain them. It is a runtime
view, not a storage format: it holds absolute image paths and per-install state
(`is_active`, `is_favorite`, `keybinds`), all of which violate the split rule in
[§1](#the-split-rule). The only mod-level persistence is the sidecar, and
`ModMetadata` is its shape. (A dead pair did exist here; it was deleted precisely
because someone fixing the save path could have mistaken it for the sidecar
format.)

`ModMetadata.isEmpty` is what enforces the "don't write empty sidecars" rule in
`ModMetadataRepository.loadOrMigrate()`. Note it counts unknown keys as content — they're
someone else's data, and dropping them is what `extra` exists to prevent.

One remaining vestigial pair, recorded so it isn't rediscovered:
`KeybindInfo.toJson`/`fromJson` and `CharacterKeybinds.toJson`/`fromJson` have no
callers anywhere. Keybinds are parsed from `.ini` files at scan time and never
persisted. Harmless — unlike `ModInfo.toJson`, there's no sidecar to confuse them
with — but deletable in any pass that touches `models/keybind_info.dart`.

### `ModInfo.origin` is read-only, and why that was allowed

`ModInfo` carries the `origin` block, and **nothing may write it back**. It is
populated in `_buildModInfo()` from the sidecar that was read there anyway, so
carrying it costs no extra I/O, and it is the only field on the runtime view with
a one-way contract: set it in memory and the value is simply lost on the next
scan.

An earlier decision banned `origin` from `ModInfo` outright. That ban was correct
when written, and the hazard it named is the one walked through in
[§2](#the-failure-mode-this-prevents): `save()` used to build a fresh
`ModMetadata` out of the runtime view, so an unrelated description edit rebuilt
the sidecar with no origin block and silently erased it. What changed is the
mechanism, not the danger. `save()` now reads the sidecar and calls
`replaceUserFields()` on *that* copy; the method carries `origin` over from disk
and **takes no `origin` parameter**, so there is no route through which a value
set on `ModInfo` could be persisted. `setCharacter()` goes the same way.

The alternative was worse than it sounds: every status badge is rendered from
`ModInfo`, so keeping the block out of it meant re-reading and re-parsing every
sidecar in the library to draw data the scan had already parsed and thrown away.

Two rules keep this safe, and both are pinned by tests in
`test/mod_metadata_repository_test.dart`:

- **An origin forged on `ModInfo` can never reach disk.** The test writes a real
  origin block, then saves a `ModInfo` carrying a *different* one at `exact`
  confidence, and asserts the file still holds the original.
- **Adding a user-editable field still goes through `replaceUserFields()`**, i.e.
  the compile-error mechanism in
  [§2](#save-semantics-three-classes-of-field) is untouched. `origin` is not an
  exception to that rule; it is on the other side of it.

**The cost of this, and it is not free.** Putting the block on the runtime view means the library's rescan guard has to *notice* it.
A guard that leaves `origin` out judges a mod resolved through the resolve dialog unchanged after the rescan has re-read it correctly, and the card goes on rendering its old status badge, with nothing thrown and no test failing.
So `ModOrigin` has full value equality, and the guard compares whole `ModInfo` values ([`library-screen.md`](library-screen.md) §4): **a new field on either model is covered the day it is added** rather than the day someone remembers a list.

---

## 4. Versioning and migration

### What `schema_version` means

It marks the **on-disk format** of one sidecar. It is not the app version and not
a feature flag. `ModMetadata.currentSchemaVersion` is the version this build
writes.

Current version: **2** — the format that carries the `origin` block.

**A sidecar with no `schema_version` is assumed to be `1`, not "current"**
(`ModMetadata.assumedSchemaVersion`). The key has been written on every save since
v1, so its absence dates the file.

### When to bump it

Bump only for changes an older build would **misinterpret** — a field changing
type or meaning, or a value being restructured. Do *not* bump for purely additive
fields: older builds ignore keys they don't know, so adding one is backward-safe
in the read direction.

The write direction is the dangerous one. Because saves replace the file
([§2](#save-semantics-three-classes-of-field)), a build will *strip* any key it
doesn't recognise.

**`fromJson`/`toJson` round-trip unknown keys verbatim**, via `ModMetadata.extra`
— see [§2](#unknown-keys-extra-and-knownkeys). A sidecar is an interchange format,
so the posture is "don't care what else is in there, as long as the keys we need
are present". That is what makes a purely additive field backward-safe in *both*
directions, not just the read one.

**Worked example — the `origin` block bumped it to 2, and the rule above did not
require that.** `origin` is a new key; nothing changed type or meaning, older
builds tolerate it, and strictly nothing breaks without a bump.

It was bumped anyway, which is worth recording because it refines the rule rather
than breaking it. The rule above is about *safety* — when a bump is mandatory. It
is silent on when one is merely **useful**, and here it is: without a version, a
sidecar holding no `origin` is ambiguous between "written before origin existed"
and "written by a current build; this mod is genuinely untracked". Those are
different facts and every future reader of this format will want to tell them
apart. The cost side of the ledger turned out to be near zero — no code branches
on `schema_version`, and a build reading a higher number than it knows carries it
through untouched.

So the working rule is: **bump when the format changes in a way an older build
would misinterpret, or when the version is the only thing that can answer a
question a future reader will actually ask.** Don't bump for a cosmetic field.

**Writing an `origin` block advances the stamp**, via `withOrigin()`, since the
version describes the file's contents — a v1 stamp on a file holding an origin
block would assert the opposite of what is true. It takes the max, so a sidecar
from a newer build is never downgraded on its way past us.

The offline backfill needs no marking of its own: it writes **no sidecar at all**
for a mod it can derive nothing from, so there is no file on which an "already
swept" version could be recorded. Re-sniffing those on each scan is accepted by
design — see the don't-litter rule in [§2](#dont-litter-empty-sidecars).

Two limits worth being explicit about:

- **Unknown-key preservation is forward-only.** Builds already released will keep
  stripping unknown keys, and nothing can change that retroactively. This is why it
  landed *before* any field that's expensive to reconstruct — a stripped `origin`
  means the user has to identify the mod and version again by hand.
- **The residual risk** is confined to folders touched by an already-published
  build — a user who downgrades, or who shares a mod folder with someone running an
  older version. Bounded, and not worth engineering around beyond having landed the
  fix early.

### The migration hook

Migrations run **lazily, per mod, during a normal folder scan** — in
`ModMetadataRepository.loadOrMigrate()`, reached from
`ModManagerService._buildModInfo()`. There is no migration pass over the
whole library and no version-upgrade step at startup.

Two pieces of catch-up work hang off it, and the important thing to understand
is that they are **siblings on opposite branches**, not one pipeline:

```
read sidecar
├── present  → origin backfill        (needs source_url)
└── absent   → legacy migration       (pre-sidecar storage)
```

**Legacy migration** — the older precedent, for storage that predates the
sidecar entirely:

1. Read the sidecar. If present, this branch is not taken.
2. Gather legacy data: the character tag from `config.json`, and
   `<appData>/mod_images/<mod>.png` if it exists.
3. Write the sidecar — always, since every mod gets a `uid`.
4. **Then** delete the legacy image, and only on a write that landed. Until the
   sidecar naming the copy is on disk, the copy inside the mod folder is
   referenced by nothing and read by nothing, so deleting the source first
   loses the image outright.
5. Either way, return usable values in memory — a read-only or unwritable mod
   folder must not break the app.

**A migration that copies and does not delete pays for its data forever**, and
this one did. `<appData>/mod_images/` is keyed by folder name and a rename is
not an event this app sees, so an image whose mod was renamed or deleted since
became unreachable: no scan would look for that name again, and nothing removed
it. Measured on a real library: **17 files, 33 MB, and not one of them named a
mod that still existed.**

So `sweepLegacyImages` runs after each scan and clears what nothing can reach.
The directory has exactly **one** reader — step 2 above, on the branch taken
only when a mod has no sidecar — so a file there is reachable if and only if the
mod it names still exists *and* still has no sidecar. Everything else goes. The
directory empties itself as mods migrate, and nothing recreates it.

**Origin backfill** — for a mod that *has* a sidecar but predates the origin
block. It parses the existing `source_url` for a `gamebanana.com/mods/<id>` link
and records the mod id at `inferred`, plus an install-date proxy. Its decisions,
costs and limits are in
[`origin-tracking.md`](origin-tracking.md#3-the-offline-backfill).

**The branch is the whole design, and getting it backwards makes the backfill
dead code.** `source_url` only exists *in* the sidecar, so the legacy-migration
branch — reached precisely when there is no sidecar — builds its metadata from a
config character tag and an app-data image, and can never have a url to parse.
A backfill chained after the legacy migration would sit where `sourceUrl` is
null by construction and never fire once.

**The identity migration is a third piece, and it is not a sibling of those
two** — it runs on both branches, because a mod may be missing a `uid` whether
or not it has a sidecar. It is also the only one that touches every mod: the
other two fire on evidence (a `source_url` to parse, legacy storage to pull in),
while this one fires on absence.

Follow this shape for new migrations. Two properties matter: it's **idempotent**
(re-running is harmless — a mod that already has a uid costs one read) and it's
**offline** (scans happen on every launch with no network, so a migration must
never require a request).

**Each layer's `uid` rides with the identity migration, as the safety net.** The ingest and every stack operation give a uid to each layer they add, the backfill's base included, so this names only a layer read without a usable one: a record that predates layer uids, a value not shaped like a minted uid, or one a lower layer already has. On the has-sidecar branch, after the backfill, such a stack is given the missing uids (`ModOrigin.withLayerUids`) and saved under `lockSidecar`, reading the sidecar again first. A folder whose sidecar cannot be written keeps those layers without uids, in memory too, for the same reason the mod's own uid is left out there: nothing can be filed under a name that is not on disk.

### 4.1 A key that is only read

`source_url` is the app's first **retired** key, and retiring one is not the same
as deleting it. The field was the mod's page as free text — a second answer to
which mod a folder is, editable where the `origin` block's `mod_id` was not — and
it drove nothing. What it still does is feed the backfill above, so it leaves the
model in one direction only: parsed by `fromJson`, never sourced from `ModInfo`,
and written by `toJson` **only while the block names no mod**.

Three things decide that shape, and each would be a bug the other way round:

- **It stays in `knownKeys`.** Take it out and every existing file's copy becomes
  an unknown key, which [`extra`](#unknown-keys-extra-and-knownkeys) preserves
  verbatim and forever — the exact opposite of retiring it.
- **It is carried like a machine-owned field**, through `replaceUserFields`,
  `copyWith` and `withOrigin`. A user's edit can land in the middle of the scan
  that is backfilling that same mod (the folder walk is an await), and a save that
  rebuilt the file without it would delete the only thing the walk was going to
  read — the backfill's own re-read then finds nothing and writes nothing, so the
  id is lost rather than delayed.
- **It is emitted only while `origin.downloads[0].mod_id` is null.** Once an id
  exists the key has done its job and goes on that save. Until then it is the only
  candidate, including when it names no mod page at all: a mirror or an author
  page is kept rather than discarded, because a later build may parse what this
  one cannot.

The end state is a library that empties the key out as its mods become tracked,
with no version-upgrade step and nothing to run.

# Applying an update

Reference for how the app **writes a newer download over an installed mod**, what it
refuses to do, and how a bad update is undone.

**This documents what the code does today.** Where behaviour is planned but not
implemented, it says so.

> Scope: the mechanism that touches a live install — the wipe and rewrite, patch detection,
> putting a recorded patch back, replaying the recorded install layout, the pre-update
> snapshot and its retention, and rollback. Deciding *whether* a mod has a newer
> version is [`update-checks.md`](update-checks.md); this doc starts once that
> question is answered and the user has pressed Update. What a **fresh install**
> copies from a mod page is [`metadata-autofill.md`](metadata-autofill.md), and the
> `origin` block this path rewrites is [`origin-tracking.md`](origin-tracking.md).

Related: [`../CLAUDE.md`](../CLAUDE.md) for the service/layer architecture.

---

## 1. The mechanism is wipe and write

**Extract to a temp directory, sanity-check it, snapshot, delete everything in the live folder except the sidecar, then copy the new version in.**
What is left afterwards is the new version and nothing of the old one, and nothing decides which old files were whose.
The folder itself is never moved or replaced.

A mod folder is often **mixed**: it holds files from two downloads, because a *patch
mod* was applied into it. Patches replace rather than add — a patch `.ini` carries
the **same filename** as the mod's own and takes its place, and a patch asset
likewise overwrites one of the mod's files. So a mixed folder looks completely
ordinary from the outside: one `.ini`, every referenced file present, nothing extra.
What tells the two apart is the record the patch keeps of the files it wrote, and that record is the one thing the wipe hands back:
an update to the base puts the patch's files back from the snapshot onto the new layout ([§6](#base-first-then-patch--for-both-halves-of-a-mixed-folder)).
A patch nothing recorded goes with the old version, and the update stops to ask before it is written ([§3](#3-a-mod-with-no-file-record)).

Three properties fall out of rewriting in place, each of which a design that swapped the folder for a new one would need machinery for:

- **The active link survives by construction.** Moving the folder would dangle
  `saveModsPath/<name>`, silently switching the mod off.
  Nothing moves, so nothing dangles, and no deactivate → move → reactivate dance is
  needed for link integrity.
- **The folder name never changes.** The new archive's root folder is frequently
  named differently (`Ellen` → `Ellen v2`), and `config.json` keys `active_mods`,
  `favorite_mods` and `mod_character_tags` by folder name. The write never names
  anything, so this is satisfied without a rule.
- **A half-finished extraction never touches the install.** The wipe runs only once
  the archive has been unpacked and checked, so a broken download costs nothing.

The mod **is** still deactivated for the duration, but for **open file handles
only** — the game's loader holds them on Windows and the delete and the copy would
fail against them. It is put back exactly as it was afterwards, active or not.

**Unless the user turned it off meanwhile.** Under One at a time, turning on another of the character's mods turns this one off at once, write or no write ([`library-screen.md`](library-screen.md) §10): turning off is only the link and the shader files coming out, and nothing about the write needs them. The mod is then marked (`turnOffDuringWrite`, beside `whileWritingMod`), and the write's turn back on, on success or failure, leaves it off and places no shader files (`ModManagerActivationPort`'s `leaveOff`). The mark ends with the write. The result then says nothing about turning it back on, so no notice claims a failure. This holds for every write that turns a mod off and back on: an update or Reinstall, a patch installed into it or taken out, a restore, and a reorder of its patches.

A folder the user drops onto a mod they already have is written the same way, with the record afterwards kept apart from a downloaded file's ([`importing-mods.md`](importing-mods.md) §5).

`UpdateApplier._wipe` is the delete: every entry at the folder's root except
`.zzz-mod-manager/`, recursively. `utils/directory_copy.dart` is the copy into the
emptied folder.

**The writes outlive the window that started them.** `prepareUpdate` and `writeUpdate` take no `BuildContext`: they read providers and invalidate through the app's container, never through a window's `ref`, which throws once that window is closed, and a `ref` read after the write would turn a landed write into a failure.
Every update is a job of an update run, one mod's Update and Reinstall included ([`update-runs.md`](update-runs.md) §9): its two stages (`prepareUpdateJob`, `writeUpdateJob`, §11 there) have no window at all, and `DownloadQueueHost` drives them through the app's container.
The one download that still has a window is the named base, the base an install's patch names and the base Make this a patch for… installs (`fetchNamedBase`, [§6](#6-the-order-and-why-it-is-the-safety-argument)): it reads the same container, so a window closed while it prepares or writes leaves the write to finish and the row to say what happened, and one closed while its folders question is open ends it with nothing written.

### What goes, what comes back, and the patch layer's own update

**A base update takes everything.** The loader reads **every** `.ini` in the folder but the ones its `DISABLED*` rule skips ([`library-screen.md`](library-screen.md) §12), so an old version's renamed `.ini` left beside its successor doubles the hotkeys and the overrides, and a shader the author dropped goes on being applied.
Deciding which files were the old version's needs a record that most folders do not have and a set of exceptions for the ones that do, and every exception is a place a stale file can survive.
So nothing is decided: the folder is emptied and the archive's contents are what it holds afterwards.
A file the user merged in by hand, a texture they swapped, a `.ini` they edited — all of it goes with the old version, and the snapshot ([§5](#5-snapshots)) is where it is.
That is a trade made on purpose: a mod broken by a leftover is the app's fault, and a hand edit lost to an update the user pressed is theirs to take back from the saved copy.

**The one thing that comes back is a recorded patch.** `ingest.patch_files` and the
patch layer's own `files` say which paths were the other download's; they are read
back from the snapshot after the base lands and placed onto its layout
([§6](#base-first-then-patch--for-both-halves-of-a-mixed-folder)). A recorded file
that was already gone is named, not restored: the user deleting it was an edit.

**A patch's own update is the exception, because it sits over a base that stays.** `UpdateApplier.applyPatchInto` cannot wipe — taking the base with it is the destruction the layer exists to avoid — so it writes file by file and then takes out what the last patch version recorded and the new one does not place (`services/update_apply/dropped_files.dart`, a set difference against the record, never an inference).
Each file goes where the patch's version belongs: on disk where the patch is the topmost layer recording that path, and into the patch's own store where a layer above records it too, so updating a lower patch never writes over the patch on top of it ([§5](#every-layers-own-version-is-kept-in-the-folder)).
A dropped path comes out the way Take out takes it ([§6](#taking-a-patch-back-out)): where the patch was on top, the version under it comes back, and what nothing is under is deleted; where a layer above records the path, the file there is that layer's and stays, and only the patch's own copy leaves its store. Three things it refuses to touch:

| What | Why |
|---|---|
| a file **the new patch's own `.ini` still names** and the archive did not carry | removing it would break a working mod on the update meant to improve it |
| a recorded file that is **already gone** | the user deleting it since is an edit rather than damage |
| a path where **the version under it was never kept** | deleting it would leave a hole where the mod's file used to be |

A path left in place for the first or the last reason stays in the patch's record, so the folder never holds a file no layer accounts for.

One caveat worth knowing rather than discovering:

- Shaders are picked up by **filename convention**, from the single directory
  `override_directory` names in `d3dx.ini`, never from a mod folder. A mod's own
  `ShaderFixes/` is copied there while the mod is on ([`shader-fixes.md`](shader-fixes.md)),
  and the update switches the mod off before writing and on after, so the copies
  follow the new version. Here it is an ordinary folder, and the wipe takes it like anything else.

### Comparison paths are normalised; filesystem paths are not

Every path in `FolderContents` is lower-cased, because 3DMigoto is case-insensitive
and the comparison has to be. **That spelling is correct for comparing and wrong for
everything else.** `FolderContents.actualPaths` maps each normalised path back to the
name on disk, and anything that touches `File` or reaches a user goes through it.

This is not a hypothetical. Mod authors ship `Ellen.ini`, `Miyabi.ini`,
`MasterNico.ini`; all-lower-case is the rare spelling. A delete through the
normalised path opens nothing on Linux — `exists()` answers false, nothing is
removed, no error is raised — and a report naming `ellen.ini` names a file the user
does not have. The patch layer's removal and every list of files shown or logged go
through the real spelling, and `update_applier_test.dart` pins the mixed-case case
because a suite of lower-case fixtures cannot see the difference.

### Excluded from the copy: `.zzz-mod-manager/`

The sidecar holds the description, the user's imported gallery, the tags and the
`origin` block that decides which mod page this mod is checked against. A download
can legitimately contain a `.zzz-mod-manager/` of its own the moment anybody shares a
folder they managed with this app, so an unfiltered copy would swap the user's
metadata for a stranger's.

Note the *install* path handles the same hazard differently and deliberately: it
keeps a stranger's description and images on purpose and replaces only their origin
block. This path **excludes rather than merges**, because there is nothing here we
want from the archive.

---

## 2. Patch detection

**A patch replaces rather than adds**, and it comes in two shapes that need two
rules. Both live in `services/patch_detection.dart`, both are pure, and
`services/patch_scan.dart` is the thin I/O wrapper the install paths use.

| Shape | What it ships | The test |
|---|---|---|
| **`.ini` patch** | A replacement `.ini`, no assets | It has an `.ini`, that `.ini` references resources that are absent, and **not one referenced resource is present** |
| **Asset patch** | Bare assets, **no `.ini` at all** | It has no `.ini`, and some one mod folder in the library already holds **every** file it ships |

**Neither rule can answer for the other's shape**, and that is structural rather
than a tuning problem. `assessPatchShape` is defined over what the `.ini` files
reference; an asset patch has no `.ini`, so there are no references, nothing to
compare, and no threshold that would help. `assessAssetPatch` is defined over what
the download carries; a download carrying an `.ini` is the first rule's question,
and two rules answering for one folder is how they come to disagree about it. So
each declines the other's input outright.

The two rules share their shape, which is the thing to preserve if either is ever
revisited: **no threshold, and a fact about the download itself rather than a
proportion of one or a comparison with something else.** "Brought none of what it
references" and "brought content nothing here can load" are the same sentence about
different evidence.

`services/ini_resources.dart` collects what the `.ini` files ask for.

### Why it is not "references a file it does not ship"

That was the first rule, and it is empirically wrong for this game. Measured over
**29 real ZZZ archives** it produced **one true positive and six false ones** — and it
did not flag the one archive in the corpus with "Patch" in its name.

The reason is the dominant idiom. A ZZZ character is several components (body, hair,
wings, jets…) and the extraction tools emit an `.ini` covering **all** of them. An
author replacing only the wings ships that component's buffers and textures and
nothing else, while the `.ini` still declares *and references* every other component.
The unshipped references simply never load and the game's own data stays in place.

> `Remielle combat wings replaced` (GameBanana 701954) is a complete, working,
> standalone mod. Its `.ini` references **36** files. The archive contains **8**.

"Partial mod" is therefore the normal case, and the old rule could not tell it from a
patch. **Nor can a ratio**: the six false positives sat at 0%, 2%, 18%, 22%, 32% and
92% of their references present — the entire range — so there is no cutoff to put
between the populations. Recorded because "require most of it to be missing" is the
obvious next idea, and it was measured and rejected.

What separates them cleanly is whether the download brought anything at all:

| Archive | Referenced | Present | Verdict |
|---|---:|---:|---|
| `Nicole Casual Wear (Updated Ini's 3.0)` — 5.8 KB, five `.ini` files, no assets | 52 | **0** | patch |
| `Remielle combat wings replaced` | 36 | 8 | partial mod |
| `HK416 - Zhu Yuan` | 13 | 5 | partial mod |
| `UI Functions Default Theme` | 193 | 3 | partial mod |
| `Belle's Blank Case and Patch` | 16 | 16 | complete mod |

Includes are excluded from "present": one `.ini` including another is a patch's own
internal structure, not content. Without that, the five-file `Nicole` archive counts
its own include and stops looking like a patch.

Two of those `.ini` files are checked in — `test/fixtures/ini/miyabi_student.ini` is
the one that produced the original false positive — and
`test/patch_detection_corpus_test.dart` re-runs the real rule over a directory of
**extracted archives** when `ZZZ_PATCH_CORPUS` points at one. The archives themselves
are hundreds of megabytes and are not in the repo, so that test skips by default; it
exists so the table above can be re-derived rather than trusted.

### A declaration is not a requirement

The rule that matters most, and the one that was wrong first time. A `[Resource…]`
section carrying a `filename` **defines** a resource; the loader only opens that file
when something else **references** the section:

```ini
Resource\ZZMI\Diffuse = ref ResourceMiyabiBodyADiffuse   ; the reference

[ResourceMiyabiBodyADiffuse]                             ; the definition
filename = MiyabiBodyADiffuse.dds
```

A definition nobody references is **inert** — the file is never opened, so its absence
costs nothing. That is not an edge case: authors start from a full character template
and delete only the override sections they don't need, leaving the resource
definitions behind.

Measured on a real, working mod — `Miyabi Transfer Student`, GameBanana 700727, the
v1.2 archive: **31 sections declare a `filename`, 29 are referenced and ship their
file, and the 2 that are never referenced are the only two absent.** Counting
declarations instead of references reported that mod — freshly downloaded, complete,
running fine — as a patch. Its `.ini` is checked in at
`test/fixtures/ini/miyabi_student.ini` so the case cannot regress.

So **only a referenced section's `filename` becomes a required file.** The patch test
survives intact, and for the right reason: a patch `.ini` is the working `.ini` for
the mod it patches, so the sections it declares are exactly the ones it references —
that is the mechanism by which it patches.

Reference matching takes **every token of every other line's value** rather than a
list of recognised syntaxes (`ref X`, `ps-t0 = X`, `this = X` are all references, and
there are more). A stray word that happens to match a section name is harmless; a
syntax left off a list would silently drop a resource that really is required. Tokens
are compared on their **last `\`-separated segment**, because a namespaced reference
reads `ref \author\mod\ResourceBody` while the declaration is still `[ResourceBody]`.

### What is not a reference at all

| Not a reference | Why |
|---|---|
| A section with no `filename` at all | 3DMigoto's `[Resource…]` sections describe run-time buffers as well as files. Counting those would call **every** mod a patch — it is the single most available false positive. |
| A value containing `$`, `*` or `?` | A variable or a wildcard. "We could not resolve this" is a different fact from "this file is absent", and only the second supports a conclusion. |
| An absolute path | Machine-specific; says nothing about this folder. |
| A path climbing out of the folder | Refused, the same way archive members are. |

Two more rules that keep ordinary mods out of the false-positive bucket:

- **The folder's `.ini` files are read collectively, never one at a time.** A mod that
  declares resources in one file and overrides in another is ordinary, and asking each
  file whether it ships what *it* references reports that mod as broken. The
  referenced-name set is gathered across the whole folder for the same reason.
- **Paths and section names are compared case-insensitively on every platform.**
  3DMigoto is a Windows loader, so authors write `Body.dds` against `body.dds` freely;
  a case-sensitive comparison on Linux would report those as missing files.

`include` and `include_recursive` are references too — of a file and of a directory
respectively — and they skip the reference filter, because an include **is** its own
reference. `namespace = …` does not affect a *path*: it renames sections, and a
`filename` is always relative to the `.ini` that wrote it.

### What the reference filter is still for

It no longer carries the patch verdict — "brought no content" does that — but it is
not redundant:

- It keeps `PatchAssessment.missing` honest, which is the count the warning quotes.
- **A patch's own update depends on it** ([§1](#what-goes-what-comes-back-and-the-patch-layers-own-update)):
  a file the new patch `.ini` still names is kept, so a dead declaration there keeps a file nothing loads.

### The asset patch: an asset with no `.ini` is waiting for someone else's

A patch that replaces one texture ships that texture and nothing else. Measured on
a real pair: one is a 6.7 MB `.rar` containing **exactly one `.dds`**, and the mod
it patches ships 17 files including a `.dds` of that name, whose `.ini` references
it. Drop the first into the second's folder and one texture is replaced, every
reference still resolves, and the folder is indistinguishable from an ordinary
mod — [§1](#1-the-mechanism-is-wipe-and-write)'s mixed folder, arrived at without a
single `.ini` being involved.

The rule is **intrinsic to the download**: nothing in the game reaches a `.dds`,
`.buf`, `.ib` or `.vb` except through an `.ini`, so assets arriving without one are
assets meant to land beside a mod that has one. `assessAssetPatch` takes the file
set and `hasIni`, and nothing else.

**Images are deliberately not assets** for this purpose. A `.png` or `.jpg` in a
mod folder is overwhelmingly a screenshot, so counting them would make a `previews`
folder installed as its own mod read as a patch — the one case the "may be
incomplete" warning is genuinely for. A real patch shipping a screenshot beside its
texture is still a patch, because something in it still needs an `.ini`.

#### The rejected alternative, and why it lost

The first version compared against the library instead: *a download that brings
nothing you don't already have is replacing rather than adding*, naming the folder
that held every file. It reads well and it is wrong in a way that matters.

- **It depends on install order.** Downloading a patch before the mod it patches is
  an ordinary way round — you find the patch, then go and get what it patches. With
  nothing to compare against, the patch was reported as *"the mod may be
  incomplete"*, which points at the wrong fix.
- **It is a filename collision away from a wrong answer**, in both directions.
- **It costs a full library walk per install**, at 0.51 ms per mod, for an answer
  the intrinsic rule gets from the folder already in hand.
- **It could only ever suggest a folder.** What gets recorded is a **mod page**,
  and no folder name yields one; the user names it either way
  ([`origin-tracking.md` §10](origin-tracking.md#the-install-asks-too-at-the-moment-it-finds-a-patch)).

The residue is the reverse mistake: a folder that really is a broken download of
assets, reported as a patch. That is the milder direction — the user is told the
download cannot work on its own and asked what it belongs to, which is true either
way, and they can decline to answer and move on.

### Two uses, one implementation

- **At install.** An asset patch is reported *instead of* the "may be incomplete"
  warning rather than beside it — the two are answers to the same question about one
  folder, and giving both would say two different things about it.

  **Both ingest paths ask before their copy and record what they find**, through
  one scan (`scanPlannedMods`) and one pair of phases
  (`screens/dialogs/patch_install_flow.dart`) — so they cannot conclude different
  things about one folder, nor do different things with one answer. The scan has
  to be scoped by the import picker, since patch-shape is a property of a
  resulting mod and not of a folder.

  The **only** difference between the two is what the patch's own identity is: a
  Marketplace download has a mod page and file, and a hand-dragged folder has
  neither. That decides whether the layer added on top of the mod carries a
  `mod_id` — the layer itself is recorded either way — and nothing else
  ([`origin-tracking.md` §10](origin-tracking.md#the-install-asks-too-at-the-moment-it-finds-a-patch)).
- **Before an update.** If the *incoming* download has dangling references, it is
  shaped like a patch, and the update stops to ask where it goes as a patch layer,
  placed and never written by the wipe ([`update-runs.md`](update-runs.md) §6). This
  works on the existing library with no recorded data and no extra request, because
  the new archive is already in hand.
  Only the `.ini` rule is used here: an update replaces a folder that already
  works, so "it brought assets and no `.ini`" says nothing — the `.ini` it needs is
  the one already on disk.

**The limit bounds the whole feature and is stated rather than papered over:**
neither rule can see a mixed folder whose *tracked* download is the base mod with a
patch applied on top. Nothing is missing and nothing is unfamiliar, so nothing looks
wrong. That direction is accepted loss, and it is the milder one — the base mod's
own update usually contains the same fix.

---

## 3. A mod with no file record

A base update does not read the base's record, so a mod installed before the app recorded file lists updates exactly like one installed yesterday:
the folder is emptied and the new version written. The record the update *does* read is the patch's, and that is where a missing one shows:
a patch nothing recorded cannot be put back, so it goes with the old version. The update stops and asks before the write, Update anyway or Skip, since the folder looks complete either way afterwards,
and the snapshot holds it.

Inferring which files were the old version's — from a record, from the resources the `.ini` files name, from anything — is rejected.
Every rule of that kind is a place a stale file survives, and the one update that breaks a mod because of a leftover costs more than every hand edit the wipe takes,
because the snapshot has the edits and nothing has the fix.

---

## 4. Replaying the install layout

One archive does not map to one mod folder. The install asks "which of these folders,
and separately or combined?" and records the answer in `origin.ingest`. **An update
never re-asks a question it has the answer to.** Asking again turns a one-click action into a quiz whose right
answer the app already knows, and a user who answers differently the second time
silently restructures their own mod.

`services/update_apply/update_layout.dart` is the pure replay. It has exactly two
outcomes: a set of mappings, or a **stop**. There is no third where it picks
something plausible.

| Recorded | Archive | Result |
|---|---|---|
| nothing | one folder | that folder → the mod folder root |
| nothing | several | **stop**: `layoutUnknown` |
| `separate`, one folder | a folder of that name | it → the mod folder root |
| `separate`, one folder | one differently-named folder | it → the root (an upstream rename) |
| `separate`, one folder | several, none matching | **stop**: `layoutChanged` |
| `combined`, N folders | all N present | each → its recorded subfolder |
| `combined`, N folders | any missing | **stop**: `layoutChanged` |

**At a stop the flow asks once**, with the folders window in its update context (`folders_modal.dart`, opened by `pickUpdateFolders`):
what the mod has now, the archive's folders, and no separate-or-combined choice, since an update lands in the one folder it is for.
One folder ticked is the mod itself; several become subfolders named after each, the shape a combined import produces (`ingestFromPick`).
The preview is taken again with that answer, and after the write `ingestAfterUpdate` records the layout from the mappings,
so the next update replays it. Skip this update in the picker, Skip this reinstall for a reinstall, skips the job; in a run, closing the window leaves the question waiting ([`update-runs.md`](update-runs.md) §6), and for a named base it ends the fetch.
Nothing is ticked. A folder named like the mod's own folder or one of its recorded folders is hinted "Same name as your folder", and one named like the file "Named like the file"; no `.ini` rule ticks anything,
because an archive that installed several mods holds a `.ini` in each, and ticking them all would fold the other mods into this one.
The group planner is handed the picked layout too, so a folder the pick claims and a sibling claims is refused for both, as any other collision is.
An empty extraction never reaches a preview: it is reported as a notification first.

**The unrecorded case is the common one, not the exception.** `ingest` is written by
this build and by nothing else, and the offline backfill deliberately recovers
identity and not layout — so on a pre-existing library it is absent everywhere. One top-level folder is taken as the mod without asking;
anything else is asked once.

A **renamed upstream folder is expected, not a mismatch**, and is absorbed for a
single folder. It cannot be absorbed for a combined install: with three subfolders
and three differently-named incoming ones there is no way to tell which became which,
and guessing writes a mod's textures over its buffers. A combined install also keeps
its **recorded** subfolder names rather than the archive's, because the subfolder is
what the mod's own `.ini` paths were written against.

Folders in the archive that are not part of this mod — a `previews/` folder, or a
sibling mod that lives in its own library folder — are named on the finished row
("not installed from the file: Previews") rather than dropped silently.

### One archive, several mods, one download

An archive that installed as several mods produces several folders, each with its own
origin block, its own update check and its own layout to replay.
Picking several of them in the Update N list downloads once and writes each picked member in turn, as one job for the file ([`update-runs.md`](update-runs.md) §1, §9);
a member not picked is not written and keeps its update mark. `sibling_group.dart` is the decision and it is pure.

**Two identifiers, and neither is a folder name.**

| Question | Answer | Why not the obvious thing |
|---|---|---|
| Which mods came from one archive? | `ingest.sibling_group` | Not `mod_id` + `file_id`: two mods from one *page* installed separately carry the same pair, and the offline backfill produces exactly that by accident — [`origin-tracking.md` §3](origin-tracking.md#3-the-offline-backfill) |
| Which folder of the archive is which mod? | `ingest.folders` | Not the mod's own folder name, which the user renames. The sidecar survives a rename; that is what the field is for — see `ModIngest.folders` |

**"Sibling" means two unrelated things in this feature's neighbourhood**, and they
meet here. A *sibling variant* is a co-released file on one mod page, used to
suppress a verdict ([`update-checks.md` §3](update-checks.md#3-how-the-comparison-actually-works)); a *sibling group* is
a set of mods from one archive, used to fan a write out. The hazard the refusals
below guard against is precisely one being written into the other.

**A record may drive a write where a guess may not.** Every other multi-mod inference
here informs and never drives. A sibling group is not an inference: the app watched
one archive become these folders and wrote it down, which is the same grounds on which
the write it authorises is `exact`. The consequence is that a **backfilled library has
no groups and never will** — nothing on disk records that two folders came from one
archive — so this only ever fires for an archive installed through the app.

Four refusals, each a failed row with its reason rather than silently dropping a member:

| Refusal | What it means |
|---|---|
| `notBase` | Its stack does not put this download at the bottom, or does not record it at all |
| `alreadyCurrent` | It already holds the file that would be installed. The recorded file id — offline, exact, no check |
| `layoutChanged` | Its recorded folder is not in the archive under any name, and there is more than one to pick from |
| `sourceCollision` | Two members claim the same folder of the archive |

A run writes exactly the members the user picked, and a picked member already on the picked file is skipped as already updated ([`update-runs.md`](update-runs.md) §9).

**The collision guard is what grouping buys beyond bandwidth.** On its own each member
matches its recorded folder, writes, and is silently wrong — one folder's contents
landing in two mods. Every claimant is refused, **the primary included**: guessing
which of two mods a folder became is what `layoutChanged` already refuses to do, and
being the mod the user pressed the button on is not evidence. It also catches the
commoner shape, since the single-folder rename absorption above is right for a lone
mod and wrong for a group — an archive that collapsed three folders into one would
otherwise have every member absorb the same one.
So the group is read whenever the mod the update is for has one, a press of that mod alone included: only the picked mods are written, and the group is there to refuse a pick that another member contests. The guard reads the members' records alone, so only the picked members are previewed, and a press of one mod previews no other member's folder.
A repair and a companion's write do not look for the group.

**With nothing left writable, each mod's row says what stopped it.** A group can refuse
every one of its members while each member's own layout is fine, so "blocked" is
*nothing is writable*, never *the layout is unreadable*.

**A folder of the archive no written mod took is named on the finished row, whichever member recorded it**, a refused member's included, since nothing wrote it ([`update-runs.md`](update-runs.md) §5).

**The write is per folder and not all-or-nothing.** Each member is deactivated,
snapshotted, written and reactivated on its own, so one failing leaves the others
correctly updated — and stopping would waste the download this exists to share. The
finished job has a line per mod with that folder's own files and keybind changes
([`update-runs.md`](update-runs.md) §5), because which folder a fact belongs to is part
of the fact.

**The snapshot, overwrite and keybind facts are said once**, in the footer of the list the
press was made from, rather than per member. The counts differ per folder and stay on
their own rows.

**Retention runs between folders, not once at the end.** Three members of a large
archive add three whole-folder snapshots against the 5 GB budget in
[§5](#retention) and an archive's tail is 1.24 GB, so a single prune afterwards could
land the store over budget and then report the overage. Each folder's own new snapshot
is the tier retention never prunes, so pruning as it goes cannot delete what it just
took.

**Afterwards, only the folders that took the write lose their update mark.** Neither
"every folder attempted" nor "every folder but the one the dialog was opened on": a
folder the user unticked still has its update to take, and one whose write failed
needs its mark more than before.

### After a successful update

`ModOrigin.updatedTo` rewrites the block.
It rewrites the layer that was written and no other, found by its key, its page and its place (`withDownloadUpdatedTo`, `DownloadKey`): a page can be the folder's base and a patch on it at once, so a mod id alone would stamp both ([`origin-tracking.md`](origin-tracking.md#two-layers-of-one-page)).
Both confidences reach `exact` on the same grounds a marketplace install does — the user picked this row of this mod's file list and we wrote exactly that file id — and `provenance` becomes `downloaded` even for a folder originally imported by hand, because the bytes in it now came from an archive this app fetched.
Two fields are **cleared**, and each would otherwise be a lie about the folder as it stands:

- `baseline_remote_date` — a date-based guess sitting beside an exact file id.
- `updates_dismissed_until` — the user waved an update away and has now taken it;
  keeping it would silence the *next* release too. **Unless the file taken sits
  below others the dialog listed.** Those were seen and passed over, which is
  exactly what a dismissal records, so the write lands one at the newest date
  listed — the same value the Ignore button writes — and the next check stays
  quiet about them instead of reporting the update the user just declined.
  `dismissalAfterTaking` (`update_check.dart`) is the one place the rule lives,
  and it clears whenever nothing can be shown to have been passed over: the
  pick is the newest listed, the list is empty (a repair), or a date is missing.

`file_name` and `file_uploaded_at` are replaced with the new file's, so "You have" can name it after its author deletes it from the page ([`metadata-schema.md`](metadata-schema.md#the-origin-block)).

`tracking` survives untouched: it is the user's own statement about whether this mod
should be watched at all.

`ingest` is refreshed from what actually happened, which is a real gain for the
pre-`ingest` library — a mod that had no layout on record now has one, so its *next*
update replays instead of stopping to ask.

---

## 5. Snapshots

### Every apply snapshots, unconditionally

The update path deliberately accepts losses it cannot distinguish from intended
changes: a rebound keybind reverted by a shipped `.ini`, any hand edit, and — where
nothing records which files came from a patch — that patch overwritten by the mod it
patches. Each of those is defensible **only** while the recourse exists, so the
snapshot is not a setting and not an opt-in. **If it cannot be taken, nothing is
written** — proceeding would trade a recoverable failure for an unrecoverable one.

The patch case is now the exception rather than the rule: with
`ingest.patch_files` on record the patch is placed back over the new version
([§6](#base-first-then-patch--for-both-halves-of-a-mixed-folder)), and the
snapshot is what that read-back comes *from* rather than what pays for a loss.

It is also what a write that breaks is put back from: the folder is emptied in place, with no aside-folder to fall back on.

### A write that breaks is rolled back

**A failed update, reinstall or patch leaves the mod as it was.** When the wipe, the copy or the patch put back over it throws, the applier puts the snapshot's files back (`SnapshotService.putBack`) and turns the mod on again if it was on (`UpdateApplyFailure.rolledBack`).

- The write's own files go first. On a full drive they are the room the old files need.
- A file that is still the old one is left alone, since it may be the one the game holds open.
- The layers' kept files are put back too. The mod's data isn't touched, since a write records only after its files.
- The snapshot is then deleted. It equals the folder, and keeping one for every failed try would push older versions out of the ones kept.

**When putting back fails as well, the mod is broken and stays off** (`UpdateApplyFailure.copy`), since the game would load part of each version. The files that could go back are back, and the message has Restore.

**A broken mod is remembered on disk.** `broken.json` beside the good snapshot holds whether the mod was on and a hash of the names, sizes and times of its files (`SnapshotService.markBroken`). The mod counts as broken as long as its files still match that hash. Once anything changed in the folder it is an ordinary folder again, whose files are worth a copy.

- **No snapshot is ever taken of a broken mod**, not by Restore, by History or by the next write. A half-written folder is worth nothing, and its copy could push the good version out.
- **Restore and History finish the rollback** and turn the mod on if it was on before the write that broke it.
- **The next write puts the old files back first** (`readyLayers`), whether it is an update, a patch, a Take out or a new patch order. If that fails again, nothing is written.
- **Another mod the user turned on since wins.** With One at a time on, the restored mod stays off and the message says so (`leftOffAfterWrite`).

**A restore that breaks halfway leaves the mod broken in the same way**, off, with its own safety copy as the version to go back to. Pressing Restore again takes no further copy.

What broke the write is said when the app knows it (`WriteStop`): the drive is full, or a file is open in another program or may not be changed. Otherwise the message says that it doesn't know.

### A write needs room for its snapshot, and a failed one leaves nothing

**A snapshot that provably will not fit is refused before a byte is copied** (`SnapshotService.take`), and with it the write: an update, a restore, a patch put into an installed mod and taking a patch out all stop at that point with the folder as it was.
The free space is asked of the backups folder (or the nearest folder above it that exists) through the same `PlatformService.freeSpaceBytes` the transfer and the unpack ask ([`downloads.md`](downloads.md) §4.1), and only when it is known is the mod folder walked for what it needs; the snapshot's recorded size comes from the copy itself, so the walk is not repeated.
The rule is theirs too: a refusal is issued only against two real numbers, so an unknown free space copies anyway, and a walk that could not read everything still refuses when what it did read is already over the free space.
The refusal is a typed value with both figures (`SnapshotNoRoom`, carried on `UpdateApplyResult.snapshotNoRoom` and `PatchRemovalResult.snapshotNoRoom` beside the `snapshot` failure), so a caller can tell "no room for a snapshot" from a snapshot that failed for another reason, and the words are the caller's. No screen shows the figures yet: each of these still says only that the saved version could not be taken.
The size is apparent, as everywhere else in the app ([`disk-usage.md`](disk-usage.md)): a volume that would store the copy as a copy-on-write clone could have taken a snapshot this refuses.

**A capture that fails part-way deletes the directory it made**, and the group's directory when that leaves it empty, so no partial snapshot is ever listed, let alone the newest of its mod.
That matters beyond the space it wastes: retention never prunes a mod's newest snapshot, so a partial one in that place would push out the last good one, and a restore from it would remove every file it is missing.

**The manifest is written last, and a directory without one is not a snapshot.** A capture killed before it finished (the app closed past the bound of the close guard, [`downloads.md`](downloads.md) §10, or the machine lost power) leaves a directory the catch above never ran for, and its missing manifest is what marks it.
History, retention and the Storage figure skip it; it goes when its mod's saved versions are deleted, or with the reclaim's unclaimed groups once the mod no longer exists ([`disk-usage.md`](disk-usage.md) §5).
A manifest that is there but cannot be read still lists the snapshot (below), since its presence means the copy before it finished.
Deleting a snapshot removes its manifest first, so a delete that stops part-way also leaves a directory that is not listed, rather than a manifest beside half its files.

### Every layer's own version is kept, in the folder

A snapshot answers "put this mod back as it was". Taking a patch out, changing which patch is on top, or updating one that sits under another, asks something narrower and needs to answer it **years later**: give me back this layer's own version of these few files. A snapshot cannot be relied on for that, because retention will eventually eat it — only the *newest* per mod is protected whatever the count, so the one from before a patch went in is prunable the moment enough later snapshots exist.

So every layer of the folder's stack, the base included, has a `uid` in the record ([`metadata-schema.md`](metadata-schema.md)), and the folder keeps each layer's version of the files it shares with another layer under that uid:

```
<mod>/.zzz-mod-manager/layers/<layer uid>/Textures/Body.dds.orig
```

**One rule says where every version is.** For every path a patch records, the topmost layer recording it has its version on disk, and every other layer recording it has its version in its own store; the base counts as recording a path when the patches there say `replaced`. The copy on disk is the one that counts, since it carries whatever the user changed in it, `;zenith:` key edits included. Every write that changes which layer is on top at a path moves files to keep that true, and one pure planner (`services/layer_moves.dart`) decides the moves for all of them; `services/layer_store.dart` performs them:

| Write | What moves |
|---|---|
| A patch installed on top | the file under each path it places is kept under its owner, then the new file is written |
| A patch's own update | a path a layer above records is written into the patch's store; any other goes to disk, keeping what was there under its owner when the path is new to the patch |
| Take out | where the patch was on top, the copy of the layer under it comes up out of that layer's store, or the file is deleted when nothing is under it; elsewhere only the patch's copy goes |
| A reorder | at each path whose top changes, the old top's file goes into its store and the new top's comes out of its store |
| A base update | the new base's file at a shared path goes into the base's store and the top patch's file comes back from the snapshot ([§6](#base-first-then-patch--for-both-halves-of-a-mixed-folder)) |

**Keyed by the layer, not by the patch that displaced the file.** A copy keyed by whoever wrote over it means "what was under this patch when it landed", which is only right until the order changes, a lower patch updates, or the base updates under several patches: each of those makes a positional copy name the wrong file, and some leave a patch's own version nowhere but in a snapshot. A copy keyed by its owner means "this layer's version", which no reorder or update of another layer can make wrong. Keyed by uid rather than page id, because a patch dragged in from disk has no page, and it gets a store, a Take out and a place in the order like any other, and because one folder can hold two patches from one page.

**In the mod folder, and that is the decision worth stating.** The filesystem is then the bookkeeping: rename the mod, move the library to another drive, delete the folder, zip it and send it — each is handled by the operation that already handles the folder. `<appData>` keyed by folder name is what the snapshots do, and that shape **already leaks**: `renameMod` and `deleteMod` do not touch `<appData>/backups/`, and `planRetention` protects the newest snapshot of each mod *name* unconditionally, so a stranded group is both unreachable from "Restore a previous version…" and permanently exempt from pruning. A second store keyed the same way would inherit that on day one. It also lands on the right side of the sidecar's own split rule ([`metadata-schema.md` §1](metadata-schema.md)): which version of a file belongs to which layer is intrinsic to the folder, not to this installation.

**Every stored file is suffixed, because the objection below is real.** A patch replacing the base's `.ini` is the common case, so the stores hold exactly the file that would cause a duplicate-hotkey failure. `.orig` takes it out of any `*.ini` glob, the true path lives in the record rather than on disk, and an asset no `.ini` references is inert on its own.

**The loader selects by extension.** ZZMI's `d3dx.ini` pulls in the whole tree with `include_recursive = Mods`, describes what that covers as "every .ini file", and excludes only `DISABLED*` and `desktop.ini` — a named `.ini`, which a looser matcher would not have needed spelled out. Mods in the wild depend on the same behaviour: authors ship `Belle.ini.back` and `Yidhari.ini.bak` beside the live `.ini` and load normally. The basis is that configuration and those mods, not a read of 3DMigoto's source, so a loader that globbed more loosely would break this — with doubled hotkeys on a patched mod as the symptom.

The rules that keep it honest:

- **A keep replaces what the owner already had.** The owner's current version is by definition the one on disk, so the copy taken as a layer goes on over it is the one to keep.
- **A copy coming back onto disk is a rename out of its store**, so it leaves the store only once it is in place, and one that fails is still held. A keep, and a patch's file written into its own store, are copies, so the file they copy stays where it is. All of these but a reorder's renames are inside a write that took a snapshot first.
- **A store that cannot be written does not stop an install.** What is lost is the cheap permanent route, not the write; the snapshot is still the recovery, and every plan asks the stores what they *hold* rather than trusting the record to say a copy was kept.
- **A move that needs a copy the folder doesn't hold is never invented, and never re-downloaded.** A reorder that would bring up a missing copy does not start: the tracking dialog snaps the move back and says which copy is missing, and a Save that finds a copy gone since the dialog read the folder says so too; a Take out leaves that file as the patch left it and says so in its question. Nothing inside a write reaches the network, for the reason the record exists at all ([§6](#which-files-are-the-patchs)).
- **A file the user deleted stays deleted.** No move puts back a path that is not in the folder: the record says what the app wrote, and a gone file is an edit.
- **A new file goes into the folders the mod already has, in whatever case they are spelled.** The loader matches paths without regard to case and Linux does not, so a patch shipping `textures/New.dds` into a mod with `Textures/` writes `Textures/New.dds`; a second `textures/` beside it would hold a file the game under Wine does not find.
- **Stores nothing accounts for are deleted at ingest.** `copyDirectory` carries `.zzz-mod-manager/` wholesale while the inbound `origin` block is always dropped, so an imported folder can arrive holding copies with nothing left saying whose they are. Every write that takes a snapshot sweeps the same way once its snapshot is taken (`LayerStore.discardUnnamed`), which drops a store a Take out of already-gone files or a write that stopped before its record left behind ([§6](#taking-a-patch-back-out)).

**A reorder takes no snapshot, the one write that changes mod files without one.** It moves each file by renaming it between the folder and the stores, so it needs no free space and destroys nothing: every version it moves still exists afterwards, and dragging the patches back and saving undoes it exactly. A snapshot would be a full copy of the mod for a move of a few files, and at the default count of three, three reorders would push the copy from before the last update out of retention. So it has no Undo and no success card either; a failure stays in the tracking dialog ([`origin-tracking.md` §10](origin-tracking.md#the-order-of-the-patches)).
Every Save that changes the order of the patches with files runs as this write, under the write mark and so never beside another write of the mod, even when the dialog's own plan swaps nothing: the dialog read the folder when it opened, and a patch updated since, a move made before that read finished, or a reorder left part-way can each make its plan wrong. The write plans against the record and the stores as they are at the press. It stops before anything moves when a copy it needs has gone, when the layers are no longer the ones the dialog opened on, or when the folder or the stores can't be read whole, since a file left unlisted would plan as one the user deleted; with nothing to move it writes the record alone. Then it turns the mod off, writes a journal (`layers/moving.json`: each path's pair of owners, the layer on top before and the one on top after, and whether the mod was on) before the first rename, and goes path by path, the old top's file into its store and then the new top's out of its store. A rename that fails puts back the ones already done, and the old order stays on record; so does a record that cannot be written once every file has moved. The journal is deleted once the record is written or everything is put back, and the mod turned back on.
When putting back fails too, or the app stops mid-way, the journal stays and the mod stays off, since the game would load a folder part in one order and part in the other; the tracking dialog's warning says so, and while the journal is there the dialog plans no move, since a plan against the record would refuse the Save that finishes it ([`origin-tracking.md` §10](origin-tracking.md#the-order-of-the-patches)). The next write that moves files in that folder reads the journal first (`LayerRecords.ready`, which the next Save, an update, a placement and a Take out all run), with the mod turned off before it, as for any write: on Windows the game holds the files open. It decides pair by pair: a pair whose new top the record already has above the old one moved and was recorded, and is left; every other pair is put back from whichever files are there, and any half-copied `.zenith-moving` file a rename that fell back to copying left beside them is removed. A file on disk with both copies still stored is a copy-then-delete that stopped before deleting its source, and its bytes say which: the same as the new top's copy is a finished raise, the same as the old top's a stash that never left the disk. The journal goes once nothing is left to put back, and when it says the mod was on as the reorder started, the write that finished it turns the mod back on at its end as if it had turned it off itself, under the same rule as any write, so a mod One at a time turned off while that write ran stays off. A journal that doesn't say leaves the mod off. A write that still cannot put a pair back stops before changing anything, says that files from an earlier change to the patch order couldn't be put back, and leaves the mod off.

**A restore makes the stores match the copy it brings back.** The sidecar comes back with the snapshot, so the record names exactly the stores the snapshot holds; entries under `layers/` the snapshot lacks, a leftover journal with them, are deleted after the copy. A snapshot without its manifest is refused rather than restored, since the half-written copy a failed delete leaves would make this delete stores the folder still needs. It is refused before the restore's own safety snapshot, so a refusal saves nothing and prunes nothing.

### Snapshots live outside `modsPath`

A snapshot placed *inside* the mod folder is reachable through the active symlink, so
the loader walks into it and reads the old version's `.ini` alongside the new one —
the exact duplicate-hotkey failure removing old files exists to prevent. It is a *verbatim* copy,
so unlike the store above there is no renaming that could make it safe.

```
<appData>/backups/
  a1b2c3d4e5f60718293a4b5c6d7e8f90/   ← the mod's uid, never its name
    20260809-142530-000/
      manifest.json     ← what this is, taken when, of what version
      files/            ← the mod folder, verbatim, sidecar included
```

**Keyed by the mod's `uid`** ([`metadata-schema.md`](metadata-schema.md)), and that
is the whole design rather than a detail. A group named after the folder is stranded
by any rename the app does not itself perform — a rename in a file manager runs no
hook, so every rollback point becomes unreachable from the History tab
*and* exempt from the budget below, which protects each group's newest entry forever.
Keyed by the uid in the folder's own sidecar, a rename is a non-event however it
happens, and there is no migration hook to write.

It is also what makes reclaiming the space possible at all: a group whose uid no
folder claims is **unambiguously** a deleted mod, where a group whose *name* nothing
matches might be a mod the user renamed and still wants.

Two consequences worth stating:

- **The uid is assigned by the snapshot itself.** `UpdateApplier` calls `ModUid.ensure` before every `SnapshotService.take`, so **no identity means no snapshot** and therefore no write — the same refusal a snapshot that could not be taken already produces.
  The only folder that hits it is one whose sidecar cannot be written, which the copy would fail on a moment later anyway.
- **A restore cannot cost a mod its identity.** A snapshot is a complete copy, sidecar included, and a restore overwrites with the same semantics — so a restored sidecar carries whatever uid it held when taken.
  Because `ensure` always runs before `take`, every snapshot in this store was taken *after* its folder had a uid, and rolling one back restores that same identity rather than none. That ordering is load-bearing: reversed, the first rollback would strand every saved version of the mod at the moment of recovery.

The cost is a directory nobody can read by eye. Each manifest carries the name the
mod had when its snapshot was taken, which is what a screen shows; the path is for
the machine.

The manifest sits **beside** `files/` rather than inside it, so a restore copies `files/` back wholesale without carrying bookkeeping into the mod.
The sidecar **is** included: a rollback that restored the files but kept the new origin block would leave the app checking for updates against a file the folder no longer holds.
A corrupt manifest never hides the snapshot — the files are still restorable, and a rollback the user cannot reach is the failure this exists to prevent. A missing one does, since it marks a copy that never finished or a delete that stopped part-way (above).

`manifest.json` is its own small format and is **not** the mod sidecar; nothing in
[`metadata-schema.md`](metadata-schema.md) describes it. Fields: `mod` (**the name
at the time**, for display — the group's directory is the authority on which mod this
is, so a manifest that cannot be read costs a display string rather than the
snapshot), `mod_uid`, `taken_at`,
`size_bytes`, `file_count`, `reason` (`before_update` | `before_restore` |
`before_patch_removal` — its own value rather than `before_update`, since a
rollback list calling it an update would send a user looking for a version change
that never happened), and optionally `version` / `version_label` as they stood
before the update.

### Retention

`services/backup/retention.dart` is pure. Two numbers: **how many snapshots each mod keeps**, which the user sets in Settings' Mods section (1 to 10, **3** until changed), and a **5 GB total** budget that is fixed.

**A mod keeps exactly its newest N snapshots, however recent the older ones are.** The count is the user's to set: the setting is one number with a sentence saying what it keeps, and the History tab's line states it with a link to the setting.
The accepted losses of an update (a reverted keybind, an overwritten patch, a hand edit) surface the next time the user launches the game, plausibly days and several updates later, so a user who wants to be able to go back that far raises the number. At the default of 3, an older snapshot is gone as soon as three newer ones exist.

The budget is **size-aware rather than count-based**: the median mod archive is ~22 MB, so three per mod costs almost every library nothing, but the tail reaches 1.24 GB and a handful of those quietly eat several gigabytes. A count cannot bound that, so the budget is applied *after* the count rather than instead of it.

Deletion walks three tiers in order and stops as soon as the budget is met:

Grouping is **per uid**, not per folder name — so a mod renamed between two updates
is one mod here rather than two, each keeping a tier-0 entry of its own forever.

| Tier | What | When it is pruned |
|---|---|---|
| 0 | the newest snapshot of each mod | **never** |
| 1 | beyond the count | unconditionally |
| 2 | inside the count, not the newest | only under size pressure, oldest first |

A lower count takes effect the next time a snapshot is taken, since that is when pruning runs; changing the number deletes nothing by itself.

If the budget is still exceeded after tier 2, the plan **reports the overage**
(`RetentionPlan.overBudgetBytes`) rather than reaching into tier 0. A user with one
1.2 GB mod is over any sane budget by keeping a single snapshot of it, and the honest
answer is to say so, not to leave them with no rollback.

Pruning runs after every write that took a snapshot: a base update, a patch placement, a patch removal and a restore. Nothing else triggers it, and a write into several folders prunes between them ([§4](#one-archive-several-mods-one-download)).

It runs after a failed write too, since the snapshot was taken before the copy and still counts. A failed restore is the exception: it prunes nothing, since that could remove the version it was restoring.

The count is configurable and the budget is not. There is no separate age number: a mod that is not touched for months keeps its saved versions, and a mod that is updated often loses its oldest ones sooner, which is what a count means.

### Rollback

Reachable from the History tab of the mod's page, which lists each snapshot with a Restore
([`library-screen.md`](library-screen.md) §15), through `restoreSnapshotFlow`. If restoring meant
finding `<appData>/backups/` in a file manager, "recoverable from the snapshot" would
not be a real answer to a user who has just lost a mesh fix.

A restore **snapshots first**, so it is itself undoable, then copies the snapshot back and removes the files the newer version added,
so nothing of it is left loading. That removal has none of §1's exceptions: a file added by hand since the snapshot goes too,
and the backups dialog says so. The sidecar comes back with the copy, unlike on an update, so the record matches the restored files.

**The rollback list is refreshed whenever a snapshot was taken, not only when the
update succeeded** — and the failure path is the one that matters. A copy that broke
halfway leaves the folder half-old and half-new, and the error message sends the user
to the History tab. The tab is drawn from `modBackupsProvider`'s cached set, so for a mod
being updated for the first time it would have had nothing to list at the single moment the rollback is needed.
`writeUpdate` invalidates *before* the success check, so there is one call rather than one per branch.

### What survives of "preserve the user's `.ini` edits"

Re-applying a user's keybind edits across an update was considered and **rejected**.
The reasoning, recorded so it is not re-proposed:

- **There is no pristine baseline to diff against.** After install, `<mod>/*.ini` is
  the author's file *and* every later change to it, with nothing marking which is
  which. A merge therefore compares old-with-edits against new-shipped and reports
  every **author** change to a keybind section as a user conflict.
- **Recording per-`.ini` hashes at ingest does not fix that.** A hash divergence
  cannot tell a hand-edited keybind from a patch applied into the folder from a
  hand-merge of two mods — so the report's headline would be a guess about *why* the
  file changed, which is the one thing it existed to stop being.
- **The write side is where every hazard lives.** Putting a key back means knowing
  whether the `.ini` still exists or was renamed, whether the keybind still carries
  the same identifier, whether its other settings still make the old key correct, and
  whether it now collides with one the new version added. Four guesses, and a wrong
  one writes a broken `.ini` into the folder — strictly worse than a key the user
  retypes in thirty seconds.

What survives is **read-only**: the finished row names the keys this update moved.
`IniParserService.parseCharacterDirectory` already turns a folder into keybinds, so it
is two existing calls — the snapshot and the folder afterwards — with no matching, no
conflict logic and no write path. A reset keybind is otherwise self-announcing in the
worst way: the user finds out by pressing the old key in-game and having nothing
happen.

Key changes made in Edit info are not carried over either. The `;zenith:` marker comments they leave in the `.ini` ([`key-editing.md`](key-editing.md)) are replaced with the file, so after an update the author's keys are back and the finished row's list of changed hotkeys is how the user learns what moved.

**A diff, not an inventory** (`services/update_apply/keybind_changes.dart`). The first
version listed every keybind the mod had before the update, which is unreadable — a
column of `Skin — F7` with no context asks the reader to remember what it used to be
and compare by hand — and it could never be empty, so it appeared after every update
whether anything had moved or not, which trains people to skip it. Reporting only what
*differs* makes the section self-explanatory and makes it vanish in the common case.

Matched by section name, case-insensitively, because that is the only stable
identifier an `.ini` gives a keybind — the key itself is exactly what changed.
Comparison is on the **display** form and as an unordered token set, so `VK_F7` → `F7`
and `ctrl F7` → `F7 ctrl` are not reported: those are the author's editor, not a
change the user could act on. Keys the new version *added* are not reported either —
they are not something the user lost, and they would land under a heading that says
they were.

---

## 6. The order, and why it is the safety argument

Every update is a job of an update run ([§7](#updating-several-mods), [`update-runs.md`](update-runs.md)), one mod's Update and Reinstall included, and the work is in `services/update_apply/`: `prepareUpdate` (`update_prepare.dart`) is steps 2 and 3, and `writeUpdate` (`update_write.dart`) is steps 5 and 6.
Each step exists to make the next one refusable:

1. **Download** to `<appData>/downloads`. Nothing local has changed.
2. **Extract to temp** and check it produced folders. A failed extraction keeps the
   archive and says where it is.
3. **Preview** — layout and patch shape. Every question that can only be asked before the wipe.
   A question that stops the preparation (the archive's password, which of the archive's folders is this mod) comes back as a value and the preparation is called again with the answer.
   The rest (a patch-shaped download, a patch nothing records) are found together once the preview exists, and so are the folders the write leaves out, which are no question: the finished row names them.
4. **The consent, and the questions.** The press is the consent to the standard facts, which are stated beside the button that makes it: the snapshot, the folder's contents replaced, and the hand edits and rebound keys that go with them, in the footer of the Update N list, in a line above the buttons of the one-mod update window, and in the Reinstall card. A patch layer's Update in that window has a line of its own, since it places the patch's new version and empties nothing. A question only the user can answer stops the job before anything is written ([`update-runs.md`](update-runs.md) §3, §6).
5. **Check that the record can be saved, then deactivate → snapshot → wipe → copy → put the patch back → reactivate.**
   The new files without their record are worse than no update: the mod reads as the old version, is offered the same update again, and a patch can't be taken out right. So a sidecar that is held open, may not be changed or has no room (`ModMetadataService.checkWritable`) stops the write before the mod is turned off (`UpdateApplyFailure.recordBlocked`, `diskFull`), a patch's placement included. The app can't clear any of these itself, so the message links to [`cant-save-a-mod.md`](cant-save-a-mod.md).
6. **Record** the new origin block, prune snapshots, rescan.
   The check above can't rule out a save that fails here. The write then fails as "the files are in, but Zenith couldn't save that", the mod keeps its update mark, and its old files are in History. The way on is to restore those first and update again: a write over a record that names the old files can take a moved patch file for one the user deleted, or keep the patch's own file as the mod's original. Nothing is put back on its own, since that would write to the disk that just refused a write.

A job keeps this order as its three parts: steps 1 to 3 are its download and its unpack lane (`prepareUpdateJob`), step 4 is the press and any question, and steps 5 and 6 are its write (`writeUpdateJob`), which previews the folder again first.
A run never writes a patch-shaped download, and never clears a folder holding a patch nothing records without asking: the preview stops the job as a question, for the mod it is for from its own preview and for every other picked mod of the same archive from that mod's own preview.

The named base (`screens/dialogs/named_base_flow.dart`) is the one download that keeps a window of its own: the base an install's patch names, fetched inside the install's finish with that install's window in front of the user, and the base Make this a patch for… installs under a mod, which the user asked for a moment before in its own window ([Making an installed mod a patch](#making-an-installed-mod-a-patch)). It asks nothing else, since the user named the base a moment before, and nothing reports the write in a window; its failure is a card.
It is two calls, so a caller can check what it fetched before anything is written. The fetch (`fetchNamedBase`) is the download and the unpack in the wait window, with the password and the folders asked over it, and gives back the prepared base or why there is none. Declined is the user ending it, with nothing to say: Cancel, a declined password or folders question, or Open mod page, after which the fetch opens the page in Browse as it ends. Failed is every other ending, each on its own card: the download, the unpack or an empty archive, a file another download is already fetching ("Already downloading"), or the window it asks over gone before it could ask. A fetched base keeps its row in progress until it is ended (`FetchedBase.end`), which ends the row and deletes the unpack and the archive, so a fetch the caller does not write leaves nothing behind. The install makes its new folder base first ([below](#base-first-then-patch--for-both-halves-of-a-mixed-folder)) and ends the row with that write.
`writeFetchedBase` writes a fetched base under a folder that already exists, in this section's order behind a Working card, and ends the row itself; Make this a patch for… is its caller.
It answers what happened as a value (`NamedBaseOutcome`): written; written with its record not saved; refused, when the fetched layout cannot proceed, the placement needs a choice or the folder's record cannot take a base under it, with nothing changed and an error card rather than the raw text of a refused call; or failed. A record that can't take a base under it has a card of its own words (`UpdateApplyFailure.baseUnderRefused`), since it means the folder changed between the press and the write, not that the new files had nowhere to go. A failure that may have moved files reads the library again, since the folder may differ, and its card offers Copy details: a copy that stopped part-way, or any throw from the write, which may come after the copy. A record that could not be saved is the caller's to say, since only the caller knows what the base was for.
The fetch's mod carries no origin. The preparation replays the mod's recorded layout (`ingest`), which is the patch's own archive's, and replayed against the base's archive it would pick the wrong folders; with none, a base archive of one folder needs no question and one of several asks.
Every decision, and the unpack, the preview and the write themselves, are in `services/update_apply/`, which knows nothing about dialogs and is tested against real temp directories rather than a fake filesystem.
The point of the mechanism is what it does to files, so a fake would be asserting the fake's semantics.

`UpdateApplier` reports each part of a write as it starts through an optional `onStep` (`UpdateWriteStep`): saving the old file as a snapshot, replacing the files, and linking it in.
Linking it in is reported only for a mod that was on and is going to stay on, so not when One at a time turned it off during the write.
A write has no progress to report, so these are the only things that can be said about it while it runs.
The patch placement reports the same three, and a callback that throws is logged and ignored, since the write has already turned the mod off.

What the applier does with a download shaped like a patch is pinned by `test/update_applier_patch_shaped_wipe_test.dart`: `_write` clears the folder with no branch on the download's shape, so a patch-shaped file written as a base update leaves only the patch's own files and the recorded patch put back.
That is the applier's behaviour and not a way to write a patch; a patch is a layer, placed by `applyPatchInto`. No update reaches it: a run stops a patch-shaped download as a question.
Make this a patch's base reaches it only for a base whose archive is itself shaped like a patch, and there the folder's whole content is the patch set aside and put back, so nothing the folder held is lost.

### The same order, for a repair

**"Reinstall this version…" is an update at the file id already recorded.**
`screens/dialogs/reinstall_flow.dart` fetches the mod page, finds that one file and puts it in the download queue as a job of the kind `reinstall`, a run of one ([`update-runs.md`](update-runs.md) §9),
so a repair inherits the snapshot, the wipe and the patch put back without any of them existing twice. Only the wording differs, and it has to: "Updated" on a repair's row reads as if something newer was installed,
so the job says "Reinstalling", "Waiting to reinstall", "Couldn't reinstall", "Skip reinstall" and "Reinstalled" wherever an update's says the update's word, its questions included.

**It asks first, in its own card, and nothing after it asks again.**
`ReinstallDialog` opens once the page is fetched, so it can name the file: its name, the author's words for it, when it was uploaded and its size, then the three steps: the folder is saved as a snapshot; the file is downloaded and unpacked, then the folder is cleared and the author's files are written into it; a recorded patch is put back on top, and anything else the user changed, rebound keys included, stays in the snapshot only, while the mod stays on or off as it is.
Cancel there writes nothing and starts no download.
Pressing Reinstall is the consent for those standard facts, and the job stops only for what the card could not say: the archive's password, which of its folders is the mod, a download shaped like a patch, or a patch in the folder nothing records ([`update-runs.md`](update-runs.md) §6).
A repair records no dismissal of its own: it writes the file the layer already names, so it passes nothing over, and the newer files were never shown beside the card.
Its job carries no published list, so a patch it places on top records none either, and its base write keeps the dismissal the layer holds (`keepDismissal`), so an Ignore the user wrote stays.
Rejected: carrying the check's published list, which would record a dismissal through `dismissalAfterTaking` for every newer file of a mod reinstalled while an update is pending; and writing the base's dismissal from that empty list, which clears an Ignore the user wrote.
A repair that waited in the run is skipped when the layer's record names another file than at the press, a restore or an update landed meanwhile, since writing the pressed file would undo it.

It needs its own surface because the update dialog appears when there is a *finding*,
and a repair is wanted precisely when there is none — a mod broken by a game patch, a
file deleted by accident, an edit that went wrong.

**It is offered for a file on record on a tracked mod** (`canReinstall`, over `OriginConfidence.namesFile`), in the right-click menu and on the History tab of the mod's page alike.
A file worked out in the tracking screen counts: the Library names it as the user's file everywhere, and a Reinstall button missing beside "In use" with nothing saying why reads as a fault. A wrong file is undone from the snapshot the write takes first, with the finished row's Undo or from History.
A mod page worked out rather than confirmed (`mod_id_confidence` at `inferred`) counts too, and `canReinstall` asks nothing of it: a page parsed from the mod's source link is the user's own registration, not the app's guess at a name. The write still waits for the user's yes on the card, behind the same snapshot. Decided with the user; it is kept as it is rather than asking for the page to be confirmed first.
A date with no file ("Dated only") names nothing to download, and a mod marked Local was said not to come from its page.

Two things it is not:

- **Not a merge.** The folder is emptied like any update empties it, so a second
  mod merged in by hand, or a texture the user swapped, goes to the snapshot and
  what the folder holds afterwards is the author's files plus a recorded patch.
  That is what "put it back the way it came" means, and it is why the entry exists.
- **Not a fallback to the newest file.** GameBanana deletes file ids, so a mod
  re-uploaded since the install has nothing to repair from — and the flow says so
  rather than substituting the current release, which would be an update wearing a
  repair's label. `fileWithId` accepts an **archived** file for the same reason
  `selectDefaultFile` refuses one: the version on disk becomes archived the moment
  the author publishes anything, so refusing archived files would make a repair
  impossible on exactly the mods most likely to need one.

The entry is offered only where `origin.downloads.first` records a `file_id`. A mod
known only by its page has no version to put back, and asking which file to install
would be that same update in disguise.

### The same order, for a patch installed into a mod

`UpdateApplier.applyPatchInto` is the second caller of that order, and it is here
rather than in the install path because it carries the update's risk rather than an
install's: it writes over a folder the user is already using, and the snapshot is the
only way back. Deactivate, snapshot, place, reactivate — with **no snapshot meaning
no write**, the same trade §5 refuses to make.

What differs is only the copy. An update replaces whole folders by
[§4](#4-replaying-the-install-layout)'s layout; a patch replaces **individual files,
each where the target already keeps that name** (`patch_placement.dart`), because
the two downloads are by different authors and nothing makes their layouts agree.

Three consequences of the file-by-file copy:

- **The extraction wrapper cannot end up nested inside the target.** What is copied
  is the *contents* of the source folder, never the folder — so a folder invented for
  a rootless archive cannot become a subfolder holding a second live `.ini` whose
  `filename` paths resolve beside itself.
- **Nothing is removed on a fresh install**: there is no previous version of the patch to take away.
  An update to the patch removes what its last version recorded and the new one does not ship, as [§1](#what-goes-what-comes-back-and-the-patch-layers-own-update) describes.
- **Our own sidecar is skipped**, as on the update path. An archive can arrive
  carrying one, and copying it over would replace the target's description, gallery
  and origin block.

Where the placement cannot be settled without a guess, nothing is installed and the patch question is asked again with the reason ([`origin-tracking.md` §10](origin-tracking.md#installing-a-patch-into-a-mod-that-already-works)).

A mod the patch was written into loses its session verdict, as one a patch is taken out of does ([Taking a patch back out](#taking-a-patch-back-out)): the patch is a layer the verdict doesn't know.
A write that failed keeps it, since no layer was recorded.

### Base first, then patch — for both halves of a mixed folder

**Layout belongs to the base.** It decides where files live, and the patch is
placed onto it. That one sentence decides every write into a folder that holds two
downloads, and it does not care which of them is the folder's own recorded
identity:

```
   the BASE  updated → written by §4's layout, then the patch back on top
   the PATCH updated → placed over the base, by basename
```

**A patch's own files are not places for each other.** A patch that adds `day/glow.dds` and `night/glow.dds` leaves two files of that name in the folder, and by name alone its next version finds two places for each. A file the installed version recorded at the very path the new version ships goes back there (`resolvePatchPlacement`'s `own`). What the record doesn't settle is refused, a patch that renames one of the two folders included: nothing tells a rename from a version packed a folder deeper, and guessing wrong puts a texture where the `.ini` doesn't look. Taking the patch out and installing the new version is the way there.

**A patch file that can't be copied back over a new base fails the update**, which is rolled back whole. A mod with half its patch is neither the old version nor the new one. A patch file the user had deleted is no failure.

`update_write_route.dart` is that decision, alone and pure, and it is read from the
layer's **index** — `indexOf` and two cases. A role held *relative* to whichever
download a sidecar called primary is the rejected alternative: the two install
orders put the same download in different records, so the same folder needed five
branches and answered differently depending on which half arrived first. The stack
has no such ambiguity.

**Skipping the re-placement fails silently, which is why it is not optional:**

```
  folder holds the patch:  Body.dds                  (patch author's layout)
  base archive ships:      ellen.ini, Textures/Body.dds

  base written, patch left where it was:
      Body.dds           ← the patch, referenced by nothing
      Textures/Body.dds  ← the base, and this is what ellen.ini loads
```

Nothing is missing, nothing errors, the folder looks complete, and the patch does
nothing. The same shape is why an update to the *patch* half must not replay the
folder's layout: the archive's root-level file would land at the root, beside the
one it should have replaced.

**The snapshot is the aside.** `applyBaseThenPatch` notes which recorded patch files
the folder holds and how they are spelled, wipes the folder and writes the base as
any download is written, then copies those files back from the snapshot onto the new
layout. Nothing is copied to a second temporary place, because the snapshot §5 takes
unconditionally is already a full copy.

The placement is resolved **before anything is deleted** — against what the copy is
about to lay down, which is all the folder will hold by then — so a target that cannot
be settled stops the operation while the patch is still in place.
That check is one function (`placementOverBase`), which `_write` calls and a caller can call on a preview before it asks for a write, so the check before a press and the write's own check cannot disagree.

**A base written under a folder whose record names none takes a uid given before the write.** A base can go under a folder whose record holds only the folder's own download, or no record at all. The record is written after the files, so the write is told the new base's uid (`writeUpdate`'s `baseUnder`, with the base's record template): where the base has a file at a path the folder's files go back over, the base's file is kept in that uid's store, every layer the folder already records counts as a patch above it, and no store is emptied, since none is the new base's yet and the bottom layer's belongs to what becomes the patch. `_recordOrigin` then inserts the base under the stack with that uid (`withPatchShape`) at `exact` with the files written, sets `patch_shaped`, gives the folder's own layer the files put back, and drops the folder's `sibling_group`, which named the archive of the download that is no longer at the bottom. A folder with no record gains a layer for its own download above the base, with a uid of its own. Keyed by the bottom layer at the write instead, as the update of a folder that already has its base is, the base's files would be kept under the patch's own uid, and taking the patch out would give back nothing.
Whether the folder can take a base under it is decided once, from the record the write reads before anything moves, and the put-back and the record after the files both follow that one decision (`UpdateApplyResult.baseUnder`). A record of more than one layer already has its base, and refuses the write with nothing changed (`baseUnderRefused`), since writing on would file the base's files under a uid no layer is given. A record of one layer from the base's own page goes ahead: a base and a patch of one page are two layers ([`origin-tracking.md`](origin-tracking.md#two-layers-of-one-page)), so the base is inserted under that layer with a uid of its own, and the layer keeps its uid and becomes the patch. The press refuses only the very file the folder holds.
Whether the record was written comes back with the write (`AppliedUpdate.recorded`). The named base reads it; an update run's write does not.

**An install makes its folder base first.** An install answered "as a new mod, with the mod it patches" has no folder to set aside, and makes none until its base is in hand: the base is downloaded and unpacked before anything of the patch lands, then the new folder is made with the base written into it by its layout (`copyByLayout`), then the patch is placed over it by basename (`placementOverBase`, `placeFileOver`), the base's file kept under the base's uid wherever the patch writes over one, and the record (the base at index 0 at `exact`, the patch's layer above it with the files it placed, `patch_shaped`, no `sibling_group`) is written once, after the files (`ModManagerService.importPatchOverBase`). No snapshot is taken, since the folder holds nothing the user had: a write that stops part-way, or a record that can't be written, removes the folder, so no install leaves a folder of the patch alone. A name another folder already has is found before the base is downloaded, and nothing is fetched for it; one taken after that is found again right before the folder is made, refused and left alone, never removed, and only a folder the write itself made is ever removed.
A patch file goes over the base's file of the same name whatever the case of either, at the base's spelling (`spellingOver`), here and when an update puts a patch back: the loader matches names without case, so a second spelling beside the first would load both.

### Which files are the patch's

The **per-download file registry** ([`metadata-schema.md`](metadata-schema.md)) is
the record all of that depends on, and it is written by every path that lays files
into a folder — an ordinary install included, not only a patch. Each layer of
`origin.downloads` carries its own list, and the flat `ingest.patch_files` is the
derived union of every layer above the bottom.

**Every entry says whether it went over something**, and that is what makes the
record act on rather than merely read. `added` is the download's alone; `replaced`
has a predecessor. Nothing else can distinguish them afterwards.

- **It cannot be derived later.** A mixed folder is byte-for-byte
  indistinguishable from an ordinary one — the same reason `patch_shaped` has to be
  captured at install.
- **Recorded rather than re-downloaded**, because a patch's mod page can be
  private, trashed or withheld by the time the base updates, and a rebuild that
  needs a page which no longer exists is a rebuild in name only. It also makes the
  rebuild offline and free. This supersedes keeping the patch's archive on disk,
  which would need a retention rule in a shared, pruned `downloads/`.
- **On-disk spelling.** These paths open files, and a lower-cased one deletes
  nothing on Linux and leaves a second copy behind.
- **It records what the app wrote**, so a path that is gone is reported and
  skipped, never restored: the user deleting one of those files is an edit rather
  than damage.
- **Each patch takes only the files that came from its own record.** A folder with two patches puts back the union of
  both, and `applyBaseThenPatch` answers each file by the recorded path it came from (`UpdateApplyResult.placedFrom`),
  since the new layout often moves it. A patch records the files placed from its own paths, so one whose files were
  all missing records none. A folder with a single patch gives it every file placed, which also gives a record that
  predates the per-layer registries its first.
- **Each layer's copies survive the base update.** Only the base's store is emptied, since the old base's files are in the snapshot and nothing refers to them; the new base's file at every path a patch records goes into the base's store, and the topmost patch's file comes back from the snapshot onto disk. A patch's own version of a file does not depend on the base, so every patch store is kept, and where the new layout moves a path its entries are renamed to follow. Each path's role is set against the new base: `replaced` where it wrote a file there, `added` where it didn't. A path whose topmost patch's file was gone from the folder leaves every patch's record, and the copies other patches held of it go with it. So does a path whose patch file could not be copied back: the new base's file goes back on disk from the base's store, and the path is logged as not put back; the update still reads as done.
- **It is re-written after every write that moves the patch**, which
  `applyBaseThenPatch` does by design. `ingestAfterUpdate` carries it — and
  `patch_shaped` — across an ordinary update for the same reason: rebuilt from
  scratch there, an update would quietly turn a folder the app knows is two
  downloads into one it thinks is one.

A folder with **no** record — merged by hand, or installed before the record
existed — still gets its base update, after a question saying plainly that the
patch cannot be put back. Offered rather than refused because the update is what
the user wants and the snapshot makes it reversible; said rather than silent
because the loss is invisible otherwise.

### Taking a patch back out

The reverse operation, and the same order: **deactivate, snapshot, change, reactivate**, with no snapshot meaning no write. Before any of it, a mod whose record can't be saved is refused, as an update is ([`cant-save-a-mod.md`](cant-save-a-mod.md)). `planPatchRemoval` (`services/patch_removal.dart`) decides it through the planner of [§5](#every-layers-own-version-is-kept-in-the-folder); `UpdateApplier.removePatch` performs it.

Five outcomes per recorded file:

| | |
|---|---|
| the patch is on top there, and a layer under it has a copy | **that copy comes back** — another patch's, or the mod's own |
| the patch is on top there, and nothing is under it (`added`, no patch below records it) | **deleted** |
| the patch is on top there, and the copy under it was never kept | **left as the patch made it**, and said on the confirmation before it is answered |
| a patch above it records the path too | **left alone**: the file there is that patch's; only this patch's copy leaves its store |
| not in the folder | **left alone** and named — an edit, not damage |

**Copies come back before anything is deleted.** Both orders leave the same folder when every step works; this one is better when they do not, because a copy that could not come back leaves the patch's file in place, while a delete that ran first and a copy that then failed to come back leaves a hole. A copy comes back by a rename out of its store, so one that fails is still held.

**The patch's store is dropped after the moves, whatever failed**, since its record goes too (below). It holds only the patch's own versions of files a patch above covers, and those go with the patch. A copy that could not come back is still in the lower layer's store, since it moves by a rename.
A patch the record no longer has when the Take out reads it is refused before the snapshot, and says the patch is not in the folder any more rather than "Patch removed".

**A store no layer of the record names is dropped by the next write that takes a snapshot** (`LayerStore.discardUnnamed`): a base update, a placement, a patch layer's update or a Take out. One is left when a Take out finds the patch's files already gone, which takes no snapshot and so moves no file, or when a write stopped before its record was saved.

**The record goes even when some files could not be moved.** What it claims is that the folder holds that patch, and afterwards it does not — a record kept "until the files are sorted out" would go on offering to update a patch that has been taken out. The leftovers are named on screen instead. A record that could not be written is said too, since the folder then still lists a patch whose files are gone.

**Any patch, wherever it sits.** Each layer's version of a shared file is kept under that layer, so taking out a patch with another on top of it changes nothing the upper patch owns. A patch whose files are all covered by patches above still comes out with its own snapshot: it changes no file on disk, but it drops the copies a later Take out or reorder would have brought back.

**Never the bottom layer.** Removing what the folder *is* would leave a patch with nothing to patch — the broken state `patch_shaped` exists to warn about — so it is refused on its merits rather than being unexpressible; the thing a user wants there is deleting the mod, which already exists.

**And only a layer with a file registry**, from GameBanana or dragged in alike. A patch merged in by hand is recorded, may be checked for updates, and still cannot be removed, because nothing says which of the folder's files are its — so the menu entry is **absent** rather than present and refusing. Such a patch is only a record, and the tracking dialog's step 3 can take that record off, as a tracking change that moves no file ([`origin-tracking.md` §10](origin-tracking.md#adding-a-patch-by-hand)).
The question a base update asks before it removes a patch's files is asked only when no patch in the folder has a file list, so taking the last such record off takes the question away; with another record-only patch left it stays, and beside a patch with a file list it is never asked.
A patch installed before each layer listed its files is the exception: its files are in `ingest.patch_files`, so step 3 keeps it on record rather than leave that list naming files no layer records.

**Three ways in, offering the same set.** The card's right-click menu names each removable patch, a dragged one by the archive or folder it was dropped as, the History tab of the mod's page gives each one a Take out ([`library-screen.md`](library-screen.md) §15), and the update dialog carries the same entry on the patch's own layer — in a menu beside that layer's ↗, not in the row of update buttons under it: those act on the release being reported, this acts on whether the folder holds the patch at all.
It is the surface that matters most for the case, since a patch somebody no longer has is usually noticed when something offers to update it.
All three ask `removablePatches`, so none can offer what another refuses, and the dialog closes after a removal because the layers it drew are what changed.

**Every Take out drops the folder's session verdict** once the layer is gone, these three and the tracking screen's alike, since all of them run `removePatchFlow`, whose write half does it (`writePatchRemoval`, `forgetPatchRecord`, `forgetUpdateCheck`). An update run's Undo of a patch it added runs that same write half without the question ([`update-runs.md`](update-runs.md) §8), and puts back the mark the run's write kept once the verdict is dropped.
A verdict names the folder's layers, so kept it would go on naming the patch that came out; dropped, the folder reads as not checked until the next check.

### Making an installed mod a patch

"Make this a patch for…", in a mod's right-click menu, turns a mod the install did not take for a patch into one. Patch detection misses some patches, and a missed patch installs as an ordinary mod that does nothing in the game until the mod it patches is in its folder ([§2](#2-patch-detection)). The window (`make_patch_modal.dart`, board `MakePatchModal`) offers the two answers the install's patch window offers, from the other side: put the mod into a mod the library has, or install the mod it patches from GameBanana underneath it. Nothing is picked for the user, and each answer lists what it will do before its button is pressed.

**It is offered for a mod whose folder records at most one download** (`canMakePatch`, `services/make_patch_plan.dart`): a folder with no record, an ordinary mod, and a patch-shaped folder with nothing named under it. A folder that already holds a mod and a patch is two downloads, and making it a patch of a third would take its stack apart.
**The press is refused while the mod, or the mod picked to take it, is being written or is in an update job that has not ended** (`folderInRun`): a queued update of the mod's base would otherwise find its layer under a patch after the second answer, or its folder gone after the first.

**Put it into a mod you already have.** The mod's files are placed into the picked mod as a patch layer, by the write a patch installed into a mod uses ([above](#the-same-order-for-a-patch-installed-into-a-mod)), and the mod's own folder then goes to the system trash, with its saved versions kept. In the order that is the safety argument (`putPatchInto`, `screens/dialogs/make_patch_flow.dart`):

1. **The mod's folder is marked as being written for the whole of it, and the target's for its write** (`whileWritingMod`), so an update run skips them at their turn and closing the app waits.
2. **Everything is read again from the disk**: both folders exist and are still the folders the window showed (their uids), neither is being written by something else or in an update job that has not ended, the mod still records at most one download, its folder reads whole and holds files of its own, the target is not a patch with nothing named under it and does not already hold the mod's own file, and the placement still settles. A failed check changes nothing and says why. A folder that can't be read whole is refused rather than taken for the files it could list, and one holding only its sidecar would make a layer that records nothing, and either would then go to the trash.
3. **The target is written as any new patch layer is** (`placePatchLayer`, `services/update_apply/update_write.dart`, which the update run's patch placement uses too): turned off if it was on, saved as a snapshot, each of the mod's files placed where the target keeps a file of that name or at its own path where it keeps none, the target's own version kept in the store of the layer it belongs to, turned back on as it was. **No snapshot, no write.** The mod's `.zzz-mod-manager/` is never read as one of its files.
4. **The layer is recorded on top of the target** with the files it placed, and `placePatchLayer` hands back whether that record was written. It is the mod's own download record, so its page, file, version and confidences carry over and its update check moves with it. A mod marked Local, or one with no page, becomes a layer with no page: it is taken out like any other, and is not checked for updates.
5. **Only when the write landed and the record was written**, the mod is turned off and its folder goes to the trash through the delete ([`deleting-mods.md`](deleting-mods.md)). It is turned off first because a trash that refuses turns a mod that was on at the delete's start back on, and with the target already holding its files that would load them twice. A mod still on after that, its link not removed, is kept and not trashed: the delete would fail to turn it off the same way, and turn it back on when the trash refused. Reading the target's keys again and pruning the snapshots after the write are not part of the placement: one that fails is logged, and the flow goes on.

**Nothing is removed before the target's write has landed and been recorded.** A failure up to step 4 leaves the mod as it was, and its card's Restore brings the target back from its snapshot; nothing is restored without that press. Step 5 is the one the target's snapshot cannot undo, and the trash is what makes it recoverable; the saved versions are kept so a folder put back from the trash has its history again. So its result has no Undo: restoring the target's snapshot would take the patch's files out and could not bring the mod's folder back.

**A target that cannot take it is greyed or refused in the window.** Greyed, with the reason on its row: one recorded as a patch with nothing named under it, since the bottom layer of a record is its base, and one already holding the mod's own file. Refused when picked, the reason under the list and the button disabled: one none of whose files the mod's files match, which is almost certainly the wrong mod, and one holding the matched files twice, which was merged by hand. A target holding a patch from the mod's page takes this one on top as a patch of its own, and neither can be updated while both are there ([`origin-tracking.md`](origin-tracking.md#two-layers-of-one-page)); the window says so. A mod whose own folder can't be read whole, or holds no files, has every pick refused.

| Outcome | What the user is told |
|---|---|
| Written, recorded, folder in the trash | Done, with Show |
| A check at the press failed | Error, with the reason; nothing changed |
| The snapshot could not be taken | Error; nothing changed |
| The write broke and the target was put back | Error, with the reason and How to fix it or Copy details; both mods as they were |
| The write broke and the target could not be put back | Error, with Restore of the target's snapshot; the target off, the mod untouched |
| Written, the record could not be saved | Error, with Restore; the mod's folder kept |
| Written and recorded, the trash refused | A warning that stays, the mod left off, with Open folder, and Delete for good… where the platform has no trash |
| Written and recorded, the mod could not be turned off | A warning that stays, saying it is still on, with Open folder; the mod's folder kept |

**Install the mod it patches from GameBanana.** The mod's folder stays, and the picked file of the mod it patches is written underneath it: the folder becomes that mod with this one on top. It is the named base ([§6](#6-the-order-and-why-it-is-the-safety-argument)) with the whole folder as the patch, since the folder holds only this mod: the download and the unpack in the wait window, the archive's password and folders asked over it, then the snapshot, the clear, the base written by its layout and the mod's files put back over it by basename, with the base's own versions kept under the uid it is given before the write ([above](#base-first-then-patch--for-both-halves-of-a-mixed-folder)). The base's layout is asked fresh rather than replayed from the folder's record, which describes the mod's own archive. A base whose file holds the mod's files twice is refused after its download, with nothing changed. The file picker greys the mod's own file, which can't be its own base; another file of the mod's own page can, and becomes a layer of its own under it. The press reads the folder again as the first answer's does (it exists, is the folder the window showed, is not being written or in an update job, records at most one download), and refuses before the download a folder that can't be read whole or holds no files, since there would be no patch to put back over the base.

**Both writes record after the files.** The base goes in underneath at `exact` with the files written, the mod's own layer becomes the patch over it with the files put back, `patch_shaped` is set, and the base's layout is recorded for its next update. A cancelled download, a declined password, a failed unpack or a refused snapshot therefore leaves nothing to take back, and the write's snapshot, taken before the record changed, brings the files and the record back together. The folder keeps its name, its place in the library, its description and pictures, and its on or off state ([§1](#1-the-mechanism-is-wipe-and-write)); Edit info's Name field renames it. Its result is a Done card with Undo, and a record that could not be saved is an Error with Restore. A base sharing no file name with the mod is written anyway, the mod's files at their own paths beside it: the user picked it, the window named the file, and Undo takes it back.

---

## 7. Updating several mods, and what is refused

### Automatic updating — considered and refused

**An update is applied only by a run the user started, from a press that names the mods and the files they picked.** Automatic updating, with no press, is refused. This is a rule about the feature, not a gap in it, and it is recorded here so it is not re-proposed as an obvious convenience.

The reason is the subject of this whole document: **an update overwrites a live
install, and ZZZ modding has no standard.** Everything §1 to §3 describes is the
app doing its careful best with folders that are frequently two downloads deep,
`.ini` files written against a case-insensitive loader by hand, and archives
whose layout the author changed between releases. When that goes wrong the
recovery is a person looking at a mod folder and working out what happened —
and that person has to have **asked for this update of this mod**, not discover days later that a mod they have since edited was silently replaced.

A run goes on in the background once pressed, and that does not make it automatic in this sense ([`update-runs.md`](update-runs.md) §3): the user pressed a button that names how many mods, picked a file for each and read the footer that says what an update does; every case that can hurt a folder in a way the snapshot does not announce still stops and asks; and the run's rows say what happened to each mod.

Two things follow, and the second is the one that is easy to get wrong:

- **Confidence is not the mitigation.** `exact` on both axes is a strong
  statement about *which file this is*. It says nothing about what the folder
  holds, which is where every hazard in this document lives. A byte-perfect
  identification of the right successor still overwrites a hand-merged second
  mod.
- **Nor is the snapshot.** §5 makes it unconditional, so recovery exists — but
  none of the accepted losses announce themselves, which is exactly why the age
  floor beats the count cap. A recovery nobody knows to reach for is not a
  substitute for the user having seen the change happen.
- **Nor is the folder the unit.** One `exact` verdict fans out to **N
  folders** ([§4](#one-archive-several-mods-one-download)), and one banked
  archive hash can mark a whole sibling group `exact` at once — so an automatic
  write would rewrite every member of an archive from a single decision nobody
  made. A run writes only the mods the user picked, and a member nobody picked stays marked.

**Checking is a different act and is automatable**, because it reads a mod page
and draws a badge: nothing it does is hard to undo. That half is opt-in and
shipped — [`update-checks.md` §5.1](update-checks.md#51-checking-at-startup).

Consequently no code gates on "`exact` on both axes": nothing writes without a press, so nothing needs the gate.
The rule is stated in prose in [`origin-tracking.md` §1](origin-tracking.md#1-two-axes-confidence-and-provenance),
and what the code does draw on is the weaker `OriginConfidence.isConfirmed` line, which caps the update verdict.

### Updating several mods

**Update N** sits beside Check all for updates on All mods and on the Updates page, and opens one list of every mod that has a newer file to install and is not already in an update run.
It is not "Update all": the user names the file for each mod.
Pressing the list's Update starts the picks as a run in the background ([`update-runs.md`](update-runs.md)) and closes the list: no window opens for any mod, nothing is confirmed, waited on or reported in a window, and the app stays usable while the Updates page's rows, the Downloads panel, the sidebar badge and the cards show the run.
**The press is the consent**, as Reinstall's card is for a repair: the list's footer says that each update keeps the file the user has now as a snapshot and then replaces the folder's contents, and that changes made by hand and keys the user rebound are replaced by the author's.
Under it, in amber, the footer warns when a snapshot of each picked folder and the picked files that can wait at once are more than the app's data folder has free, "These updates may not fit: 2.1 GB needed, 1.4 GB free."; it disables nothing, since the real checks are at the download, the unpack and the snapshot ([`update-runs.md`](update-runs.md) §10).
Only one list is open at a time. A run never disables Update N: it counts the mods not already in the run, and a press while a run goes adds those.

**The list** (`UpdateModal`) is a snapshot of the mods the checks found a newer file for, taken when it opens, newest upload first.
It is a snapshot because an ignore turns a verdict into "no update", and a list read live would drop the card before Undo could be pressed.
N counts the mods that have a file to install and a write route, which can be fewer than the sidebar's Updates count: a verdict with no file to name ("its page changed", a taken-down file whose page lists only files released with it) is an update to know about and has nothing to install.
One card per folder, on the layer that has the update, marked Patch when that is a patch.
- **One file per mod, and nothing is picked for the user** except where a mod has exactly one newer file. With several, the app's own candidate carries a chip ("matches your variant", "newest published") and is never selected, since a guess may inform and never drive.
- **Ignore** is the Updates page's: it is written at once, dismisses the layer and every same-page layer listing the same files, and collapses the card to "Update ignored" with Undo, which takes back exactly what it dismissed and reopens the card with no file picked. Leaving the list does not undo an ignore, and the title keeps the count the list opened with.
- **The button counts the mods with a pick**, and reads "Update" disabled when none has one. It starts nothing itself: it hands the picks back, and the host that owns long work above the page switcher puts them in the download queue.

**The run** (`LibraryActions.updateMods`) puts one update job per pick in the download queue in one call (`enqueueUpdates`), and `DownloadQueueHost` downloads, unpacks, previews and writes them in lanes of their own: how many at once and in what order is [`update-runs.md`](update-runs.md) §4.1.
A job's write is this document's: snapshot, clear, copy, the recorded patch put back, record ([§1](#1-the-mechanism-is-wipe-and-write), [§6](#6-the-order-and-why-it-is-the-safety-argument)).
- **What stops a job and asks.** The archive's password, asked in the archive password window and asked again after one that did not open the archive; which of the archive's folders is the mod, when the layout is unknown or changed, asked in the folders window; a download shaped like a patch, asked in the patch window, whose answers put it on top of the mod or of a different mod as a patch layer, by placement; and a folder holding a patch nothing records, asked as Update anyway or Skip update ([`update-runs.md`](update-runs.md) §6). Each is asked about the mod it is about, the mod the job is for or another picked mod of the same archive. Closing a window leaves the question waiting; Skip update ends it, writing nothing to that mod and leaving its update mark. A patch-shaped download is never written by the update's clear ([§6](#6-the-order-and-why-it-is-the-safety-argument)).
- **A failure is the mod's own.** It has its own row, card and reason, and the other jobs go on. A failure every later job would share (no room, a snapshot that could not be taken, a write that broke) holds the jobs not yet written instead, each reading "Waiting" with the mod that failed, reported by one card, "Updates stopped" ([`update-runs.md`](update-runs.md) §4.4). Continue, on that card and on the Downloads panel's Updating heading, sets the held jobs going again once the user has made room, and Cancel all beside it ends the run.
- **A mod whose folder something else is writing at its turn is skipped**, and so is one whose folder something else started writing after its job began reading it, one that left the library or whose folder was renamed meanwhile, one whose update was ignored since the press (in the session's verdict, or a sidecar dismissal written or raised since the press that reaches the picked file), and one whose layer's record names another file than at the press while the session's verdict no longer offers the update (another job of the run, or Update it); each has its reason on its row ([`update-runs.md`](update-runs.md) §10). So another write or an Ignore, made while a job waits or while it reads, is not written over or erased.
  The limit is the session's verdict, which a restore leaves as it is while it offers an update: a restore made before the job's turn that brings back a newer file than the picked one, or a file with no record, leaves the verdict offering the update, and the job writes the picked file over it. That write takes its snapshot first, so the restored version is on the mod's History tab. A restore of a version whose record names the picked file, or whose sidecar holds another dismissal than at the press that reaches it, is read as already updated or ignored.
- **Mods picked with the same file are one job**: one download, one unpack, and a write per folder in the order picked. The run writes only the picked mods; a member of the archive's group that was not picked stays marked ([§4](#one-archive-several-mods-one-download)).
- **A second press for a mod already in the run adds nothing**, and neither does a pick whose file another download already holds past the point it could join; a Note says how many picks were not added and names them. A press during a run takes later places than the first press's jobs, so a patch picked in the earlier press is written before a base picked in the later one; the base write puts the recorded patch back, so the folder comes out the same.
- **One mod's Update and Reinstall are a run of one** ([`update-runs.md`](update-runs.md) §9). The update window's Update puts one job in the queue through the same press, logged as the same consent, and closes, a line above its buttons saying what the list's footer says; Reinstall's card puts in one job of the kind `reinstall`. A second press for a layer already in the run adds nothing there too, and a Note says why.
An update the user had ignored is still installable from the window: the dismissal it was pressed over is not read as an Ignore made meanwhile, so only one written or raised after the press skips the job.

Keybinds rebound inside a folder are reverted by each update's shipped `.ini` and are not carried over, as [§5](#what-survives-of-preserve-the-users-ini-edits) states; the list's footer says so before the press.

### Known gaps

Stated because each one bounds what this feature currently promises.

- **A group only exists for an archive installed through the app.** `sibling_group` is
  written at install and the offline backfill cannot reconstruct it, so a library that
  predates the origin block gets no grouped updates, ever
  ([§4](#one-archive-several-mods-one-download)).
- **A repair does not group, so it still pays one download per folder.** `reinstall`
  suppresses the group outright, on the grounds that the user asked about one folder —
  which leaves three broken members of one archive costing three transfers of it, the
  exact cost [§4](#one-archive-several-mods-one-download) exists to remove. It is the
  one place the original problem survives. Repairing several folders is also a
  different question from updating them, since nothing is newer and the only reason to
  do it in bulk is that they broke together.
- **A patch nothing recorded is lost to the next base update.** The wipe takes it
  and only a record can put it back. Every mixed folder assembled by hand before the
  app recorded patch files is in that state, the update stops to ask about it, and the
  snapshot holds the files — but the app cannot rebuild the folder from them.
- **A mixed folder is only watched in full once the user says what else is in it.**
  The origin block's own fields describe one download, and in the common ordering
  they name the *patch* — so a check against them alone never looks at the base mod.
  Applying an update is **not** the broken part; the wipe and the patch put back do the right thing there.
  Two things close it, and the second needs a person:
  `ingest.patch_shaped` is recorded at install, which is enough to refuse the clean
  verdict ([`UpdateOutcome.tracksPatchOnly`]) but not to watch the other mod; naming
  that mod **inserts it as the bottom layer**, and the check then folds both pages
  into one verdict ([`origin-tracking.md`](origin-tracking.md#10-a-folder-that-holds-two-downloads)).
  **The flag is recorded rather than derived because the folder is legible only at
  install**: once the base mod's files are dragged in around the patch, every
  reference resolves — and for an asset patch the two downloads have merged into
  one set of files — so no later scan can tell it apart
  ([§1](#1-the-mechanism-is-wipe-and-write)). That is also why **nothing can offer to fix
  a folder that is already mixed** — the app has no way to know it should ask, and the
  resolve dialog is the only route in.
- **`ModManagerService._copyDirectory` is a second copy of the same walk** as
  `utils/directory_copy.dart`, with one behavioural difference: it follows links,
  where the shared one does not. Unifying them changes the *import* path's behaviour,
  so it was left alone rather than fixed as a drive-by.
- **Skipping an update at its question costs a full re-download.** A Skip that ends the job deletes its archive and its unpack ([`update-runs.md`](update-runs.md) §7), and so does declining a named base.
  That is deliberate: the alternative is keeping every declined archive in a folder the user does not manage, and archives reach 1.24 GB. It is a real cost on a slow connection.
- **Not verified on Windows.** That includes the deactivation for open file handles in [§1](#1-the-mechanism-is-wipe-and-write):
  it exists because the game's loader holds handles there, and no update has yet run against a held file.

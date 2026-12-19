# Mod origin tracking

Reference for how the app works out **which remote mod and which file** a local mod
folder is, how sure it is of that, and what each level of certainty is allowed to
drive.

**This documents what the code does today.** Where behaviour is planned but not
implemented, it says so.

> Scope: the meaning and the lifecycle of a mod's `origin` block — the confidence
> model, every route that writes one, the offline backfill, how an unknown origin is
> surfaced and resolved, and the read model built on top. The block's **on-disk
> shape** (every field, its type, and how it survives a save) is
> [`metadata-schema.md`](metadata-schema.md#the-origin-block). What an install fills
> in *besides* origin — description, gallery, tags, character — is
> [`metadata-autofill.md`](metadata-autofill.md). Writing a newer download over an
> installed mod — which is the other route that rewrites a block — is
> [`applying-updates.md`](applying-updates.md). GameBanana's own protocol is
> [`gamebanana-api.md`](gamebanana-api.md).

Related: [`../CLAUDE.md`](../CLAUDE.md) for the service/layer architecture.

---

## 1. Two axes: confidence and provenance

**Confidence** is how sure we are *which remote file this is*. **Provenance** is
*where the folder came from*. They are separate axes, and a single enum named after a
source would mislabel the interesting case: a hand-imported archive whose md5 matches
the checksum the remote publishes is known exactly, despite never having been
downloaded by us.

Confidence tiers, strongest first:

| Tier | Means | Reached by |
|---|---|---|
| `exact` | We know the file | We downloaded it, or its archive hash matched a published checksum |
| `user` | The user told us | Confirming an identity or picking a file in the resolve dialog |
| `inferred` | Worked out by the app, not confirmed | A `source_url` parse, a name match; for a file, one the tracking screen worked out and the user accepted ([§7](#7-the-bulk-resolution-pass)) |
| `assumed_latest` | "Don't know what I have, got it around then" | The resolve dialog's third answer, or the bulk action |
| `unknown` | Nothing on record | A manual import; the default |

Provenance values are `downloaded`, `imported_archive` and `imported_folder`.

Four rules follow from the split, and they govern everything below:

- **Only `exact` names a file with certainty** — and on *both* axes, since knowing
  the mod but not the file is not enough to know what to replace it with. Anything
  weaker may badge, suggest and prompt, but its verdict is capped at "possibly
  outdated" ([`update-checks.md`](update-checks.md#the-cap-that-confidence-imposes)).
  `inferred` in particular came from a free-form text field a human typed, so its verdicts stay capped until it is confirmed.
  Reinstall still writes from it on the user's yes, since a link the user typed is their own registration ([`applying-updates.md`](applying-updates.md) §6).
  **This is not a licence to overwrite on its own.** `exact` is a claim about
  *which remote file this is*; it says nothing about what the mod folder holds,
  which is where every hazard of applying an update actually lives. An update is applied only by a run the user started, from a press that names the mods and the files they picked; automatic updating, with no press, is refused rather than unbuilt —
  [`applying-updates.md` §7](applying-updates.md#automatic-updating--considered-and-refused).
- **Identity and version are separate unknowns.** "Which remote mod is this?" is
  often recoverable offline by parsing an existing `source_url`; "which file of it?"
  almost never is, because the archive is deleted after extraction. So they carry
  separate confidences (`mod_id_confidence`, `version_confidence`) and resolve
  independently.
- **"Origin unknown" is a permanent state, not a migration to be finished.** Legacy
  libraries, drag-dropped folders, mods from sites we don't browse: all of them are
  legitimately untracked. That is why the model gives it a first-class tier, the
  library card gives it a visible status ([§4](#4-the-status-slot-and-the-needs-attention-filter)),
  and resolution lives in the UI rather than in a one-time wizard.
- **It heals itself, so the guessing can stay conservative.** A mod whose identity is known becomes `exact` on both axes the first time it updates through the app,
  since the update writes the block a download writes ([§2](#2-where-an-origin-comes-from)). An unknown version is a one-time speed bump per mod,
  so the heuristics only need to get identity right, and that is why they guess little and the UI stays light rather than becoming a migration wizard.

---

## 2. Where an origin comes from

| Route | Writes | Confidence |
|---|---|---|
| **Marketplace download** | `source`, `mod_id`, `file_id`, `version`, `version_label`, `file_name`, `file_uploaded_at`, `provenance: downloaded`, `archive_md5`, and `updates_dismissed_until` for a file below the newest its page offers | **`exact`** on both axes |
| **Imported archive** | `provenance: imported_archive`, `ingest`, `installed_at`, `archive_md5` | `unknown` on both |
| **Imported folder** | `provenance: imported_folder`, `ingest`, `installed_at` | `unknown` on both |
| **Offline backfill** ([§3](#3-the-offline-backfill)) | `source`, `mod_id`, `installed_at` | `inferred` identity, no version |
| **Resolve dialog** ([§5](#5-the-resolve-dialog)) | identity and/or version, or `tracking: "off"` | `user`, or `exact` on a hash match |
| **Applied update** ([`applying-updates.md`](applying-updates.md)) | `source`, `mod_id`, `file_id`, `version`, `version_label`, `file_name`, `file_uploaded_at`, `provenance: downloaded`, `archive_md5`, `ingest`, `installed_at` | **`exact`** on both axes |

A download starts from a chosen row of a chosen mod's file list, so mod id, file id,
version and variant label are all known before the first byte. `exact` there is the
honest tier rather than an optimistic one: the user picked this file of this mod and
we fetched exactly that file id, with nothing inferred. What it buys is an
**uncapped verdict** — "an update is available" rather than "possibly outdated" —
so a download is what lets the check speak plainly about that mod afterwards.

Manual imports land at `unknown`, correctly. A dragged-in folder or a hand-supplied
archive carries no remote identity; its route to `exact` is an `archive_md5` match at
resolution time, not the install path.

**On any ingest we did not download ourselves, the inbound `origin` block is
dropped.** A mod folder passed around on Discord arrives carrying somebody else's
sidecar — a claim about a remote file we never made, on the field that decides
which mod page this folder is checked against and which file the Update button
would write over it. The user-facing fields are kept, since those travelling is the
whole point of a sidecar. This is enforced by construction rather than by a branch;
see [`metadata-schema.md`](metadata-schema.md#the-origin-block) for how.

**An applied update rewrites the block rather than amending it**, through `ModOrigin.updatedTo`.
It reaches `exact` on the same grounds a download does — the user picked this row of this mod's file list and the app wrote exactly that file id — and `provenance` becomes `downloaded` even for a folder originally imported by hand, since the bytes in it now came from an archive this app fetched and extracted.
Two fields are **cleared**, each of which would otherwise be a lie about the folder as it now stands: `baseline_remote_date` (a date-based guess beside an exact file id) and `updates_dismissed_until` (the update was taken, and keeping it would silence the next release too).
`tracking` survives untouched — it is the user's own statement about whether the mod should be watched at all.
`ingest` is refreshed from the layout the update actually used, which is how a pre-`ingest` mod gains one.

**`mod_id` is the only record of which mod a folder is, and every link is built from it.** `modPageUrl` (`utils/url_utils.dart`) is what each surface offering the folder's page asks — the context menu entry, the details panel's links — and it answers `gameBananaModUrl(base.mod_id)` or nothing.
The id is the **base** layer's: a patch written on top modifies the mod, it does not change which page the folder belongs to.
The update dialogs open the reported layer's page instead, through `gameBananaModUrl` of that layer's `mod_id`: a folder of two layers has two pages, and the update being read about is one layer's.

There was a second answer, and losing it is the point. `source_url` was the mod's
page as free text on the sidecar, shown as a link and editable in the edit dialog —
so a user who noticed a folder bound to the wrong mod could correct the half that
drove nothing, while the half the update check reads could not be edited at all.
Worse, the two routes that filled them were different: an install wrote both, but
resolving a mod through the dialog's search box (§5) wrote only the id, leaving a
mod checked for updates on a page nothing in the app would open. The block answers
it now, and the way to correct a wrong binding is the tracking dialog — which is
also what makes the correction reach the update check.

The key is not deleted from files that carry it: it is the offline backfill's only
input (§3), so it is read, never written, and leaves each sidecar once the block
names a mod ([`metadata-schema.md` §4.1](metadata-schema.md#41-a-key-that-is-only-read)).

---

## 3. The offline backfill

Recovers, from data already on disk, what an existing mod's origin block *would* have
said. It runs lazily during a normal folder scan, on the branch of the migration hook
reached when a sidecar is present
([`metadata-schema.md`](metadata-schema.md#the-migration-hook)).

Split across two units so the decisions are testable with no filesystem:
`OriginBackfill` (`services/origin_backfill.dart` — pure, plus one injected
`InstallDateProbe`) and `utils/install_date_proxy.dart` (the one real filesystem
walk).

Two rules govern every decision:

- **It never displaces something better** — which is narrower than "it only fills
  absence", and the difference matters. A stored `mod_id` at `exact` or `user` is
  never overruled: those came from a download, a checksum match, or the user
  confirming it, none of which came from a link. But an id at any weaker tier —
  including our own earlier backfill — **follows the url**, because that is where it
  came from, and a sidecar whose two halves disagree is one the url half is more
  likely to be right about. A `tracking: off` mod is skipped entirely — "not from
  GameBanana / it's my own" is a decision the user made, and an id worked out from a
  link that was wrong is exactly why they might have made it.
- **Re-pointing at a different mod clears what described the old one.**
  `file_id`, `version`, `version_label`, `file_name`, `file_uploaded_at` and `baseline_remote_date` mean something only relative to one mod page, so carrying them across a rebind would leave a block asserting that mod B ships file 555 of mod A.
  `archive_md5` **survives**: it is a fact about the archive we extracted, not about which remote mod we currently believe it to be, so it can still be matched against the new mod's published checksums.
- **Nothing derivable means nothing written.** No empty sidecar, no "already swept"
  marker. Re-sniffing on the next scan costs one string parse, and it keeps the
  don't-litter rule ([`metadata-schema.md`](metadata-schema.md#dont-litter-empty-sidecars))
  intact.

What it writes, and what it deliberately doesn't:

| Field | Value | Why |
|---|---|---|
| `source` | `gamebanana` | The only service the parser understands. |
| `mod_id` | from `source_url` | `/mods/<id>` and `/mods/download/<id>` only. A `/dl/<id>` link is a **file** id in a different id space and yields null. |
| `mod_id_confidence` | `inferred` | It came from a free-form text field, so it may be a wrong paste or a different mod. May badge and suggest, but caps every verdict at "possibly outdated" until it is confirmed. Reinstall still writes from it on the user's yes. |
| `installed_at` | oldest file mtime | With `installed_at_is_proxy: true`. |
| `provenance` | `imported_folder` | Genuinely unknown for a legacy mod — it may have been downloaded by an old build, imported, or hand-copied. Takes the least-privileged of the three, matching `OriginProvenance.parse`'s own fallback. Nothing gates on it — the confidences do that — so understating it costs nothing. |
| `file_id`, `version`, `version_confidence` | **not written** | Identity and version are separate unknowns. The archive is deleted after extraction, so nothing local remains to match against the per-file checksums the remote publishes. Sniffing a version out of folder names or `.ini` comments is deliberately not done: mods embed ZZMI and game versions indistinguishable from mod versions, and a wrong stored version is worse than none. |
| `ingest.sibling_group` | **not written** | Unrecoverable — see the known limit below. |

**The install-date proxy, and how much to trust it.** Folder mtime and ctime are both
bumped by an `.ini` edit, so they skew *later* than the true install and would hide
updates; the oldest contained file is the earliest defensible answer. Our own
`.zzz-mod-manager/` is excluded — it was written by us, often long after the install,
and a folder holding nothing else would otherwise report our own write time as an
install date. Import keeps each file's archive time, so a shipped shader `.bin` stays
valid ([`shader-fixes.md`](shader-fixes.md) §1), and so the proxy reads the author's
build time for any folder without an origin block, however it arrived, which can be
*years* early. That is what `installed_at_is_proxy` is for; anything comparing dates must read it.

**Cost.** Measured on a real 23-mod / 748-file library: a first scan that backfills
all 23 mods takes **30 ms** end to end, a subsequent scan **7 ms** with zero writes
(the re-read below accounts for ~3 ms of the first figure). The folder walk alone is
~10 ms for the library, ~0.45 ms per mod. Crucially it is a **one-time cost per
mod**, not per scan — once a block is written the mod no longer qualifies and is
never walked again — and it runs only *after* an id has been recovered, so an
untracked mod costs one string parse and no I/O at all. The one exception is a folder
whose write *fails* (read-only, an odd network share), which would otherwise be
re-walked on every scan forever to re-attempt a write that cannot work;
`ModMetadataRepository` remembers those for the session, deliberately not across
restarts, since a folder that becomes writable should be retried.

**The write re-reads first.** The folder walk is an `await`, and a scan runs after
every toggle and rename, so a user confirming the edit dialog can land a `save()`
inside that window. The backfill therefore re-reads the sidecar immediately before
writing and re-checks its decision against what came back, contributing only the
machine-owned key to whatever is on disk *now*. Writing back the copy read before the
walk would quietly revert the user's description and tags.

**Known limit: sibling groups can't be recovered.** One archive can install as
several mod folders, and `origin.ingest.sibling_group` is what ties them together so
an update rewrites the group rather than one member. The backfill cannot reconstruct
it — nothing on disk records that two folders came from one archive. Two mods sharing
a `mod_id` after a backfill is therefore common and expected (observed twice in a
23-mod library), and must not be read as a group.

That refusal has a price: a backfilled library
gets **no grouped updates, ever**, and updating three mods that did come from one
archive downloads it three times. The alternative — treating a shared `mod_id` as a
group — would write one mod's archive over another mod's folder, which is why the
price is the right one. See
[`applying-updates.md` §4](applying-updates.md#one-archive-several-mods-one-download).

---

## 4. The status slot and the "needs attention" filter

`services/origin_status.dart` folds an `origin` block into the single thing a library card may render.
It is a pure function, and the "needs attention" filter is built from the *same* function — Needs attention above a character's mods and Can't be checked on the All mods table ([`library-screen.md`](library-screen.md) §16) — so the badge and the filter cannot disagree about which mods are which.

| Status | When | How it looks |
|---|---|---|
| **`versionUnknown`** | `mod_id` known, `version_confidence` is `unknown` | "Which file?" in blue, actionable. We can query the file list but can't judge what comes back, and one pass through the dialog fixes it. |
| **`versionGuessed`** | `mod_id` known, the base download's version at `assumed_latest` | "Dated only" in grey. A date is on record and no file: what "Mark as current" writes. |
| **`versionGuessed`** | `mod_id` known, the base download's version at `inferred` | No badge. A file is on record, worked out by the tracking screen and accepted there, and every surface names it as it names a confirmed one. |
| **`untracked`** | no `origin` block, or no `mod_id` | "Not tracked" in grey. **Informational, never alarming** — most of a pre-origin library looks like this, and badging all of it loudly trains the user to stop seeing the badge. |
| **`none`** | version at `user` or `exact`, or `tracking: "off"` | Nothing from this function. The card shows "Local" in grey for `tracking: "off"` before it asks. |

The rule the states follow, in one line: **the badge speaks whenever tracking is less than complete, and how loudly depends on how cheaply the user can act.**
Blue is the one that asks for something; the grey states are statements of fact. Amber is kept for an update ([`library-screen.md`](library-screen.md) §6).

`versionGuessed` has a state of its own so that a mod waved through by "Mark as current" is distinguishable from one whose file the user actually picked — across a whole library, without opening every dialog in turn.
The state is not the badge, though: only its `assumed_latest` half is drawn. A file the tracking screen worked out is one the user accepted there, and whether it was guessed doesn't matter to them once they agreed to it; the state stays for what still depends on it, since an update found against a worked-out file is capped at "possibly outdated" unless the archive's checksum matched ([`update-checks.md`](update-checks.md) §3). Reinstall is offered on it as on a confirmed file ([`applying-updates.md`](applying-updates.md) §6).
Two things about it:

- **It marks the weak state, not the strong one.** Marking "properly linked" instead was considered and rejected: those marks grow to cover every card as the library is resolved and then are permanent noise, where these *shrink as the user does the work*.
- **The grey states differ by their words**, "Dated only", "Not tracked" and "Local", never by a shade of grey, which would be indistinguishable at badge size and for anyone colourblind.

Three things here are decisions rather than mechanics:

- **`tracking: "off"` asks for nothing, ever.**
  It is the user's explicit "not from GameBanana / it's my own", and the promise attached to it is permanence — it wins over everything, because an id worked out from a link that was wrong is exactly why somebody might have set it.
  The card shows it back to them as a grey "Local", the one grey badge with no press: there is nothing to settle.
- **A page that is gone has no state of its own, and nothing about it is stored.**
  GameBanana reports a private, trashed or withheld page on every request, and the update check says so in its verdict each time it asks. A softhold is the exception: its files are public, and it is checked like any other mod ([`update-checks.md`](update-checks.md#2-the-verdicts)).
  A stored mark adds nothing to that and goes stale: a privated page that comes back would keep it.
  So the card shows whatever mark the block earns, the filter counts the mod by that same state, and a page that comes back is checked as if nothing happened.
- **Only `unknown` is actionable.** `assumed_latest` is the user having already answered "I don't know which, I got it around then", and `inferred` is a file the tracking screen worked out and the user accepted. Marking either in blue would make the dialog impossible to finish.

The **filter** keeps `untracked`, `versionUnknown` and `secondIdentityUnknown` ([`library-screen.md`](library-screen.md) §6), and this is the one place it and the badge deliberately come apart:

- **Untracked mods are in**, though the badge keeps them quiet. The badge asks "how
  loudly should this card speak", the filter asks "what have I not dealt with", and
  the dialog acts on an untracked mod perfectly well. Excluding them would leave a
  legacy library with an empty filter and no way to enumerate the mods it exists to
  enumerate. (What they get no access to is *bulk* resolution — a separate rule,
  about fuzzy name matching being unsafe to rubber-stamp, see
  [§6](#6-assume-current-in-bulk).)
- **`versionGuessed` is out.** "Mark as current" turns blue mods into dated ones, and the count dropping is the entire visible proof that it worked.
  Were dated mods still counted, the number would sit unchanged while the marks merely changed colour and wording, which reads as a button that did nothing.

---

## 5. The resolve dialog

Everything the backfill cannot recover — and everything a manual import will keep
producing forever — is resolved *by the user*, through the per-mod resolve dialog
(`screens/dialogs/resolve_origin_dialog.dart`).

**It stays per-mod.** Two folders from one mod page are common (two in a measured 23-mod library), and each needs its own trip through the dialog although the identity answer is the same.
That case belongs to the bulk pass ([§7](#7-the-bulk-resolution-pass)), not to a dialog grown to handle several folders.

### The steps

The dialog is the board `TrackingModal`, titled Update tracking, with the mod, its character and a badge in the header: Not tracked, Tracked, Base unknown for a folder recorded as a patch with a page and no base named (as its library card says), or Local for a mod with tracking off.
A mod not tracked yet gets a line of introduction above the steps; a reopened one does not.
Its parts are in `resolve_origin_view.dart`, and the search box and file list are `components/resolve/`, shared with the step that names another download ([§10](#naming-what-a-patch-applies-to)).

1. **GameBanana page.** With no page, a search seeded with the folder name, which also takes a pasted link. With one, its address in a read-only field with Search instead beside it, and a Found card: the page's name, then the submitter and the page's own character when the page was picked from a search result (the record holds neither, and the folder's character is not the page's), how many current files the page publishes and when the newest of them was uploaded. A page that will not load says so, with Try again.
2. **Which file from that page is in this folder?** One pick, as radio rows, though the board draws ticks: a layer records one file, and a second file of the same page goes in through step 3 as a patch. Each row has the filename, its variant text and upload date, its size, and the hints that say why it is ranked. A file another layer records is greyed with "Already in this folder" and cannot be picked; in the step that adds a patch, the file the base records or is about to record is greyed the same way, so neither picker can name the other's file.
   "I don't know which file" is a link at the right of the step's heading, and an answer like a file: choosing it puts the list away for a dated card, and "Pick a file instead" on the card brings the list back. One answer per layer, so a picked file and the date replace each other.
3. **Patches in this folder**, optional, for a folder whose page is known: the patches on top, in the order they go on, which a drag or ↑ and ↓ changes ([§10](#the-order-of-the-patches)), and Add a patch from GameBanana ([§10](#adding-a-patch-by-hand)). Its rows show while the page loads and after it fails to load, since they and their × read only the record; with no page loaded, Save writes step 3's changes alone.
   In a folder recorded as a patch with no base named, the step holds the card that names the mod it patches ([§10](#naming-what-a-patch-applies-to)), since a patch always sits on a base, whichever was installed first. It lists the folder's one layer, the patch, without a × or a handle, since it is the folder's only layer, and Add a patch is disabled with "Name the mod this patches first": in the record the bottom layer is the base, so a layer added on top would make the stack read the patch as the base.
   With a base named, the folder is an ordinary stack: steps 1 and 2 answer for the base, and the step lists the folder's own patch first, with no × and no handle, and offers "This is just one mod after all".

Under the steps, "Download the description, images and tags from GameBanana", off by default, which fills only what the mod is missing ([`metadata-autofill.md`](metadata-autofill.md)), and "Not from GameBanana, or it's my own".
The footer's button is Start tracking for a folder with no page on record and Save for one that has; it is live when the answer differs from the record or step 3 has a change.
Start tracking also waits for step 2: a file or "I don't know which file", never a page alone, since a page with neither gives the update check nothing to compare. A reopened mod can still save a change of page alone, which clears the old page's file and date ([below](#what-it-is-allowed-to-write)).
The line beside it says "Updates uploaded after {date} are found with the rest of your library" while "I don't know which file" is the answer, and "Pick a file, or say you don't know which" while a loaded page waits for a file: on a mod not tracked yet until step 2 is answered, on a tracked one while none is on record and nothing else is staged. Otherwise it says that tracked mods are checked with the rest of the library once there is something to save or nothing left to answer, and nothing while the page loads or after it fails to.
With "This is just one mod after all" staged, steps 1 and 2 and the download card take nothing until it is taken back, since Save writes only step 3 then, and the line does not name step 2's date.
Staging it puts steps 1 and 2 back to what is on record, so the locked steps show what stays rather than a page or file Save will not write; Keep it restores nothing picked before, and the user picks again.
A page that arrives after another was picked in step 1 is ignored, here and in the step that names another download, so its files are never listed or saved under the page picked since.
With tracking off, the dialog shows only that notice and Track this mod again, and fetches nothing.

Step 1's page, step 2's file or date, step 3's patches and their order, and the install date are one write: one `writeOrigin` transform, run when Save or Start tracking is pressed, and Cancel writes nothing.
"Not from GameBanana" writes only `tracking: off`.

### What it says is already recorded

The dialog states the current answer in step 2, folded from the block by `summarizeOrigin()` (`services/origin_summary.dart`): an **on record** badge on the file row the block names, or, for a date on record, the dated card in place of the list.
Step 1 adds nothing under its Found card: the page is in its field, and which file is recorded is step 2's badge.

Rules worth knowing:

- **The recorded file is preselected, and every selection says why.** The ambiguity
  worth removing is not *that* something is selected but *what put it there*, so "on
  record" is a filled badge and a guess a dashed hint. This is also why the recorded
  row is preselected ahead of a suggestion.
- **The dated card quotes the date the update check compares against.** On record, that is the stored baseline floored at the page's creation date, as the check floors it ([`update-checks.md`](update-checks.md)); the per-mod dialog stores a clamped baseline already, and the bulk action does not. A fresh answer quotes the date it will record: the install date or the page's creation date, whichever is later, never today's date. On record the card reads "You have it since {date}" and says no file is recorded; fresh it reads "You have it as of {date}".
- **The record is read only while step 1 names its page.** After "Search instead", `mod_id` names a different mod than the block does, and the recorded file, version and baseline all belong to the previous one.
- **The file list is bounded at 230 and scrolls inside itself**, so it loses no content while what sits under it stays one click away.

### What it is allowed to write

The decisions live in `services/origin_resolution.dart`, pure and separate from the
dialog, because what is easy to get wrong is not the layout but *what each answer may
claim*.

| Answer | Writes |
|---|---|
| Confirm / pick a mod page | `mod_id` at **`user`**. Rebinding to a *different* mod clears `file_id`, `version`, `version_label`, `file_name`, `file_uploaded_at`, `baseline_remote_date` and `updates_dismissed_until`, puts `version_confidence` back to unknown and takes the new page's name (none without its record), and keeps `archive_md5` and `files`, which describe the bytes on disk. |
| Pick a file | `file_id`, `version` (`_sVersion`), `version_label` (`_sDescription`), `file_name` and `file_uploaded_at` at **`user`** — or at **`exact`** when the row was matched by a banked `archive_md5`, **or when the row picked is the one already recorded at `exact`**. A different file replaces all five (`ModDownload.withFile`), and one the picked row lacks is cleared, so the old file's variant is never shown under the new file's name. Re-picking the recorded file keeps its recorded `version` and `version_label` where the row has none: an author blanking the row's text does not change what the file was, and the label is what the update check matches a successor by once the file is deleted ([`update-checks.md`](update-checks.md) §3). |
| "I don't know which" | `version_confidence: assumed_latest` and `baseline_remote_date`. No file, no version: a `file_id`, `version`, `version_label`, `file_name` and `file_uploaded_at` on record are cleared, since the update check reads a file before a date. `archive_md5` stays, a fact about the archive, and the check does not match it on a layer answered this way ([`update-checks.md`](update-checks.md#when-only-a-date-is-known)). The date is the install date floored at the page's creation date (`OriginResolution.datedBaseline`, which the check and the dated card use too). A base named under a patch takes the page's creation date alone, the folder's install date being the patch's. |
| "Not from GameBanana / it's my own" | `tracking: "off"`. Identity is left in place, so turning it back on is an undo. |

Rules worth knowing before changing any of it:

- **Re-picking the recorded file never lowers its tier.** Confirming a file we
  downloaded ourselves is `user`-grade evidence on its own, so a plain
  `exact ? exact : user` would demote it — and dropping out of `exact` turns every
  later verdict about that mod into a hedge. Harmless while nothing preselected the
  recorded row; the moment
  the dialog does, pressing Save is enough. The rule is one-directional: re-picking a
  row recorded at `inferred` still *raises* it to `user`, which is precisely the
  confirmation that tier waits for.
- **Confirming raises `inferred` to `user`, and nothing raises anything to `exact`
  except a checksum match** (or the no-demotion rule above). An `inferred` identity
  came from a free-form text field a human typed and could be a wrong paste; the user
  looking at the mod page and saying yes is exactly what `user` means. `exact` stays
  reserved for "we downloaded it" and "its bytes matched the published md5".
- **A suggestion is never preselected.** Candidate rows are ranked with a stated
  reason — banked hash, folder-name match, newest file that already existed at
  install time — and the reason is *shown*, because a ranking with no visible reason
  is indistinguishable from a ranking with a wrong one. Only two things start out
  selected: a hash match (which is exact) and a mod that publishes exactly one file
  (where there is nothing to guess between).
- **Every published file is ranked, current and archived alike.** An old install matches a superseded file far more often than the current one.
  Both kinds arrive in the mod's `Mod/Multi` record (`fetchModRecord`), folded into one `_aFiles` and told apart by `_bIsArchived`, so `rankResolveCandidates` takes that one combined list.
- **The dialog reads the record the update check reads, not the mod page.** It is the per-mod check's request and its ten-minute cache entry, shared with the update dialog and the folder's name lookups, so opening one of them right after another costs no request; it is also a quarter of `ProfilePage`'s bytes ([`update-checks.md` §6](update-checks.md#6-where-a-result-lives-and-what-it-looks-like)).
  The full mod page is fetched only on Save with "Download the description, images and tags from GameBanana" ticked, because the description, tags, category and gallery that fill copies are not what `Mod/Multi` is asked for, and the description is most of a profile's size.
  A fetch that fails there skips the fill and still saves the answer.
- **The date candidate is the newest file that already existed**, not the nearest in
  absolute terms: a file uploaded *after* the install cannot be the installed one.
- **The "assume current" baseline is clamped to the mod's own creation date.**
  `installed_at` is frequently a proxy taken from the oldest file in the folder, and
  for a library placed on disk by hand it can read *years* early, leaving a baseline
  from before the mod existed. Two qualifications, both easy to get wrong: the clamp
  is a **sanity floor, not a false-positive filter** — every published file is at or
  after its mod's creation date (checked: 32 files across the three captured
  profiles, none earlier), so it excludes only the file uploaded at creation — and
  the **bulk action does not apply it at all** ([§6](#6-assume-current-in-bulk)).
- **`tracking: "off"` is the one decision that writes a sidecar into a folder that
  had none**, deliberately breaking the don't-litter rule
  ([`metadata-schema.md`](metadata-schema.md#dont-litter-empty-sidecars)): absence
  means "not looked at yet", which is precisely what the user is switching off.
- **A pasted `/dl/` link cannot name a mod.** The dialog accepts a pasted URL: a
  **mod page** url resolves directly and skips the search, but a `/dl/<fileid>` link
  is a *file* id in a different id space and neither GameBanana API can say which mod
  owns it (probed exhaustively — see
  [`gamebanana-api.md`](gamebanana-api.md#a-file-id-cannot-be-turned-back-into-a-mod-id)).
  So the dialog says that instead of searching for the url as though it were a mod
  name.
- **The search box is seeded with the mod's name, with underscores read as
  spaces** (`searchSeedFromName`). The name came from a folder inside an archive,
  so it routinely arrives as `Ellen_Joe_Cheongsam`, which matches nothing —
  leaving the user to retype what the app already knew. It is a **first guess,
  not a parse**: hyphens, dots and version suffixes are how mod pages are
  genuinely titled ("Ellen - Swimsuit v1.2"), and stripping them would change the
  words rather than restore them. Normalised in the panel rather than by each
  caller, so both dialogs search the same thing.

---

## 6. "Assume current" in bulk

The same "I don't know which file — I got it around then" answer, applied to many mods in one press.
`services/bulk_assume_current.dart` holds the decisions; `screens/dialogs/assume_current_dialog.dart` is the confirmation and the write loop, reached from **Mark N as current** in the All mods table's selection bar, over the ticked mods the table shows ([`library-screen.md`](library-screen.md) §9, §16).

It makes **no requests at all**, which is what makes it worth having: it turns a
legacy library from something that can never report an update into something that
can, without a mod page, a version string, or a single answer from the user.

Five rules, in the order they matter:

- **It acts only on precise handles.** A mod with no `mod_id` is excluded, and the
  confirmation says how many were excluded for that reason. Identifying one means
  fuzzy-matching a folder name against a search, and a wrong match rubber-stamped in
  bulk lets a later "update" overwrite a mod with a different mod's files. That
  decision stays one-at-a-time and user-confirmed, forever.
- **Eligibility is re-checked against the block as freshly read from disk.**
  `bulkAssumeCurrent` is the transform handed to `updateOrigin`, and it returns null
  — abandoning that one mod — for anything that is no longer `versionUnknown`.
  Without it, a mod resolved *exactly* while the batch was running would be
  **downgraded** to a guess, silently, in a pass nobody is watching per-mod.
  A decline is reported as a decline, never as a failure: `updateOrigin` answers `declined` for it,
  distinct from `folderMissing` and `writeFailed`, so the guard's own correct behaviour never surfaces as "those folders may be read-only".
  The reachable case needs no concurrency at all: press the button, then press it again before the rescan has refreshed the plan.
- **The confirmation lists every mod it would write, each with a box to untick.** The rule is that the user must have *seen* the set being rewritten, and a list in the dialog is the set itself rather than a count standing for it.
  Every eligible mod starts ticked, under "N of M"; unticking one leaves it asking "Which file?", and only the mods left ticked are written.
  The count leads the title because the answer is usually either nothing or most of the selection, and a user expecting the first who gets the second has had dozens of mods rewritten on a press.
  It also names what it is *not* touching among the ticked mods (untracked mods, mods with no derivable install date, and the folders below whose question is another layer's), so "12 mods" can't be mistaken for "all of them".
  The plan is built from **the ticked rows the table shows**, the filter and the search together, so a mod ticked and then hidden is never planned: a control that rewrites more mods than it is showing is the failure this rule exists to avoid.
- **A Base unknown folder is not eligible.** A date for one layer of a folder whose base mod nobody named leaves it asking, so it is settled by naming the base mod, from the tracking dialog's naming card ([§10](#10-a-folder-that-holds-two-downloads)).
- **Nor is a folder whose patch's file is unknown.** "Which file?" is also the badge of a folder whose base file is known and whose identified patch's file isn't (`modOriginStatus`), and the date this action writes is the base's: it would turn the known file into a date and leave the question. A folder where both are unknown is left out for the same reason.
  The planner and the write share one test, `bulkAssumeCurrentEligible`: the folder asks "Which file?" of its base alone and has a date added. Both kinds of folder above are listed under "Left as they are" as settled in the tracking screen.
- **The baseline it writes is unclamped, and that is a deferred problem, not a solved
  one.** The per-mod dialog clamps `baseline_remote_date` to the mod's own
  `_tsDateAdded`, because a proxy install date taken from file timestamps can read
  years early for a hand-copied library. That clamp needs the mod page, which this
  action deliberately does not fetch — so **the update check must clamp when it
  compares**, which is the more correct place for it anyway: the clamp is a fact
  about the mod page, not about the sidecar. The confirmation states the risk in the
  meantime.

Nothing is probed for a missing install date, unlike the per-mod dialog. Every path
that can derive one from a folder walk has already run one — the offline backfill
probes every mod it gives an identity to, the ingest paths record an observed date,
and the resolve dialog probes before it binds — so a tracked mod still missing the
field is one whose walk found no files, and re-walking would return null again. Those
mods are listed as skipped rather than dropped quietly.

Measured against a mirror of a real library (17 mods with sidecars, 10 of them eligible): **13 ms** for the whole pass including all 10 rewrites, and a re-run is a 4 ms no-op because `assumed_latest` is no longer eligible.
There is no progress UI and none is needed; the selection bar's action buttons simply disable while it runs.

---

## 7. The bulk resolution pass

The whole-library update check's **results screen is also the resolution screen**.
`services/bulk_resolution.dart` holds the decisions;
`screens/dialogs/bulk_resolution_dialog.dart` is the surface.

**It opens two ways, and the second is what makes the first bearable.** A whole-library check opens it by itself when the pass turned up something to ask; and **Pick the files one by one** and **Sort out tracking…** on the Updates page ([`library-screen.md`](library-screen.md) §17) open it on demand, from the records the last check left in session state — or by running that check first when there are none.
Built only on the first way in it would be a modal that could be seen once and never again: cancelling it, or closing it by accident, would mean waiting for the next check.
Keeping the records (`modUpdateRecordsProvider`, never persisted, exactly like the verdicts beside them) is what makes reopening free.

**Untracked mods open the screen only on demand.** A check opens it by itself only for a question row (`BulkResolutionPlan.hasWork`):
a library that keeps a few mods untracked on purpose would otherwise get a modal after every check, asking nothing.
On demand it opens for a question row *or* an untracked mod (`listsAnything`): Sort out tracking… sits on the Updates page card that lists the untracked mods, so a button that ignored them would lead nowhere from the mods it is shown with.
The untracked list needs no mod page, so the plan is built with no records in hand too, and a library with nothing tracked opens straight onto that list with no check at all.
When a button runs a check first, an untracked mod is still enough to open the screen afterwards, so it never ends in a notification that leaves those mods out of reach.
With no records in hand nothing was looked up, so the screen opened on demand reports nothing as unreached.

**Both ways in must say the same thing**, the check opening it by itself and either button opening it on demand.
The update count is read library-wide (`libraryUpdateCountProvider`) rather than from whatever opened the screen: the check's own tally is library-wide while the Updates chip counts the character on screen, so one sentence in one dialog would otherwise mean "in your library" or "for this character" depending on where the user was standing.
The "couldn't be checked" line is real both ways, since a zero on either drops the accounting the whole screen is careful about.
Its two numbers come from different fields on purpose.
Opened on demand, it quotes `BulkResolutionPlan.unreachable`: every tracked mod with no record in hand, and every page the record reports gone.
Opened by the check, it quotes the folders the pass failed to reach together with `BulkResolutionPlan.goneIds`, as a union of folder ids so a folder counted by both is counted once.
The pass itself counts a gone page as answered rather than failed, and without `goneIds` such a mod would appear nowhere on the screen.

**There is deliberately no separate migration screen.**
The check already fetches every tracked mod's record in one or two requests ([`update-checks.md` §5](update-checks.md#5-checking-the-whole-library)), and that response carries exactly what resolution needs: the mod's name and its whole file list — current *and* archived, which `Mod/Multi` folds into one key.
So this costs no request at all, and there is no screen left behind to go stale the day the last legacy mod is resolved.

### What each row may be asked

One row per mod, and a row can carry more than one question — a legacy mod
backfilled from a pasted url has both an unconfirmed identity and no version, and
both answers land in a **single** `updateOrigin` call so it cannot half-write itself.

**Rows are grouped by the question they lead with, under a heading that says what the group is for and why it matters** — the `DialogSection` shape of `components/dialog_section.dart`.
Ungrouped, a row asking *is this the right mod?* looks identical to one asking *which file?*, and nothing says what the screen is for.

The grouping is by **leading** question rather than by question, and a mod appears once.
A section per question with mods appearing in two of them reads better on paper and is worse in practice: on a legacy library nearly every row asks both, so every name would be listed twice.
Order is identity → file: a row that asks about its identity is filed there whatever else it asks.

| Question | When | What ticking it writes |
|---|---|---|
| Confirm the identity | `mod_id_confidence` is weaker than `user` | `mod_id_confidence: user` |
| Record the file | `version_confidence` is `unknown` and the page publishes files | `file_id`, `version`, `version_label`, `file_name`, `file_uploaded_at`, at the tier below |

A mod whose record says the page is **gone (private, trashed, or withheld by more than a softhold) gets no row**, and nothing is asked: its file list is empty, and an identity confirmed against it would be confirmed against a blank.
It is counted on the "couldn't be checked" line, and not in `settled`, whose line tells the user the mod is already sorted out.
Nothing is written about it either, so the next check reads the page afresh and a page that comes back is resolved like any other.

A mod with **no `mod_id` gets no question row**, and nothing Apply does reaches it.
This is the same rule the bulk "assume current" action follows and it is the oldest one here: identifying an untracked mod means fuzzy-matching a folder name (`Ellen final FIXED v2`, `bikini`, `mod`) against a search,
and a wrong match rubber-stamped in bulk would later let an "update" overwrite a mod with an unrelated mod's files.
That decision stays one-at-a-time and user-confirmed, in the per-mod dialog, forever.

**Untracked mods are listed instead, folded under their count.** The count is a header that expands into the mods, sorted by name ignoring case, each with a *Resolve…* button.
The button opens the per-mod resolve dialog ([§5](#5-the-resolve-dialog)) on top of this screen, and that is all this screen does for them:

- **One at a time, chosen by the user.** Nothing opens by itself when the dialog closes — no chaining, no "save and next" — and there is no "resolve all" or select-all.
  A queue that walks from one mod to the next turns a run of individual confirmations back into a bulk pass with extra clicks; the user picks which mods to identify, in any order, and stops whenever they like.
- **Saved now, not on Apply.** The per-mod dialog writes as it closes, exactly as it does from the library card.
  So a resolved row is already on disk: Apply does not touch it and its "Save N mods" count does not include it, closing the screen without Apply keeps it, and the screen tells its caller something was written so the library rescans.
  The row says it is saved now, so it cannot be read as waiting for Apply, and once anything is saved the screen's Cancel reads *Close*, since leaving undoes nothing.
  With no question rows at all there is nothing for Apply to save, so the Save button and the intro about ticked boxes are left out.
- **A resolved row stays in the list, and is not checked on the spot.** It shows a done mark, the name of the mod page it was bound to, and "check again to see its updates".
  The name comes from the record the dialog already fetched to offer its file list, so the row costs no request.
  The check had no `mod_id` to look this mod up with, so the screen holds no verdict for it, and no mod resolved on this screen is checked again by itself:
  a user who picks an older file knows it is out of date, and pressing *Check for updates* again gives the answer an automatic re-check would, so one adds nothing.
  Re-folding the records in hand would also skip the release feeds the check fetches only for mods that flagged, so it could show the variant-shaped false positive the check exists to remove.
  The next check covers it.
- **"Not from GameBanana" settles a row too.** It shows a done mark and "Marked as not from GameBanana — saved now", with no page name, since there is none.
  A cancelled dialog, or any other answer, leaves the row as it was.
- **Naming what a patch applies to settles a row too.** The dialog answers with the base's page, which is what the folder is from then on, and the row names it.
- **Each Resolve opens on the mod as saved now.** The screen's own copy of each mod is from when it opened, and a save that does not settle the row, or a change from elsewhere, leaves that copy out of date.
  So every press reads the mod's origin block from disk first (`readModOrigin`) and opens the dialog on that, never on the copy.
- **A settled row has no button.** Its question is answered, and a page bound after "not from GameBanana" would leave the folder marked as the user's own while the row says to check again.
  The button is also disabled while a dialog is open, so a double click opens one.

### Nothing ticked is written until Apply

This covers every tick on the screen. The untracked list is not a bulk write and is not covered: each of its mods goes through the per-mod dialog, which saves as it closes.

Writing the safe inferences immediately and offering an undo afterwards was
considered and loses on two counts. The control that gets the user here says
*check for updates* and nothing about rewriting sidecars; and the placement rule
this codebase already follows
([§6](#6-assume-current-in-bulk)) is that a bulk rewrite acts only on a set the user
has seen. A pre-ticked row costs one glance and one press, where an undo costs
noticing a summary nobody asked for.

**Identity starts unticked; everything else starts ticked**, and the asymmetry is the point.
A file the pass inferred is a statement the app is making and can defend from the response in hand.
An identity is the one thing only the user can settle — `mod_id` came from a free-form url somebody pasted — so pre-ticking it would turn the glance test into a rubber stamp.
A *confirm all* shortcut sits at the head of that section for a user who has read it, and the intro at the top of the screen states the asymmetry rather than leaving it to be inferred from which boxes happen to be ticked.

**Apply clears the stored update verdict of each mod it writes, unless that verdict found an update.** A declined or failed write keeps its verdict.
The update dialog skips its check while a verdict is stored, so a mod whose file was just recorded would otherwise show an answer about the block as it was, such as "no installed version on record". Cleared, its dialog checks for real when opened. Apply itself fetches nothing.
A verdict that found an update is kept, dismissed or not, because this screen never rebinds a folder to another mod page: it confirms an identity or records a file.
So that verdict is still about the right page and at worst understates its confidence, while clearing it would drop a real badge from the card, the update count and the updates-only filter. The verdict a write makes wrong is "version unknown", which never reports an update.
The per-mod resolve dialog can rebind a folder, so a save there clears the verdict whatever it says.

### What the pass may answer by itself

Only two things arrive pre-ticked, and the difference between them is the confidence
model in miniature:

- a **banked `archive_md5`** matching a published checksum, recorded at `exact` — a
  matching key, never an integrity claim; and
- the mod publishing **exactly one file, uploaded at or before the install**,
  recorded at **`inferred`**.

`inferred` rather than `user` because the user consented to a plan; they did not look at a file list and recognise their download.
It caps every verdict it produces at "possibly outdated", which is what makes offering it safe. Reinstall is offered on it like on a confirmed file, since a wrong one is undone from the snapshot taken first ([`applying-updates.md`](applying-updates.md) §6).
Once the user applies the plan, the card and every other surface name the file as theirs, with no badge of its own ([`library-screen.md`](library-screen.md) §6).

The install-date test on the single-file case is easy to drop and is load-bearing: a
mod whose only file was published *after* the install is one whose original file has
been deleted outright, so the single thing on the page is provably **not** what the
user has. Recording it would invent a version and then report the mod as up to date.

A **folder-name match is not** in that list. It is a suggestion, it appears in the
picker with its reason attached, and a suggestion may never be what a pre-ticked box
writes — the same rule the per-mod dialog holds
([§5](#what-it-is-allowed-to-write)). Anything else ambiguous gets an inline picker
with nothing chosen; choosing from it is the user saying so, so *that* writes `user`.

### What confirms an identity, and what must not

The tick does. So does a file recorded at `user` or `exact`: picking a row off this
mod's own file list is a stronger statement that it is your mod than ticking a box
beside its name, and a banked checksum matching a file the page publishes is proof
rather than testimony.

**A file at `inferred` does not**, and the trap is worth stating plainly. The pass pre-ticks its own single-file inference, so letting a file answer raise identity would mean pressing Save on a row whose *"yes, this is the right mod page"* was deliberately left unticked still lifting `mod_id_confidence` to `user`,
laundering a guess parsed out of a pasted url into the tier whose verdicts are not capped, on the one screen where the user has visibly declined to confirm it. It is the "never-confirmed ≠ safe" rule ([§1](#1-two-axes-confidence-and-provenance)) inverted.
Both axes stay guesses instead, which caps that mod's verdict at *possibly outdated*: honest, and exactly what two separate confidences are for.
What stays a guess is how sure a verdict may sound, not whether the folder may be written: Reinstall is still offered on such a mod, since a page parsed from the user's own source link is their registration, and the write waits for their yes behind a snapshot ([`applying-updates.md`](applying-updates.md) §6).

A row with **nothing ticked writes nothing**: it is not in the map the dialog hands
over, and the transform declines it even if it were.

### Two things it re-checks, and one it does not

Every answer is applied to the block **as freshly read from disk**, and each
precondition is re-tested there rather than trusted from the plan — the plan is
exactly what has gone stale in the case that matters. An inference abandons itself
against a version that is no longer `unknown`, so a mod resolved exactly while the
screen was open cannot be downgraded to a guess. A folder rebound to a different mod
meanwhile abandons the whole row. But a **declined file does not abandon a confirmed
identity**: they are independent answers about the same mod, and the version being
settled elsewhere is no reason to throw away the user's "yes, that's the mod".

A declined write is reported as a decline, never as a failure,
for the same reason as in [§6](#6-assume-current-in-bulk).

### The comparison is name to name

The plan asked for a thumbnail beside each remote name. There isn't one, and the
reason is not cost: **`Mod/Multi` cannot supply the content-filter hint** —
`_sInitialVisibility` is rejected there as an unknown property
([`gamebanana-api.md`](gamebanana-api.md#bulk--modmulti)) — and the one available
proxy is unreliable. apiv13 publishes a server-pixelated `_sFileNNNSfw` copy only for
`warn`/`hide` mods, so its presence looks like a rating flag; measured across a real
57-mod library it is absent on a mod whose profile reports `hide` (`541825`).
Rendering an unblurred adult cover in the library tab to make a name comparison
prettier is not a trade worth making, and the realistic failure this pass catches — a
wrong paste — is one where the two names disagree completely. Every row links to the
mod page for anyone who wants to look.

### Cost, measured on a real library

57 mods against the live `Mod/Multi` response for their 56 distinct ids, one request
of 111 KB:

- **As the library actually stands** (every mod resolved to `user` or `exact`): the
  planner produces **0 rows** in 0.4 ms, so the screen never opens and the check
  reports through its summary notification as before.
- **The same library reduced to the shape a legacy one has** (identity `inferred`
  from a url, no version, real proxied install dates): **57 rows** in 2.8 ms, of
  which **24 arrive with their file already worked out** and 33 need a pick. 127
  candidate files ranked in total.

So the expensive part of resolving a library is the human, and the pass removes about
two fifths of it for nothing.

---

## 8. The write path

`ModMetadataRepository.updateOrigin(modName, update)` **amends** the block, where
`recordOrigin` replaces it — so the archive hash, the ingest shape and the provenance
survive a decision that was only about identity and version.

`update` receives the block **freshly read from disk**, not the one the dialog was
opened with. That is not defensive habit: this dialog fetches a mod page and then
waits for a human, and a scan is kicked off after every toggle and rename, so the
sidecar genuinely can be rewritten inside that window — the same hazard the backfill
re-reads for. Returning **null from `update` abandons the write**, which is how a
decision that no longer makes sense against what came back (the folder was rebound to
a different mod meanwhile) declines to clobber it rather than attaching a `file_id`
to somebody else's mod.

It answers an `OriginWriteResult` (`services/origin_write.dart`): `written`, `declined`, `folderMissing` or `writeFailed`.
Every surface that writes an origin block takes the same `OriginWriter` seam, so a test can hand it a closure instead of a library.
The per-mod dialog words each answer differently, since "your tracking changed while this dialog was open" and "the folder may be read-only" call for different actions,
and the bulk surfaces count a decline apart from a failure.

The tracking screen's step that names what a patch applies to (or takes that answer back) is asked about the folder's layers as the dialog opened, and declines when the sidecar's layers, by page and file, are not those: a layer added meanwhile, such as a queued patch install, would otherwise be duplicated, or replaced where the base was meant to go under it.

A failed write is reported, not swallowed: nothing re-attempts it, and the scan-time
backfill is no substitute — it only ever recovers identity from a `source_url`, at a
weaker confidence than anything decided here.

---

## 9. Reading it back: the installed-mods index

`services/installed_mods_index.dart` is the read model built on top of all of the
above: given an already-scanned `List<ModInfo>`, it answers "is this remote mod /
file already in the library?". Pure — no filesystem, no network — so the questions
are unit-tested rather than clicked (`test/installed_mods_index_test.dart`).

It indexes three keys because they answer three different questions, and the
distinction is the locked decision about what may be claimed where:

| Key | Question | Where it surfaces |
|---|---|---|
| `origin.mod_id` | "this mod is in your library", possibly as a different file | badge on the marketplace card, notice on the detail view |
| `origin.file_id` | "this exact file is what you installed" | per-row marker in the file list |
| `origin.archive_md5` | "the archive you installed was byte-identical to this published file" | per-row marker, and the duplicate-import gate |

Three properties are load-bearing rather than incidental:

- **Every lookup returns *all* matching folders.** One GameBanana page becoming two
  mod folders is common, not an edge case — two occurrences in a real 23-mod library.
  Returning the first would under-report the library. A shared `mod_id` must not be
  read as a sibling *group* either (see
  [the backfill's known limit](#3-the-offline-backfill)).
- **`tracking: "off"` is excluded from the identity keys but not from the hash key.**
  That setting is the user saying "not from GameBanana / it's my own", and an id
  worked out from a link that was wrong is exactly why they might have said it — so a
  leftover mod id must not badge somebody else's mod page. A hash is a fact about
  bytes on disk rather than a claim about which remote mod they are, so local dedup
  keeps working for a mod declared local.
- **A file-id match and a hash match stay distinguishable.** The first is a record of
  what we installed; the second says only that the bytes matched. They are worded
  differently in the UI for the reason `archive_md5` carries its own warning in
  [`metadata-schema.md`](metadata-schema.md#the-origin-block): a match is a matching
  key and never verification.

**What this can actually answer today, measured rather than assumed.** In a real
23-mod library, all 23 mods carry a `mod_id` (recovered offline from `source_url`)
and **none** carries a `file_id` or an `archive_md5` — the archive is deleted after
extraction, so nothing local survives to match a published checksum. So the mod-level
answer works for a legacy library from the first launch, while the file-level ones
are inert until mods are installed by a build that records them, or until the resolve
flow fills them in. Nothing may be built on file-level knowledge being present.
(Checked against the live API: those backfilled ids resolve to real mods whose names
match the local folders, and each publishes 3–4 files — which is the ambiguity the
file-level marker exists for.)

**Every layer of a folder's stack is indexed**, not only its bottom — see
[§10](#10-a-folder-that-holds-two-downloads). A patched folder really does hold
both mods' files, and before that the mod which was not the folder's headline
showed no badge on its own page at all.

---

## 10. A folder that holds two downloads

A mod folder is frequently two downloads: a *patch* plus the mod it patches. It is
recorded as a **stack**, `origin.downloads`, written bottom-up — index 0 is what
the folder is and everything above it is written over what is below.

That is the whole model, and everything in this section follows from it: position
is the role, so there is nothing to derive and nothing that can disagree.

**The stack has no height limit.** One layer is the common case, two is a mod and a patch, three is a mod and two patches (`ModOrigin.patches` is everything above index 0), and nothing refuses another.
**What a folder never holds is two independent mods.** They would share one on/off state, one snapshot and one set of `.ini` files, so turning on, updating or rolling back either acts on both,
and two downloads that do not overwrite each other have no order to be layers in.

### What the stack replaced

The block used to keep **one** download in `origin`'s own fields and the rest in
`origin.companions`, each with a role *relative* to the primary. **Which download
landed where was install order.** Patch a mod and the mod was primary; install the
patch first and name the mod afterwards and the patch was. The two folders were
byte-for-byte identical and the two records were mirror images.

So every reader paid to undo it — an absolute-role enum, a per-entry wrapper, a
two-signal derivation, a partition, a second summariser, a discarded verdict
recovered through a `folderOwn` field, and a five-branch write router — and one
operation could not be expressed at all. "Take this patch out" is removing the top
layer, and both orderings put the patch on top *physically*; only the record
disagreed, so for one of them the button had nowhere to point.

In the stack the same folder is the same list either way round. What is left of
that compensation layer is one function: `derivedPatchFiles`, which keeps the flat
`ingest.patch_files` in step for builds that read it
([`metadata-schema.md`](metadata-schema.md)).

Reading a sidecar written in the flat shape still works — `migrateFlatBlock` reads
it as `[base companions…, own, patch companions…]`, the ordering the old code
already derived — and the next save emits a stack. No version bump: that shape
never shipped.

### What a layer is

`ModDownload` (`models/mod_download.dart`) is **which remote file this layer is,
how sure we are, and which files it laid down**. Every layer carries the same
fields, because there is no privileged one.

What stays **outside** the list, on `ModOrigin` itself, is what a folder has
exactly one of: the service, how it got here, when it was installed, the archive
layout to replay, and whether the user wants it watched at all. A per-layer mute
would be a second switch on one card, and the installed-mods index depends on
there being exactly one.

**`mod_id` is nullable on every layer, including a patch.** A patch written in
from a local archive has no page — but the install still knows exactly which files
it laid down, so the layer is worth recording: it comes back from the snapshot when
the base updates and it can be taken back out. What it cannot do is be checked for updates,
and that follows from the null rather than needing to be said anywhere else. The
old shape *required* an identity and therefore recorded nothing at all for such a
patch.

### Two layers of one page

A patch whose file comes from its base's own page is a patch like any other.
About one in twelve of the 150 most-downloaded ZZZ character pages carries one, usually a lone `.ini` fix or a texture overwrite.

**A layer is named by its page and its place** (`DownloadKey` in `models/mod_download.dart`: the mod id plus the `DownloadRole`), and by its `uid`.
A page can be the base and a patch at once, and it can be two patches too: one page often carries several different patches, and nothing tells a newer version of one from another, so each install from that page goes on top as a layer of its own.
Dismissals and verdicts find their layer by the key (`ModOrigin.downloadOf`, `withDownload`, `withDismissal`); a mod id alone would reach both the base and a patch. The writes that add or take out a layer name it by its `uid` instead: Take out, and Undo of a patch an update run added.

**Two patches of one page share a key, so anything keyed by it fails closed.** The check folds both layers' findings under the one key, and nothing says which layer a newer file is for, so writing it into either could put one patch's new version over the other's files. While both are in the folder (`ModOrigin.namesTwoLayers`):

- **An update of either is refused.** The write route refuses it (`UpdateWriteRoute.twoPatchesOfPage`), so the update window shows no Update for those patches and says instead "Two patches from this page are in this mod, so Zenith can't tell which one to update. Take one out to update it.", Update N leaves the mod out, and a run that reaches it ends with the same line. The applier refuses too, against the record it reads at the write, so a second patch put in after the press stops the write rather than being guessed at.
- **Ignore and Stop ignoring write both layers**, since the verdict is the key's.
- **Take out acts on the layer itself**, by uid, and the update window offers it per layer.
- What only reads by the key stays as it is: the update window shows the one folded verdict under both patches, and History shows it on both rows. That is a label, never a write.

No real mod has been seen to need two patches of one page in one folder, so keying every update path by uid instead is not built; taking one of the two out is the way to update the other.
An update leaves a layer where it is, so the key survives a newer file.
It changes only when a base is named under a patch or the bottom layer is removed, and both of those writes drop the folder's verdict.

- **Read:** a layer with no `uid` that records the same page and file as one below it is dropped, the lower kept. A layer with a `uid` is kept whatever it records, so the same file installed twice reads back as the two layers the install wrote, and no other layer is ever dropped for sharing a page.
- **Putting a patch in** adds it on top (`withLayerOnTop`), beside any patch from the same page, which keeps its place, its files and its copies. The base's own file is refused.
- **Update checks:** the page is fetched once and each layer compares its own file ([`update-checks.md`](update-checks.md) §2). Two kinds of file are dropped from a layer's candidates. One is a file another layer of the folder records, because it is installed. The other is a file carrying another same-page layer's variant label and not this layer's, because the author named it that layer's. Any other newer file is listed under both layers, which is the safe direction. The fold is unchanged.
- **Ignore** is written on the layer the key names. The date stays on that layer's own entry, so nothing on disk changes shape. An Ignore on the whole folder (the Updates page's row) also dates every other layer of the page whose finding lists the same files, since otherwise that layer wins the fold with the file just ignored ([`update-checks.md`](update-checks.md) §4). The update dialog's and History's Ignore act on the layers the key names: one, or both of two patches of one page.
- **Refused:** only a file the folder already holds, never a page. That row in the tracking screen's file pickers, the patch prompt and the Updates page's Which file? list is greyed, with "Already in this folder" under it or beside it, and it is never suggested or preselected. The writes refuse it too: `OriginResolution.pickFile` and `inferFile` write nothing when a patch on the base records that file, so no path records it on the base as well.
- **Shown:** both rows carry the same page name, so each names its file: the filename, with its variant text in grey beneath ([`update-checks.md`](update-checks.md) §7), never a tag. Where there is room for one line (a menu, a notification, the Take out confirmation), it reads "<page> · <file>".

Three cases are settled by the same rule rather than by a case of their own.
A newer unlabelled file on the shared page shows under both layers. The Updates page's Ignore covers every same-page layer that lists the same files, while the update dialog's and History's Ignore act on the layers the key names ([`update-checks.md`](update-checks.md) §4).
Two different fix files from one page in one folder: the second goes on top of the first as a layer of its own, the first keeps its files and its copies, and neither can be updated while both are there.
No file name is saved on the layer: the Base or Patch badge, the saved variant text and a fetched page are enough to tell the two apart.

### It lives inside `origin`, and that is what keeps it additive

`downloads` is a key **inside** the `origin` object rather than a restructuring of
it. Making `origin` an array instead would have an older build's `fromJson` return
null and silently untrack the mod; as a key it round-trips through
`ModMetadata.extra`, `ModInfo.origin` is unchanged, no schema bump is required, and
the rescan guard rides the value equality `ModOrigin` already has
([`metadata-schema.md`](metadata-schema.md#modinfoorigin-is-read-only-and-why-that-was-allowed)).

Equality over the list is **order-dependent**, unlike the set it replaced: order
is meaning now, so two layers swapped is a different folder and a rescan has to
say so.

### Parse rules

The sidecar's load-bearing rules apply, with consequences specific to an ordered
list:

- **An entry that knows nothing is still kept**, and this is the one rule that
  would be wrong in the old shape. A companion with no identity was worthless,
  because a companion *was* an identity. A layer with no identity and no file list
  still carries its **position** — "there is a download here and we know nothing
  about it" — and dropping it would renumber everything above it, turning a patch
  into the thing it was written over. Only an entry that is not an object at all
  is dropped.
- **A role that disagrees with its index loses to the index**, and the
  disagreement is logged. An unrecognised role loses the same way.
- **One bad entry costs only itself.** The rest of the list and the folder's own
  facts survive it.
- **A layer with no `uid` that records the same page and file as one below it is dropped** ([above](#two-layers-of-one-page)).
  The lower layer is kept: it is the one whose files the upper would have overwritten. A layer with a `uid` is one the app wrote and always stays. A base and a patch of one page are two layers, and so are two patches of one page; all of them stay.
- **No nesting.** A layer carries no stack of its own.
- Absent from the json when empty, which is every sidecar that records only how
  the folder got here.

### Where it is shown

**Four surfaces, one set of rules.** The tracking dialog's step 3 lists the patches on top ([§5](#the-steps)), with their names from `screens/components/folder_downloads_summary.dart`, and the update dialog gives each download a full report of its own, as said further down.
The Library's details panel and the Overview of the mod's page draw it as the canvas does, as "Made of N mods" (`ModMadeOf` in `mod_detail_parts.dart`, [`library-screen.md`](library-screen.md) §12): a Base or Patch badge, the name, and the file, author and upload date once the session holds the page.
The History tab of the mod's page lists the patches on top with what each changed and a Take out ([`library-screen.md`](library-screen.md) §15).
Everything below holds for all four.

**It renders the stack in the order the stack is in**, and there is nothing else to
it: position is the role, so no surface works out which entry is the patch or
reorders them, and the same pair of mods reads the same for two users who
installed them in a different sequence.

Bottom-first is the order the files themselves go on disk
([`applying-updates.md` §6](applying-updates.md#6-the-order-and-why-it-is-the-safety-argument)),
so the list needs no sorting — which also disposes of a hazard: `List.sort` is not
stable in Dart, and peers that reshuffled on a rewrite would make a sidecar edit
look like a change to the folder.

**Absent entirely for a folder with one download.** A one-row list is a heading plus a
restatement of the mod already on screen; and saying "nothing else here" would be a
claim about a scan this never performs.

**Each layer saves its page's title as `name`**, a display copy written by whatever fetches the page:
- the install, from the page it installs and from the base the patch prompt fetched;
- the tracking dialog, when it binds a mod;
- every update check: a whole-library one for every layer its pages name, before its results screen opens, and the update dialog's own check for the mod it is about (`rememberDownloadNames`, `services/download_names.dart`).

A write happens only when the title differs, so a check with nothing new touches no file. A name saved by a check never puts back an older copy of an edit the user saved at the same moment, because every sidecar read-then-write queues per folder ([`metadata-schema.md`](metadata-schema.md#one-read-then-write-per-folder-at-a-time)).

**It is never an answer to which mod a layer is**: `mod_id` is, and nothing reads `name` to match, rank or bind, which is why a second copy of the remote's name is safe to keep.
Without it a folder could be named only while a check's pages are in memory, so after a restart a patch installed as its own folder would list its base by the patch's archive name and its patch by an id.
A renamed page is picked up by the next check that reaches it, and until then the old title shows.

So each surface takes the best name it has, through one helper, `downloadName` (`screens/components/folder_downloads_summary.dart`):
1. a page in hand this session;
2. the saved `name`;
3. the id, "GameBanana mod #564819";
4. and only for a bottom layer with no id at all, the folder name; a patch with no id reads "Patch from a local file".

**The folder name is last because it is a fact about the folder, not about its base.** A patch installed as its own folder, with the mod it patches fetched in, names the folder after the patch's archive, so the folder name would put the patch's name on the base.

| Surface | Where a page comes from |
|---|---|
| Update dialog *(section headers, not this section)* | The records its own check fetched, which it also keeps for the session. Failing that, a layer with no saved name and no page in hand is looked up, **but only when the check did not run**: every reopen and every arrival from a card badge, since `initState` skips the check once a verdict is on record. Withheld once the check has run: a name missing then means that download's request failed, and asking again is a second failure per download on an offline check. |
| Tracking dialog, step 3 | The session's pages, else one small `Mod/Multi` request per patch page: it is already talking to GameBanana, and this is not a request it would otherwise make. A failed one leaves the saved name. |
| Details panel | The session's pages (`knownModPagesProvider`: a check's records and the pages an install or a dialog fetched). **It never fetches**: selecting a mod should not spend a request the user did not ask for. |

Every row with a page links to it, because an id is not something a person can act on: a ↗ button in the update dialog, the name itself in the details panel and in the tracking dialog's step 3.

No surface explains *why* one folder holds two: the canvas's "base first, patches on top" and the Base and Patch badges say it.

**The file line appears only when it carries something.** Not
`describeRecordedFile`, which the resolve surfaces use and which always produces a
line: three of its six phrasings are how-we-know with no *what* — "the file you
chose", "the file you downloaded", "byte-identical to the archive you installed" —
and a download carrying a `file_id` and no version string is the common case, since
`_sVersion` is routinely null. On a row whose job is naming a download, that renders
as filler.

One of them used to be **wrong for the other download**, and one summariser over
one type is what removed the wart. The old `summarizeCompanion` folded `exact` to
*chosen* on the grounds that a companion is a download the app did not perform —
true of a user-named base, false of a patch the install prompt wrote at `exact`
precisely *because* the app fetched those bytes. So the line credited the user with
a choice they never made. `summarizeDownload` takes one layer and reads that
layer's own archive hash as the better witness where it has one. What survives is
the version when there is one, and the caveat when the record is short of a file.

**The update dialog does not use this section.** It renders a *full report* per
download instead — verdict, before-and-after box, file list, notes, and its own
actions — because a check is about the mods in a folder and a summary row answers a
different question for the second mod than the first one got. It shares the role
derivation above and the same patch marker, so the two screens agree about what each
download is; see
[`update-checks.md`](update-checks.md#the-dialog). The section here is for the two
surfaces where the folder's contents are *context* rather than the subject.

**What a row offers follows from what can be done to that layer**, not from anything visible in it.
In the tracking dialog's step 3, a patch with no list of its files has a × that takes it off the record ([below](#adding-a-patch-by-hand)), and a patch whose files Zenith knows has none, with a note that says where it can be taken out, if anywhere ([below](#taking-a-patch-out)).
A patch-shaped folder with nothing named under it gets step 3's naming card ([below](#naming-what-a-patch-applies-to)), and step 3 lists its one layer as its patch, without a ×. Once a base is named, steps 1 and 2 change the base, and step 3 lists the folder's own patch without a ×, with "This is just one mod after all" to take the base back off.
The details panel offers nothing, its summary being a read-only answer to "what is this".

### Naming what a patch applies to

Only the user can. They assembled the folder by hand, possibly from a source the app
never saw, so there is nothing to infer from and no bulk pass can propose it — folder
names match one mod at most.

The route is a **pushed step** off the tracking dialog (`screens/dialogs/companion_resolve_dialog.dart`, placed `underneath`), reached from step 3's card "Name the mod it patches" in a folder recorded as patch-shaped with nothing underneath.
It is pushed rather than inline because a second search and file list inline would push the dialog's escape hatches away from the bottom ([§5](#5-the-resolve-dialog)).
Its write happens when that step closes rather than at Save: it is a decision about a different mod, and making the user press Save afterwards invites them to close the dialog believing they already had.
It writes in the same transform what steps 1 and 2 hold for the folder's own layer, bound to that layer before the base is inserted under it, so nothing answered there is dropped when the dialog closes: the page step 1 names, and the file or "I don't know which file". It does not run the page fill the download card asks for, which is about the page step 1 names.
So the card waits for step 2 by the rule Start tracking follows for a mod not tracked yet: while the folder's own layer has no file or date on record for the page step 1 names, it is disabled until a file or "I don't know which file" is chosen, with "Pick a file, or say you don't know which, first." under it. A page alone is not enough, and while the page loads or after it failed to, step 2 cannot be answered, so the card waits then too. This also keeps a file preselected while the naming step is open from being written without the user having seen it picked. A layer already answered on record for that page keeps the card live.
It answers its caller with the base's page, so the bulk resolution pass counts the folder's row as settled ([§7](#7-the-bulk-resolution-pass)).

Once a base is named, the card is gone and steps 1 and 2 are where the base changes: they answer for the bottom layer, through `bind`. The same page keeps everything on the layer and only raises its confidence; another page keeps the layer's `files` and `archive_md5` and clears its file, version, date, dismissal and name ([§5](#what-it-is-allowed-to-write)).
Step 2 ranks the base's files with no folder name and no install date, since both are the patch's, and its "I don't know which file" records the page's own creation date.
"This is just one mod after all" is a quiet button in step 3, staged like a × and written by Save; staged, it says that saving takes the base off the record, with Keep it beside it.

Both steps share `IdentitySearchPanel` and `FileChoicePanel`
(`screens/components/resolve/`), so "on record" and "our best guess" cannot come to
mean different things on the two screens.

What it may write is narrower than the identity step:

| Answer | Writes |
|---|---|
| Pick a mod page | A layer **inserted at index 0**, `mod_id` at **`user`**. Never `exact` — we did not download these bytes. What was the only layer becomes the patch above it, with no role field to rewrite. |
| Pick a file | `file_id`, `version`, `version_label`, `file_name`, `file_uploaded_at` at `user` on that layer. A banked-hash row's `exact` is discarded: the hash is a fact about the archive the layer *above* came from. |
| "I don't know which" | `assumed_latest` plus the other mod's **own creation date** as the baseline. The folder's install date belongs to the download we performed. |
| "This is just one mod after all" (step 3) | Removes the bottom layer and clears `patch_shaped`, and `ingest.patch_files` unless a patch left lists its own files to derive it from: the list named the folder's own files as the patch, and the next update would set them aside and write the old copies back. What is left is one download that patches nothing, which is an ordinary mod. A wrong answer has to be undoable, or naming one is a trap. Steps 1 and 2 are about the base that comes off, so Save writes only step 3 with it. |

**A mod page is never refused as the base**, the patch's own included: a base and a patch of one page are two layers ([above](#two-layers-of-one-page)).
**A file the folder already holds is**: its row in the file picker is greyed, with "Already in this folder" under it.
Written, it would record one download twice, and a read keeps only the lower of the two (`ModOrigin._stack`).

Changing the identity clears whatever was answered about the previous one, and the
baseline is read from the record **when the answer is written** rather than held
from when the tile was tapped. A held date outlives the mod it describes: recorded
against a mod created earlier it sits in that mod's future, and a baseline later
than its subject hides every file published before it — silently, which is the one
direction this feature cannot afford.

`role` is never asked, and there is nothing to ask: the answer goes **underneath**,
so its role follows from the position. Reached from a patch-shaped folder, what the
user is naming is the mod their patch applies to; asking them to classify their own
folder would be a quiz whose answer the app already has.

**This step runs in one direction only, and that is why it is not the flow for a
patch written into a folder.** Every string in it reads *"this mod holds a patch"* →
*"name the mod it patches"*, and the search-plus-file-picker shape exists because a
download nobody recorded has to be identified from scratch. A patch the install
prompt wrote — with both axes already `exact` — needs none of that: the app
performed the download and knows exactly which file it was. Offering the search
would let an exact record be re-aimed
at a mod page its bytes never came from.

### Adding a patch by hand

A patch copied into a folder from another GameBanana page, by the user and not through an install, is recorded from the tracking dialog's step 3 so its updates are found too.
Add a patch from GameBanana opens the same pushed step placed `onTop`, titled Add a patch, with no "one mod after all" answer since there is nothing on top to undo.
**It only records.** Nothing is downloaded and no file in the folder moves; the step says so under its list.

What an added layer may hold:

- **`user`, never `exact`**, for the page and the file, or `assumed_latest` with the page's own creation date for "I don't know which file". No `archive_md5`, and an empty file list, since the app did not write those files.
- **A file or "I don't know which file", answered before Add is live.** A page with neither reads "Which file?" for good, since no later pass asks about a patch.
- Its role comes from its position, on top.

What the step refuses, before anything is staged:

- **A file any layer holds, both ways.** The add step greys the base's file, the one picked in step 2 or else the one on record, and every patch's; step 2 greys every patch's file, the staged ones included. `pickFile` would otherwise decline the whole save with the wrong message.
- **A page already recorded as a patch**, greyed with "Already added", and a pasted link to it says so. A patch added here only records, and the two would share the page's key, so neither could be updated ([above](#two-layers-of-one-page)).
- **Never two patches of one page:** a base page may be added as a patch of itself ([above](#two-layers-of-one-page)), but never as two patches.
- **Anything, in a folder recorded as a patch with no base named.** Add a patch from GameBanana is disabled with "Name the mod this patches first": in the record the bottom layer is the base, so a layer added on top would make the stack read the patch as the base.

Adds, the ×'s removals and the order are **staged in the dialog** and written in the one transform of Save or Start tracking ([§5](#the-steps)): the patches without the removed ones, the page and file or date of steps 1 and 2 on the base, the patches in step 3's order with the added ones among them (`withPatches`), then `withRebuiltPatchFiles`.
The removals come first so a file a removed patch held is free for step 2 to pick; the other order has `pickFile` decline the save. A × never clears `patch_shaped`: the flag says the folder's own install was a patch, which never stops being true (`ModOrigin.needsBase`), and the folder's own patch has no × anyway.
Cancel discards them, which is safe here because they are listed in step 3 before the button that writes them.
The transform runs only on the stack the dialog opened on: a layer added meanwhile (a queued patch install) declines the save with "its tracking changed while this dialog was open".

**A patch with no list of its files has a ×**, whether added here or recorded by hand, and the × takes it off the record when the dialog saves, nothing more.
Such a record does not protect the patch's files the way an installed patch's does: a base update cannot put them back, since nothing says which files are the patch's. While no patch in the folder has a file list and no older `ingest.patch_files` names them, the update asks first ([`applying-updates.md`](applying-updates.md#which-files-are-the-patchs)), and step 3 says that updating the mod under such patches takes their files out of the folder and the saved copy keeps them. Taking the last of them off the record takes that question away; beside a patch with a file list it is never asked.
**A patch whose files Zenith knows has no ×.** The record is what sets the patch aside on a base update and puts it back; forgetting it while the files stay is worse than doing nothing. Its note says where it can be taken out:

- **With a list of its files**, from GameBanana or dragged in from disk, it says to take it out from the History tab, which removes the files and the record together ([below](#taking-a-patch-out)).
- **Installed before each layer listed its files**, it has no list of its own, and the folder's `ingest.patch_files` names them. That list belongs to the patch directly on the base, the one patch such a record holds, so that patch counts as one whose files are known, and its note says, as the History tab does, that which files are its wasn't recorded, so it can't be taken out here or from the History tab. Taking it off would leave `patch_files` naming files no layer records, which the next base update sets aside and puts back for nobody; clearing the list with it instead would let the next base update take that patch's files, still in the folder, out without asking.
  A layer named by hand in step 3 (`mod_id` at `user`, in a folder that is not patch-shaped) is never that patch, wherever it sits: it wrote no files, so it is only a record and keeps its ×.

The tracking dialog never runs that removal itself: a dialog about tracking does not delete files.

### The order of the patches

Step 3 lists the patches in the order they go on, bottom first, each with its place in the order, and the user changes it by dragging a row's handle or with ↑ and ↓ on a focused handle. The order is staged with the rest of step 3 and written by Save; Cancel discards it.

**The order is real: where two patches Zenith installed change the same file, the one on top is the one in the folder.** Saving a new order moves files between the folder and the layers' stores ([`applying-updates.md` §5](applying-updates.md#every-layers-own-version-is-kept-in-the-folder)), so the folder ends up as if the patches had been installed in that order. A patch copied in by hand has no list of its files, so its place in the order is the user's statement about the folder and moving it changes no file; its row says "Copied in by hand, so moving it changes no files". A move between patches that share no file changes no file either, and Save then writes only the record; it still goes through the write that moves files, which plans again on the folder as it is at the press, since a patch updated since the dialog opened can share a file it didn't. A stack whose patches with files have no uids yet can't be planned, so a new order of them declines and asks for the dialog to be opened again.

**Before Save, a line under the list says what it will swap**, only when the staged order changes which patch's version of a file is in place: "Saving puts {a}'s version of {file} in place of {b}'s.", with "and N other files" when that pair shares more than one, and "Saving changes N files to match this order." when several pairs change. `{file}` is the file's name without its folders, the first `.ini` among the pair's paths, else the first in record order. Two patches of one page are told apart by their file, "{page} · {file}", as their rows are. The stores are read when the dialog opens, and the line is worked out by the same planner the write uses (`planReorder`). Pressing Save is the consent, recorded through `logConfirmation('patch.reorder', …)`; there is no second question.

**A move that needs a copy the folder doesn't hold snaps back**, with "{a}'s copy of {file} isn't saved, so it can't go on top of {b}. Take {a} out and install it again to fix this." in place of that line until the next move. A move made before the stores were read is checked when they arrive, and snaps back the same way. While a reorder that stopped part-way waits to be put back (its journal, [`applying-updates.md` §5](applying-updates.md#every-layers-own-version-is-kept-in-the-folder)), the dialog plans nothing, with no line and no snap-back: planned against the record, a folder left half in each order would refuse the very Save that puts it right, which puts it back first and then plans at the write. Nothing is downloaded to fill the gap: a page can be gone, and a write that depends on one isn't a write the user can count on.

**Saving a reorder takes no snapshot and has no Undo or success card**: nothing is destroyed, and dragging back and saving undoes it exactly ([`applying-updates.md` §5](applying-updates.md#every-layers-own-version-is-kept-in-the-folder)). The mod is switched off for the move and back on after, as for every write that changes its files, and its keys are read again. While the folder is being written by something else, a save that changes the order of the patches with files is disabled and the footer's status line names what is running, "Zenith is updating this mod. Save works again once that's done." and the like for an update, a Reinstall, a patch installed or taken out, a restore and another reorder, and "Zenith is changing this mod's files." for any other write; the check runs again at the press, and a press it holds back shows the same line. A save that only changes the record, a patch copied in by hand moved included, goes through.
A failure stays in the dialog, and the folder is read again. The staged order stays unless that read refuses it, which happens when a copy it needs is gone: the order then snaps back with the reason in place of the line, as a move does. After a reorder that stopped part-way the dialog plans nothing, as above, so the staged order stays for the Save that finishes it. "Update tracking not saved" says a file couldn't be moved and the files went back to how they were, that a copy went missing since the dialog opened, that the folder couldn't be read, or that the folder's tracking changed meanwhile. "Patch order partly changed", a warning, says some files couldn't be put back, or that files from an earlier reorder still couldn't be, that the mod is left off so the game doesn't load the folder half in each order, and that pressing Save tries again. The write that finishes it turns the mod back on when it was on as the reorder started.

The first row stays first, with no handle and nothing dropped above it, in two cases, both because the layer is known by being the one directly on the base: the folder's own patch in a patch-shaped folder with a base named ("This is just one mod after all" takes the layer under it off, and the folder's own layer has to be the one left), and the patch the older `ingest.patch_files` belongs to. The base itself is not in the list, and in a folder recorded as a patch with no base named the one layer has no handle either.
The transform runs only on the stack the dialog opened on, as for adds and removals, since step 3's rows name the recorded layers by their place in it; for a save that moves files the layers are compared by uid, and two patches of one page reorder like any other two.

### Taking a patch out

The one thing a patch's record cannot know on its own is whether those files are
still in the folder. It goes stale for reasons unrelated to how confident it was:
the user deletes the patch by hand, an update overwrites the folder and flattens it
away ([`applying-updates.md`](applying-updates.md) §1), or its page comes down. A
stale one keeps a second mod page on the folder's books — its verdict competes for
the folder's headline through `foldDownloads`
([`update-checks.md`](update-checks.md)), and the updates dialog offers to write
files back that the user removed on purpose.

**Remove patch… in the right-click menu, Take out on the History tab and the update dialog's patch section run the real removal**, [`removePatchFlow`](applying-updates.md#taking-a-patch-back-out): it deletes what the patch added, puts back the version under each file it replaced, and snapshots first.
All three offer it for any patch with a list of its files (`removablePatches`), wherever it sits in the order and whether it has a page or was dragged in; without the list nothing says which of the folder's files are the patch's, and guessing would delete the mod's.

**Forgetting the record of an installed patch while its files stay is worse than doing nothing**, so no surface offers it. The record is what makes the next base update set the patch aside instead of writing over it, and with a second patch recorded the derived `patch_files` would be rebuilt without the forgotten one, so the next base update would flatten it with no warning at all.
A patch with no list of its files, and none in an older `ingest.patch_files`, is only a record; the tracking dialog's × takes it off ([above](#adding-a-patch-by-hand)).

What the removal does, by what is in the folder:

| The recorded files are | What happens |
|---|---|
| **gone from the folder** | The record is dropped, with a note that the patch was already gone. There is nothing else to do, and the record was a lie. |
| **there, and the registry knows them** | The real removal: `added` files with nothing under them deleted, the rest put back to the version under the patch, and files a patch above also changes left as they are. |

The removal is confirmed rather than immediate, and the confirmation states counts
— what goes, what comes back, and what it cannot put back — because a delete
affordance's first suggestion is that the *mod's* files go, and none do. Recorded
through `logConfirmation('patch.remove', …)`. Installing that patch through the app
again records it again.

**Every surface runs the same flow**: the menu entry is where a mod action belongs, and the History tab and the update dialog are where the user is looking at the patch.

A patch-shaped folder's named base is changed through steps 1 and 2, and taken back off with "This is just one mod after all" in step 3, the one place that undo exists. It drops the bottom layer and re-derives the stored roles, so the layer left is the base on disk as well as by position.

### The install asks too, at the moment it finds a patch

The resolve dialog is the route for a folder already on disk. For one the install is
*about to create*, waiting is a research task: read a warning, understand it, switch
tabs, find the folder among the rest of the library, press a badge. So the marketplace
install raises the same question itself
(`screens/dialogs/patch_install_prompt.dart`), reusing the pushed step above for the
answer — one implementation, so the two cannot come to write different things.

It sits **after** the patch scan and **before** the copy, which is what gives it a
third answer nothing else can offer.

**Two questions, with different search spaces.** *Where do the files go?* is
answered by a **library folder**, because a destination has to exist. *What mod
does this patch?* is answered by a **mod page**, because the mod being patched may
not be installed at all — finding the patch first is an ordinary way round.
Answering the first with a library mod answers the second for free (that folder's
own `origin` *is* the base), so it stops being asked.

| Answer | What the install does |
|---|---|
| A new mod, with the mod it patches and one of its files | **Downloads and unpacks that file first**, then makes the folder: the base written by its layout, the patch placed over it by basename, and one record after the files, with `patch_shaped`: the base at the bottom at `exact`, and the patch above it with its page and file at `exact` for a Browse download, or for a drop the name it was dropped as and, when it came out of an archive, that archive's md5, which a check can match at `exact` later. The folder works, so there is no warning |
| Into a library mod | **No new folder at all**, see below |
| Declines | Nothing is copied. A patch with nothing to patch is a folder the user may well not want |

**A patch is installed only over its base.** The new-mod answer's Install stays disabled until the mod it patches and one of its files are picked, and no answer, refusal or failure installs the patch alone: patch detection's misses install as ordinary mods, so what it does find is a patch, and a folder holding a patch alone does nothing in the game. The base's download keeps its wait window, its password and its folders question (`fetchNamedBase`), with no second confirmation, since the user answered a moment before. A base that is cancelled, fails to download or unpack, is empty, or has its password or folders question declined installs nothing of the patch: no folder and no record. A Browse download of that patch alone then ends, as declined for a cancel and as failed otherwise, with no Try again, since its transfer did not fail; downloading it again asks again. Each failure says so once, on the card of the step that failed, and the user's own cancel says nothing; where the archive held other mods, they install. A base that gives no folder to write as the mod is a refusal, as one holding the patch's files twice is: the question is asked again with the reason. A new mod whose folder name the library already has is not downloaded, and its card says the name is taken. The new folder's write is [`applying-updates.md`'s](applying-updates.md#base-first-then-patch--for-both-halves-of-a-mixed-folder): it removes the folder it made when it stops part-way or its record can't be written.

Two consequences worth stating:

- **The record is written after the files, never before.** A record naming a base the folder does not hold would have a check watch it and an update install it, and nothing in the folder would say it was never there.
- **No warning stands for a patch the install made**, since every folder it makes works. The warnings that stay are for a folder holding a patch with no base, which only a person makes, by copying files or by "This is just one mod after all".

The second destination is not offered when the import picker already chose to
combine several folders into one mod (different destinations), or when the library
is empty (nowhere to install into). Both say why rather than hiding the control.

**The drag/drop import raises the same prompt**, from the same code
(`patch_install_flow.dart`) — one decision before either path's copy, one set of
writes after it. What differs is only what can be *recorded*: a Marketplace
download knows which mod page and file it is, and a folder dragged off a disk has
none — so the layer written for the second carries **no `mod_id`**, and is named after the archive or folder it was dropped as, so two of them read apart in the menu and on the History tab. It is still written, with a `uid` like every layer: its *files* are known, which is enough to set it aside on a base update, keep its versions of shared files and take it back out. What it cannot do is be checked for updates, which needs a page. The install itself — the placement, the snapshot, the refusals, the warnings — is the same operation either way.

**With no identity the card stays quiet, and that ordering is deliberate.**
`untracked` outranks `secondIdentityUnknown` in `modOriginStatus`, so a hand-dragged patch shows the quiet informational mark rather than the blue "Base unknown" — there is no page to watch for *either* half of the folder yet, so the blue state's offer ("name the other mod and get a real answer about it") has nothing to be an offer about.
It is still counted in **needs attention** as untracked, so the folder is never lost, and the tracking dialog offers the naming card once a page is picked in step 1 — that card keys on `needsBase`, not on the badge, and with no page on the folder's own layer step 3 and its card are hidden until step 1 names one. The dialog's header badge follows the card's: Not tracked until the folder has a page.
The blue mark appears the moment the folder is resolved to a mod page, which is the whole reason the flag is written at install rather than when it is wanted.
The same ordering is what keeps the bulk "assume current" pass from writing baselines for folders it cannot check.

**The library is searched, not scrolled, and every row carries the mod's cover.**
A real library is long, and reading folder names down a list was the whole cost this
picker added — while the user arrives already knowing which mod they mean, and
recognises it by the picture faster than by the name. The search matches the folder
name *and* the recorded variant label, because both are on the row and **a list that
displays something it will not match on looks broken when you type the thing you can
see.**

Covers are decoded at row width (`AppConstants.modThumbnailDecodeWidth`) for the
reason `modCardDecodeWidth` records — `ImageCache` is bounded by decoded bytes and a
cover is a full screenshot — and it bites harder here, because a list scrolling a
whole library decodes far more of them than a grid of cards does. A missing file
falls to the placeholder through `errorBuilder` rather than an `existsSync` guard:
rows build while the user scrolls and types, and that guard is synchronous disk I/O
on the frame.

### Installing a patch into a mod that already works

The library mod the user picked is the one that ends up holding both downloads. Its
bottom layer is untouched — the folder is still that mod, because that is still
what it mostly is — and the patch is **added on top at `exact`**. That is the one
path to `exact` for a layer nobody identified by hand: every other route is the
user telling us about bytes they moved in themselves, which cannot be better than
`user`.

**Base first, then patch, whichever of the two the `origin` names.** A collision
resolves in favour of the patch, always — not "the newer file", not "whichever we
are writing now". Reversing it silently undoes the thing the user installed the
patch for. That ordering is also what makes a folder rebuildable from its two
identities rather than assembled once.

The write is **update-shaped, not install-shaped** (`UpdateApplier.applyPatchInto`):
deactivate, snapshot, place, reactivate, with no snapshot meaning no write. What
differs from an ordinary update is only the copy — individual files, each where the
target already keeps that name (`patch_placement.dart`), because the two downloads
are by different authors and nothing makes their layouts agree. Placed at the root
when the base keeps its textures in a subfolder, a file lands *beside* the mod
rather than over it: every reference still resolves to the original and nothing
changes in the game, with no error anywhere.

**A folder with no record gets an unnamed base first.**
The patch's layer keeps the version under each file it writes over, so it needs a layer below it to keep them under: before the snapshot, a folder with no origin block, or one with no layer, gains a base layer with a `uid` and no page, saved on its own (`LayerRecords.ready` with `underPatch`).
That base reads exactly as no record does: the mod is still untracked, the backfill reads it as before, and the tracking dialog names its page into that same layer.
A write that stops after it, a snapshot that could not be taken included, leaves the unnamed base in place, which is harmless for the same reason.
Taking the patch out later leaves the base too.

Two placements are **refused rather than guessed**. Nothing is installed and nothing is written to the folder that was picked; the question waits again with the reason on the refused answer (a Downloads job goes back to Needs your attention, a drop's window reopens), and the window checks each pick as it is made, so a refused one is seldom pressed at all. Each refusal names its own cause, because they ask different things of the user:

- **Nothing in the patch matches anything in the target.** Almost certainly the
  wrong mod, and a snapshot is not a reason to find out the expensive way.
- **The target holds its own files twice** (`sfw/body.dds` beside
  `nsfw/body.dds`). **No install path creates that shape** — the import picker
  settles separate-or-combined before anything is copied — so the folder was
  merged by hand outside that flow. It is not asked about, because the question
  has no good answer: writing a patch blind into a folder that is already wrong
  makes it worse. The folder is what needs sorting out, and the message says so.

That second one is why `resolvePatchPlacement` has no way to answer a
`PatchPlacement.choices` and try again. It reports the candidates so the refusal
can point at them, and there it stops.

A mod gone by the finish is refused the same way. Nothing falls back to installing the patch as a mod of its own: a folder holding a patch alone does nothing in the game, so the user is asked again rather than handed one (`patchRefusalFor`, `services/patch_refusal.dart`). A mod recorded as a patch with nothing named under it is greyed in the list rather than refused after the pick: the bottom layer of a record is its base, so a patch placed on top would make the stack read the patch as the base ([Adding a patch by hand](#adding-a-patch-by-hand)).
The window asked again opens on the answers given, the refused one's card chosen with nothing picked in it and the reason at its top, or on the new-mod card when the library card can't be offered any more (the library's one mod is the one that went). The new-mod card asks for a mod and a file whichever answer was refused.

Two rules it holds:

- **It answers nothing for the user.** The destinations are *ordered* by what the
  patch's files and its author's requirement point at
  ([`patch-destinations.md`](patch-destinations.md)), and nothing is preselected or
  hidden. What gets **recorded** is stricter still: that is a **mod page**, and
  nothing on disk names one. The prompt states the evidence it has and asks.
- **A prompt per install, not per folder.** An archive can produce several
  patch-shaped mods; a modal each is a queue to clear rather than a question.

An unanswered prompt is the user declining to say, which is not the same as saying
there is nothing — so the write only ever *adds* a layer and never clears one.

The new-mod answer names both axes, which mod and which file of it, before Install is live: a mod with no file is nothing to download. A base page with one file has it picked when the mod is picked, as the tracking dialog does ([§5](#the-steps)); otherwise nothing is.

### An update that turns out to be a patch

An update run asks the same question when the file picked for a mod's base is shaped like a patch, since writing it as a base would clear the folder down to the patch ([`update-runs.md`](update-runs.md) §6). Its two answers add a layer, by the placement above (`placeUpdateAsPatch`), and never write by the clear:

| Answer | What the folder records |
|---|---|
| Put it on top of the mod the update is for | A layer on top with the file's page and id at `exact`, the files it placed, and the dismissal any write of a layer takes for the files listed above the pick. Below it, the base layer keeps its file and gains a dismissal up to the newest file the check listed, the value Ignore writes, so the same files are not offered again. The page is often the base's own: a base and a patch of one page are two layers ([above](#two-layers-of-one-page)). |
| Add it to a different mod you have | The same layer on top of that mod's folder, which is marked as being written while it lands. The mod the update was for records nothing and keeps its update. |

A patch already on the folder from the same page stays where it is, and the new one goes on top of it as a layer of its own, as any patch installed from that page does. Both folders' session verdicts that a layer changed are dropped, since a verdict names the layers it read.

### A mod made a patch by hand

Make this a patch for… ([`applying-updates.md`](applying-updates.md#making-an-installed-mod-a-patch)) records the same two shapes the install does, from a mod already in the library:

| Answer | What the record holds |
|---|---|
| Put it into a mod you already have | A layer on top of the picked mod, with the mod's own download record (page, file, version, md5, confidences, dismissal) and the files it placed, under a uid of its own. A mod marked Local, or one with no page, becomes a layer with no page, named as the mod was. The mod's own folder and record go to the trash with it |
| Install the mod it patches from GameBanana | The picked file inserted at the bottom at `exact`, under a uid made before the write, with the files written; the mod's own layer above it with the files put back; `patch_shaped` set; the base's layout as the folder's ingest, and no `sibling_group`. Another file of the mod's own page is inserted the same way, two layers of one page ([above](#two-layers-of-one-page)); only the mod's own file is refused |

Every layer of both shapes has a uid and a file list, so either half can be taken out again ([Taking a patch out](#taking-a-patch-out)), the base excepted. A Local mod stays Local after the second answer: tracking is the folder's, so neither the base nor the patch is checked until the user turns it on, and the window says so before the press. Both folders' session verdicts are dropped, as for any write that adds a layer.

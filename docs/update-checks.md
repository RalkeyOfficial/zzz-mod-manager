# Update checks

Reference for how the app decides that an installed mod has a newer version
published, how strongly it is allowed to say so, and what a user can do about it.

**This documents what the code does today.** Where behaviour is planned but not
implemented, it says so.

> Scope: turning "which remote file is this?" into "is there a newer one?" — the
> comparator, the confidence-aware verdicts, the whole-library pass, and the two
> surfaces that show a result. What the app knows about a mod's identity in the
> first place, and how sure it is, is
> [`origin-tracking.md`](origin-tracking.md); this doc consumes that and adds
> nothing to it. GameBanana's own protocol — including the `Mod/Multi` quirks the
> bulk pass is built around — is [`gamebanana-api.md`](gamebanana-api.md).
>
> **Applying** an update — writing the newer download over the folder, patch
> detection, snapshots and rollback — is
> [`applying-updates.md`](applying-updates.md) — a second doc rather than a
> section here, on this directory's own rule that the scope line decides.
> Nothing in the applying half is about *turning identity into a verdict*: it is filesystem
> semantics, and it shares no vocabulary with the comparator below. The two docs
> meet at exactly one point — the Update button, described at the end of
> [§6](#the-dialog).

Related: [`../CLAUDE.md`](../CLAUDE.md) for the service/layer architecture.

---

## 1. Why this is a suggestion system

GameBanana publishes **no orderable version**. That is not a limitation of our
client; it is what the data looks like. Two facts, both measured against real
captured mod pages:

- `_sVersion` is a free-form author string and is routinely **null on every file
  of a mod**, with the version written into `_sDescription` instead — the field
  that is otherwise the *variant* marker.
- Authors use `_sDescription` both ways, and there is no marker saying which. On
  one captured page it is the variant (`Main file`, `Glow demo`, `RabbitFX Fixer
  EXE Version`); on another it is the version (`v3.4`, `v3.3`, … `v1.2 - fixed
  hashes`), with all ten files current and none archived.

So no rule can separate "newer release of what you have" from "different variant
of the same mod" from those two fields alone. The comparator does not pretend
otherwise: it reports what it can prove and softens everything else.

**One signal comes from the author rather than from inference**, and it carries most of the accuracy here: `Mod/<id>/Updates` lists each update post's files (`_aFileRowIds`).
The files a post was published with are variants of each other, never a successor and a predecessor.
A file attached to the post later, by editing it, can be a new version instead; [§3](#two-things-are-removed-from-the-candidate-pool-first) says how the two are told apart.

**The failure modes are deliberately asymmetric.** A false "up to date" hides an
update silently and the feature simply fails at its one job. A false "possibly
outdated" costs the user one look at the file list and corrects itself. Every
tie below is broken toward flagging — the same choice the `assume current`
baseline makes.

---

## 2. The verdicts

`services/update_check.dart` is pure: `(origin block, mod page) → UpdateCheck`.
No network, no filesystem, no widgets.

| Outcome | Means |
|---|---|
| `updateAvailable` | The installed file has been superseded, or a newer file carrying the **same variant label** is published. Requires confirmed evidence on both axes. |
| `possiblyOutdated` | Something newer exists, but which file it corresponds to — or whether the installed file is even what we think it is — is a guess. |
| `upToDate` | Nothing published that could be newer than what is installed. |
| `versionUnknown` | Identity known, installed file not, and nothing local identifies it. The resolve dialog is the fix, not this. |
| `untracked` | No remote identity at all. |
| `trackingOff` | The user declared the mod their own. |
| `sourceGone` | The mod page is private, trashed, or withheld by a hold stricter than a softhold — read from the remote's own flags, not inferred from a status code. A softhold is not gone; see below. |
| `indeterminate` | The response carried no current file list, or a layer's page was never fetched. **Silence is not evidence**: concluding "nothing newer" from a question never asked is the one way this fails invisibly. A layer that names no page is not silence, since there was nothing to ask, and is left out of the verdict instead. |
| `tracksPatchOnly` | The folder holds a patch and nobody has said what it patches, so nothing here is a statement about the mod the folder actually contains. Distinct from `upToDate` because the patch genuinely has no newer file — that answer is true about the page asked and false about the folder. |

`isObsolete` rides alongside, never folded in. `_bIsObsolete` is the author
flagging a mod superseded; the mod still exists, still downloads, and can be
perfectly up to date. It is a different sentence from "your copy is old", and it
must stay distinct from `sourceGone`.

**A softhold is checked like any other mod.** GameBanana withholds a mod over a rule the author must fix, and a "softhold" (`_aWithholdNotice._sType`) keeps the page and its files public, so there is a file list to judge by and the user can download the update.
Any other hold, or a withheld page with no notice, is `sourceGone`. None has been seen, so nobody knows what it leaves public, and an Update button over files that may not download is worse than a mod reported gone that isn't.
`Mod/Multi` hides this: for a withheld mod it sends the name, nulls everything else, files and dates included, and says `_bIsWithheld: false` ([`gamebanana-api.md`](gamebanana-api.md#bulk--modmulti)).
So a record with no `_tsDateAdded` that is not flagged private or trashed is that blank (`isBlankedRecord`), and both the whole-library pass and `fetchModRecord` fetch the mod's `ProfilePage` in its place, one request per withheld mod.
A profile that can't be reached leaves the blank, which reads `indeterminate`, and the whole-library pass reports the mod unchecked, as it does a failed batch, so its summary never says "No updates found" over a request that failed.
The app says nothing about a softhold itself; it is between GameBanana and the author, and gives the user nothing to do.

### The order the checks run in

`tracking: "off"` is tested **before** identity, matching the status slot: an id
worked out from a link that was wrong must not talk the user out of a decision
they made. That prefix — the answers no request could improve on — is
`verdictWithoutAsking()`, shared with the bulk planner so a mod can never be
requested and then given an answer that ignores the response.

### A folder with two identities still gets one verdict

A mixed folder is checked against two mod pages ([`origin-tracking.md` §10](origin-tracking.md#10-a-folder-that-holds-two-downloads)), and the card has one slot, `modUpdateChecksProvider` is keyed by folder, and the Updates chips count one number per folder. So `checkForUpdate` **folds** rather than fanning out.

**The top-level fields describe whichever layer won**, and `subject` names it by its key, its page and its place (`DownloadKey`, [`origin-tracking.md`](origin-tracking.md#two-layers-of-one-page)): a page can be a folder's base and a patch on it at once, and its id alone would name both. This is load-bearing: every consumer reads `candidate` and
`newerFiles`, and `dismissableUpTo` is computed from the latter — a verdict folded
from one layer sitting on another's file list would illustrate one mod's finding
with another's files, and would write a dismissal cutoff from the wrong mod's
dates. `layers` carries **every** layer's own verdict for the dialog, the winner
included.

That last point is the difference from the shape this replaced. A
primary-plus-companions record made the fold discard exactly one verdict — the
primary's — so a folder whose patch had the update could say nothing at all about
the mod it patched, and a `folderOwn` field existed to smuggle it back. With a
stack there is no privileged entry and nothing is discarded.

The fold applies the file's existing asymmetry across layers — the most actionable verdict wins, and `upToDate` is claimed only when every layer with a page says it, an ignored finding counting as up to date. Five rules follow, none of them obvious:

- **A live finding beats a dismissed stronger one.** Ranking by outcome alone picks a
  dismissed `updateAvailable` and then reports `hasUpdate: false`, leaving a folder
  with a real update on another layer rendering as though it had none. A dismissal
  is per layer, so it disqualifies that layer rather than the folder.
- **A dismissed finding counts as up to date against the other layers.** A layer that couldn't be checked, or whose page is gone, wins over it, so a folder with an ignored update on one layer and an unanswered one on the other is `indeterminate`, not clean.
  It ranks just above a plain `upToDate`, so a folder with nothing else to say keeps the ignored finding as its subject and the dialog can still show it.
- **A layer whose record was never fetched, or came back with no file list, is `indeterminate`.** Claiming clean after looking at part of a folder is the false clean this whole feature exists to remove.
- **A layer with no mod id is left out**, as a patch dragged in from a local folder is: there is no page to ask, so its absence is not silence, and the folder reads what its other layers say, as a Local mod is left out of the library's checks.
  The bulk pass doesn't request it or count it as unchecked, and the per-mod dialog fetches nothing for it and gives it no section. A folder whose bottom layer has no id is `untracked`, whatever is above it.
- **`tracking: "off"` short-circuits before any of it.** No layer is consulted,
  which is the folder-level switch doing its job.

**A page that is a folder's base and a patch on it is asked once**, and each layer compares its own file against it.
Two kinds of file are dropped from a layer's candidates first, both statements of fact rather than guesses: a file another layer of the folder records, because it is installed; and a file carrying another same-page layer's variant label and not this layer's, because the author named it that layer's.
Any other newer file is listed under both layers, which is the safe direction. Without the first rule a base and its own page's fix flag each other, since the fix is usually the newer upload.

`tracksPatchOnly` is therefore produced only while `ingest.patch_shaped` is set
*and* nothing is recorded under the folder's own download. Naming what it patches
retires it, per folder.

**Any layer's finding can be applied, and its *position* decides which write does
it.** A layer says that download is *in this folder*, so a newer file of it lands
in this folder — and the folder is written bottom-first-then-upward whichever layer
changed
([`applying-updates.md` §6](applying-updates.md#base-first-then-patch--for-both-halves-of-a-mixed-folder)).
`update_write_route.dart` is that decision on its own — now `indexOf` and two cases,
where it used to be a five-branch table over relative roles — so it can be read
without a download or a dialog.

What is refused is narrower and it is still a rule: **a verdict about a mod this
folder does not claim to hold is never written.** Nothing could apply it — it would
overwrite one mod's folder with another mod's archive and stamp a file id onto a
block that never published it, after which every later check asks the wrong page.
Two guards enforce that, because the first is a widget condition a later edit could
stop satisfying and the second is the call that touches a live folder.

The file is recorded **against the layer that was written**, and against no other:
`withDownloadUpdatedTo` amends that one by its key and leaves its position alone,
reaching `exact` on the same grounds any layer does — we fetched those bytes off
that page. The folder's own facts (its install date, its provenance) are refreshed
only when the write was the **bottom** layer's: a patch arriving on top does not
re-date the folder.

**Every caller must supply the records for every layer**, or a mixed folder reads
`indeterminate`: the bulk pass batches every id ([§5](#5-checking-the-whole-library))
and the per-mod dialog fetches each upper layer's record and feed alongside the
bottom one's.

---

## 3. How the comparison actually works

**Nothing reads the mod folder.** Not once, on any path. The check compares what the
sidecar *records* about the file you installed — its id, its upload date, its version
string, the author's label for it — against the file list the mod page publishes
today. It does not hash your files, diff them, or look at them at all, so it cannot
know that you edited a `.ini`, merged a second mod in, or replaced a texture by hand.

Two consequences worth being blunt about:

- **A mod with no recorded file can only be judged by date**, which is a cutoff and
  not a comparison: everything the page offers that went up after that date is a
  candidate, and the verdict is capped at *possibly* outdated accordingly.
- **A verdict is about the mod page, never about the folder.** "This is the latest
  file" means the page publishes nothing newer than what we recorded — it is not a
  claim that the folder still holds what we put there.

What follows is the machinery that makes the first case better than a date cutoff
whenever there is enough on record to do so.

### When the installed file is known

Three questions, in order, and the order is the design.

1. **Is that file still offered?** If it has moved to the archived list — or
   vanished from the page entirely — it has been superseded. That is a *fact*,
   not a comparison; no version string is involved, and it is the strongest
   verdict this feature produces.
2. **Is there a newer file wearing the same variant label?** `Main file` v7.6 →
   `Main file` v7.7 is the shape an update takes on GameBanana, and the label is
   what survives across releases. Both labels must be **non-empty**: two
   unlabelled files matching each other is not evidence, it is two nulls.
3. **Is there anything newer at all?** Then say only that — `possiblyOutdated`.
   `v3.4` beside an installed `v3.0` and `Glow demo` beside an installed `Main
   file` are indistinguishable from here, and one of them is an update while the
   other is not.

Step 3 is what stops step 2 producing a **false "up to date"**. On the captured
page whose labels are version numbers, nothing is ever archived and no successor
ever shares a label, so a same-label rule on its own would report an installed
`v3.0` as current.

#### Two things are removed from the candidate pool first

Both are *suppressions* — they can only ever turn a flag off, never on — and
**neither can change the verdict on the archived branch**: once the installed
file is superseded that is a fact, and no label, version or grouping is allowed
to argue with it.

They differ in how far they reach, and the difference is deliberate:

- **The same-`_sVersion` rule applies only while the installed file is still
  offered.** Two files stamped alike says something about *those two files*, and
  against an archived install it would be arguing with the archive flag.
- **Release groups filter the candidate pool on both branches.** A file the author published alongside the installed one is its sibling variant whether or not the installed one has since been archived — it is the *old* build of the other variant, so it cannot be the replacement for yours.
  Which of a post's files the group holds depends on the branch; see the next bullet.
  The verdict stays `updateAvailable` either way; what the grouping changes is which file gets named.
  When it filters out everything, the check says an update exists and names none, which is the honest answer: the file you had is gone and nothing on the page is identifiably its replacement.

- **Files the author released together** (`ReleaseGroups`, from `_aFileRowIds` and the upload dates in the post's own `_aFiles`).
  - **What a post groups.** The files it was published with: those uploaded no later than 15 minutes after the post's `_tsDateAdded`, and those the page no longer lists, whose date is unknown. A post with no date, or with no file records, groups all its files.
  - **Why a later file is not always grouped.** Authors also attach a new version to an old post by editing it, and usually delete the old file. Mod 715645 put 1.2.2 into its 1.2.1 post sixteen days after posting and deleted 1.2.1; read as one release, such a post hides the update and names nothing.
  - **The still-offered exception.** While the installed file is still offered, two files of one post stay together when both dates are known and within 24 hours of each other. This keeps a variant attached shortly after posting, such as a proportion variant 39 minutes later, from reading as an update. The window is off for an archived install, so a replacement attached to its post within a day is not hidden. A deleted install never reaches it: the page no longer lists the file, so its date is unknown.
  - **Why these thresholds.** Neither groups files the author did not put in one post, and a file attached later stays grouped only within the window while the installed file is offered, so neither can hide more than reading the whole post as one release does. The 15 minutes has a thin margin: a likely replacement came 16 minutes after its post (mod 638693; its deleted original's record is gone, so that is unverified), so it must not grow. The 24 hours covers companions attached up to 10 hours after their siblings; a 6-hour window flags one of them.
  - **What it measured.** Across the 317 multi-file posts of 310 ZZZ mods, it hides none of the 52 replacements that reading a whole post as one release hides (15 posts). It separates siblings in 2 posts, both once the installed file is gone, where the verdict is `updateAvailable` either way and neither sibling is named. Of the 14 pairs of an offered file and an addition attached to its post later, it keeps 2 quiet, where reading the whole post as one release keeps all 14 quiet.
  - **Known misses.** A re-upload sooner than 15 minutes after the post stays grouped with the file it replaced, so no replacement is named (mod 750357, 7 minutes; a same-label clause was measured and would name the wrong file on mods that give several variants one label). A companion attached more than 15 minutes after the post becomes a candidate once the installed file is gone, named only when it is the single offered file or wears the installed label. A file the author attaches to the installed file's post more than a day after it is not kept quiet: while the installed file is offered it reads "Maybe newer", like any new file in a post of its own (mod 715425's option 4, 36 hours after its post, and its toggles, 8 days after). An update attached to the installed file's own post within a day while the old file stays offered stays hidden; the corpus has no such case, so that risk is unmeasured rather than measured as zero.
  - Measured against a real library, it is what turns an `SFW Variants Only` install with an `NSFW Variants Included` published ninety seconds later from "possibly outdated" into "up to date".
  - **Absent groups suppress nothing**: a mod with no update posts, or one whose relevant post has scrolled off the feed's first page, simply gets the unrefined verdict. That is the safe direction.
- **Files stamped with the same `_sVersion` as the installed one.** The one use
  that free-form field reliably supports: ordering two of them is hopeless,
  comparing them for *equality* is not, and an author who stamps two
  still-offered files `1.01` has said they are the same version. This catches
  what release groups cannot — a `FULL MOD` and an `NSFW MOD` published nine
  days apart in *separate* update posts, both `1.01`.
  **Absent is not equal**: two files that both omit `_sVersion` have declared
  nothing, and treating that as agreement would silence most of the site.

The installed file is identified by `origin.file_id`, or failing that by a
**banked `archive_md5`** matching a published checksum — used read-only. A match
is exact-grade knowledge and costs nothing (it is the same lookup the resolve
dialog runs), but *recording* it is a resolution, and resolutions are written by
the resolve dialog, never as a side effect of asking a question.
A layer whose answer is "I don't know which file" (`assumed_latest` with a baseline and no `file_id`) skips the hash and is judged by its date ([below](#when-only-a-date-is-known)): that answer is the user's, and the hash stays on record only as a fact about the archive, for duplicate detection and for the resolve dialog's preselection if they pick a file after all.

**The variant label is read from the sidecar first, then from the published
record.** That is load-bearing rather than tidy: the strongest verdict is "the
file you installed is gone from the mod page", and in exactly that case there is
no published record left to read a label from.
So re-picking the recorded file in the tracking dialog keeps its `version_label` where the page's row has lost its text ([`origin-tracking.md`](origin-tracking.md#what-it-is-allowed-to-write)).
For the same reason a layer keeps its file's name and upload date (`file_name`, `file_uploaded_at`), and "You have" names a deleted file by them with its variant, saying it is no longer on its page; a layer written before they were kept shows its variant label, or says only that the file is no longer on its page ([`metadata-schema.md`](metadata-schema.md#the-origin-block)).
Only a verdict that found the file gone says so (`UpdateCheck.installedFileGone`, which the update dialogs and the Updates page read): one that never looked, with tracking off, the page gone, no file list or only a patch's page to ask, names the file by them without the note, and with neither they nor a variant label kept says "unknown", as a version-unknown verdict does.

### When only a date is known

For `assumed_latest` — "I don't know which file, I got it around then" — the
comparison is against `baseline_remote_date`, and **this is where the clamp
lives**:

```
baseline = max(stored baseline, mod's own _tsDateAdded)
```

The per-mod resolve dialog clamps as it writes, because it has the mod page in
hand. The zero-network bulk "assume current" action cannot, by design. So stored
baselines are a mix of clamped and unclamped and the comparison must not assume
otherwise — an install date proxied from file timestamps can read *years* early
for a hand-copied library, leaving a baseline from before the mod existed. This
is the correct home for the rule regardless: the clamp is a fact about the mod
page, not about the sidecar. It is a **sanity floor, not a false-positive
filter** — every published file is at or after its mod's creation date, so it
excludes only whatever was uploaded at creation.

A file newer than the clamped baseline gives `possiblyOutdated` and names that
file. With no file date able to answer, `_tsDateUpdated` is the fallback —
**never `_tsDateModified`**, which is bumped by cosmetic edits and would flag a
mod because its author fixed a typo.

**A page date explained by another layer's file is not a finding.** When the only files newer than the baseline are ones another layer of the folder holds or is named for ([§2](#a-folder-with-two-identities-still-gets-one-verdict)), the page's `_tsDateUpdated` is that upload, so it is not read as an update: otherwise a date-only base is flagged by the fix from its own page that it already holds.

This path is capped at `possiblyOutdated` structurally: nothing here knows what
is installed, only when it arrived.

### Where this stops, and why it stops there

Measured on a real 17-mod library after both suppressions: **2 soft flags**.

- A patch file — `Put it in the folder with the mod (replace it)` — published
  after the install on a mod with no update posts. Arguably a **true** positive:
  it is something the user should look at.
- A companion file with **no variant label**, uploaded two minutes after the
  installed one, in no update post, with no version on either.

Every metadata signal on the second is blank, so removing it means inferring
from something other than what the author stated. Three candidates were measured
against `_aFileRowIds` as ground truth across **300 ZZZ mods**, and all three
were rejected. This is the section to read before proposing a fourth.

**Only 27% of newer-than file pairs have both files named in an update post**,
so there is a real gap here and it is tempting to fill.

These figures took every post's whole `_aFileRowIds` as ground truth, which includes files attached to a post after it went up ([above](#two-things-are-removed-from-the-candidate-pool-first)), so they are due a re-check against the narrower grouping.

| candidate rule | agrees with author's grouping | disagrees | verdict |
|---|---|---|---|
| co-publication window (1 h) | 85/106 | 2/277 | rejected — see below |
| filename stem is a prefix of the other's | 13/106 | 38/277 | anti-correlated; GameBanana's random `_xxxxx` suffix makes stems unstable |
| filename stems equal | 0/106 | 5/277 | anti-correlated |
| candidate unlabelled while mine is labelled | 8/106 | 6/277 | a coin flip |
| identical file size | 0 | 0 | never fires; the CDN re-compresses |

**The time window measures well and was still rejected.** A 1 h threshold sits
on a flat plateau (15 min to 2 h are indistinguishable, the cliff is at 24 h),
and every disagreement inspected turned out to be a co-release the author had
split across two posts. But its contribution *over* the two rules already in
place is 99 pairs, and every one of those rests solely on "an author does not
upload twice in one session for two different reasons". A hotfix published
minutes after a broken file breaks that — in the **silent** direction. Nothing
in the data can confirm the assumption, only fail to contradict it.
The release groups' own 24-hour window is a different rule: it only keeps together files the author put in one post, so it never groups files the author did not.

**The strongest candidate is causal, and is rejected for a sharper reason.**
*A file that already existed when you installed cannot be an update to it — you
saw it on the page and chose otherwise.* No threshold, no behavioural
assumption, and it kills both remaining false positives outright (their
candidates predate the installs by eleven months and two months). It rests on
`installed_at`, which is a **proxy** taken from file mtimes for anything this
build did not install. A plain `cp -r` of a mods folder resets every mtime to
the copy time; the proxy then reads *late*, every published file predates it,
and the whole feature goes quiet with nothing on screen to say so. That is
precisely the hazard [`origin-tracking.md` §3](origin-tracking.md#3-the-offline-backfill)
names as the reason the proxy uses the oldest *contained file* rather than the
folder's own mtime — *"they skew later than the true install and would hide
updates."* A suppression built on that date reintroduces it.

So the line is: **a rule may turn a flag off only if the author stated the
fact.** What is left over is handled by the user rather than by the detector —
one click on [§4](#4-dismissing-an-update)'s "ignore this update", permanent,
with the mark returning only if something genuinely newer appears.

### The cap that confidence imposes

`updateAvailable` requires `exact` or `user` on **both** `mod_id_confidence` and
the version evidence. Anything weaker is folded down to `possiblyOutdated` and
carries `isGuess`.

Both axes, because both can be wrong in ways that invalidate everything below
them: an `inferred` mod id came from a free-form text field a human typed and may
name a different mod entirely, in which case every file compared belongs to a mod
the user does not own. A checksum match counts as confirmed whatever tier the
block records, since it identifies the file directly.

`isGuess` survives onto a *clean* answer too. "Probably nothing new" and "nothing
new" are different claims, and the weaker one must not borrow the stronger's
certainty.

---

## 4. Dismissing an update

`origin.updates_dismissed_until` — "I have seen what this mod published up to
here, and I don't want it."

**A date, not a file id**, so it expires by itself: the check stays quiet about
anything published at or before that instant and speaks again the moment the
author publishes something newer. A dismissal keyed on a file id would either be
permanent or need re-dismissing per variant, and neither is what *not this one*
means.

Eight rules:

- **It is written as the date of the thing being dismissed, never as "now".** A
  mod page can publish something between the check and the press, and dismissing
  to the current time would swallow it before the user ever saw it.
- **"The thing being dismissed" is the newest file the finding *listed*, not the
  candidate it marked.** Those come apart precisely where the label rule is
  doing its job: your variant's successor can be older than some other file on
  the page ([§3](#one-file-gets-a-line-several-get-a-list)). Keyed on the
  candidate, a dismissal left every later file silenced while this section
  promised the opposite. The user was shown the whole list and ignored the whole
  finding, so the dismissal covers the whole list.
- **It belongs to the layer whose releases it waves away.** A folded verdict names
  that layer by its key in `subject`, and the cutoff goes on **that layer's** entry — one rule, `ModOrigin.withDismissal`, shared by the write and by the re-fold that
  follows it so the two cannot disagree. Written on the wrong layer a dismissal
  fails twice at once: it silences nothing, because the check reads each layer's own
  field, and it stamps another mod's release date where it can hide a finding nobody
  dismissed.
- **An Ignore on the whole folder covers every layer of the page that lists the same files.**
  A newer file nobody labelled is listed under both a base and a patch from one page ([§2](#a-folder-with-two-identities-still-gets-one-verdict)); dismissed on the winning layer alone, the other wins the re-fold with the very file just ignored, and Ignore looks dead until it is pressed twice.
  So the Updates page's row (`ignoreUpdate`) dates each such layer up to its own newest listed file.
  The update dialog's and History's controls name one layer and act on that layer only.
- **The verdict is kept, not rewritten.** Only `hasUpdate` — the badge — goes quiet.
  The dialog goes on saying what is published, because "there is an update and you dismissed it" and "there is nothing new" are different facts, and someone reopening that dialog is usually there to change their mind.
  Any dismissal, the Updates page's Ignore included, is undone with Stop ignoring in the update dialog or on the History tab of the mod's page, which lists it as an Ignored update ([`library-screen.md`](library-screen.md) §15).
- **The All mods table's Updates column reads it as Up to date.** An update is ignored because it isn't the user's file, a different variant say, so the mod is as up to date as it gets.
  That column is a summary over the whole library; the dialog and the History tab are where the two facts stay apart ([`library-screen.md`](library-screen.md) §16).
- **A finding with no date is never suppressed.** If a dismissal cannot be shown
  to cover it, it does not.
  An installed file taken down, on a page that lists only files released with it, has no newer file to date the finding by, so the dismissal covers up to the newest file the page lists (`UpdateCheck.newestListed`). A file uploaded after that is a newer file, and speaks up again.
- **It is dropped when the folder is rebound** to a different mod, like every
  other field that describes one mod page ([`origin-tracking.md`](origin-tracking.md#3-the-offline-backfill)).
- **Taking a file below the newest listed writes one too.** The files above the
  pick were seen and passed over, so the update's write lands a dismissal at the
  newest date listed, by the same rule as the button; taking the newest listed
  clears it instead. Without this the next check reported the file the user had
  just declined. [`applying-updates.md` §4](applying-updates.md#after-a-successful-update).
  A Browse install follows the same rule against the files its page offers (`GbMod.currentFiles`): a file below the newest one there is the user picking an older file with the newer ones on screen, so its layer is dismissed up to the newest, and the next check does not flag a mod the user has just installed.
  The newest file writes none. It is per layer, so a patch installed from Browse dismisses on its own layer only, and it shows on the History tab as an Ignored update with Stop ignoring like any other ([`marketplace.md`](marketplace.md) §5).
- **"Patch added" writes one on the base layer.** An update run that puts a patch-shaped file on top of the mod it was for leaves the base layer's own file as it was, so the base would list the same files as newer; the run dates that layer up to the newest file the check listed, the value Ignore writes, even when the file taken is the newest listed ([`update-runs.md`](update-runs.md) §6). The placed file is never offered to the base anyway, since another layer of the folder records it, and a base file published after the dismissal speaks up again (`test/update_check_test.dart`). A patch put into a different mod writes nothing on the mod the update was for, which keeps its update.

It is deliberately **not** `tracking: "off"`. That answer says the mod is not
from GameBanana at all and silences it forever; this one keeps the mod tracked
and keeps the next release loud.

---

## 5. Checking the whole library

`services/bulk_update_check.dart`, driven from the All mods table's **Check all for updates** ([`library-screen.md`](library-screen.md) §16).
It runs **only when pressed** — with one opt-in exception, [§5.1](#51-checking-at-startup), which is off by default.
The same pass over only the ticked mods is the table's selection bar's **Check for updates**.

It runs in **two phases**. Phase one is `Mod/Multi`, which fetches many mods'
chosen fields in one request, so an 80-mod library is two requests rather than
eighty. Phase two fetches `Mod/<id>/Updates` — one request *per mod*, which
would undo everything phase one buys if it ran across the library, so it runs
**only for the mods that flagged**. A release group can only turn a flag off, so
that is exactly where it can do any work; a feed that fails to load leaves the
phase-one verdict standing rather than reporting an error.

Note what "flagged" counts: the mods flagged by phase one, **before** the
refinement, not the ones left flagged after it. On a real 17-mod library that is
four mods — of which two survived — so four extra requests rather than
seventeen.

Three properties of `Mod/Multi` shape the pass, all documented in
[`gamebanana-api.md`](gamebanana-api.md#bulk--modmulti):

- **`_aFiles` there is the union of current and archived files**, where a profile
  splits them. `GbMod.currentFiles` reads `_bIsArchived` rather than the key, so
  the same comparator serves both response shapes. Getting this wrong would make
  every mod on the bulk path look up to date.
- **`_aArchivedFiles` is not a requestable property**, which costs nothing given
  the above.
- **One unknown id fails the whole batch** with a `400`, naming only the first
  offender.

That last point is the interesting one, because most ids in a legacy library are
`inferred` — parsed out of a `source_url` somebody typed. A wrong paste or a mod
since deleted would otherwise report the other forty-nine as unreachable. So a
`_csvRowIds` error **halves the batch and retries**, down to single ids; an id
that fails alone is `sourceGone`, which is an answer rather than a failure. The
cost is about `2·log₂(n)` extra requests per bad id.

The guard that keeps that bounded: if `_aErrorData` names any field **other**
than `_csvRowIds`, our url is wrong rather than an id — every subset would fail
identically — so the pass aborts immediately instead of spending a hundred
requests to learn what the first one said. A network error is likewise never
split: an outage repeats for every half, and the honest answer is "we could not
look".

**"We could not look" is tracked separately from every verdict.** Mods the pass
never answered — an outage, an abort, a batch it never reached — come back in
`failed`, and the summary says so. "No updates" and "no updates among the mods we
could actually reach" are different statements, and reporting the second as the
first turns a network failure into false reassurance across a whole library. A
folder any of whose *layers* could not be reached is in `failed` too: it still gets
a verdict, which refuses to claim clean without the missing part, but half an answer
is not an answer.

### A mixed folder is two requests and one answer

A folder is listed under **every** mod id in its stack, once per id, so every page is fetched once, a page that is both its base and a patch on it included.
Two consequences shape the pass:

- **Nothing is folded as records arrive.** The ids can land in different batches,
  and folding on arrival writes one layer's verdict and then overwrites it with
  another's — whichever came last silently becoming the folder's whole answer,
  computed by comparing one mod's record against another mod's page. Every record
  is banked first; each folder is folded once afterwards.
- **A check's report counts folders, `requests` counts pages.** The user counts cards and rows, so a number that says how much a check did counts folders, never more work than they can see.

A page the server says does not exist is banked as a record flagged missing rather
than short-circuited to a verdict, so a *layer* whose page has gone reads as
`sourceGone` instead of collapsing into "never asked".

Phase two asks the feed of **the identity that produced the finding**
(`subject`'s page), which for a mixed folder is frequently not its primary — groups
refine one mod's verdict, and the patch's grouping says nothing about the base mod's
files. The result is re-**folded** rather than patched in: if the groups withdraw the
finding the folder was reporting, the folder falls back to what its other identity
said.

**Cost, measured against a real 17-mod library** (16 distinct mod ids, all
tracked): **five requests, 226 ms** warm — one `Mod/Multi` plus one release feed
for each of four mods flagged by phase one. A cold first run of phase one alone
was 982 ms. There is no progress UI and none is warranted; the button shows it working while it runs, once it has run 200 ms, and ignores a press.
Injecting one dead mod id into that same library — the wrong-paste case — cost
**9 requests and 1490 ms**, and every other mod still got a real verdict where
without the halving all seventeen would have been reported unreachable.

That library also shows what the verdicts look like on real data: 15 up to date,
0 confirmed updates, and **2 `possiblyOutdated`** — the two described in
[§3](#where-this-stops-and-why-it-stops-there). Neither reads as "an update is
available", which is
the distinction the two outcomes exist to make. Four mods flagged before the
release-group and same-version suppressions and two after, which is the whole
argument for phase two.

**The records it fetched come back with the verdicts**, in `BulkUpdateCheckOutcome.records`, and that is what lets the results screen double as the bulk **resolution** screen ([`origin-tracking.md` §7](origin-tracking.md#7-the-bulk-resolution-pass)).
Every question resolution asks — which file of this mod do you have, is this really your mod — is answered by the same response the verdicts came from.
So folding the two together costs no request, and the two halves of one screen cannot describe different states of the same mod page.

**Scope: the whole library, not the current view.** This is a deliberate departure from where the bulk "assume current" action gets its list ([`origin-tracking.md` §6](origin-tracking.md#6-assume-current-in-bulk)).
Both follow the same rule — *a bulk control must act on the set the user can see* — but the stake differs.
"Assume current" rewrites sidecars, so it takes only the ticked mods the table shows and lists each one before it writes.
A check writes nothing; its only effect is badges, and badges are drawn on every character and every row, so scoping it to a view would leave the rest looking checked-and-clean.

**A check of the ticked mods is the narrower door, and it does less.** It checks only the ticked mods the table shows, reports its outcome as a notification, and never opens the results screen below, which is about the whole library and opens after a whole-library check or from the Updates page.
Its pages are kept for display (`fetchedModPagesProvider`) and add no record to the check's, which the results screen reads as "the library was checked".
A record the check already holds is refreshed with a page fetched since, this check's or any other fetch's, unless that page is older by its newest file or its last update (`keepModPages`); a page already in `fetchedModPagesProvider` is kept over an older one the same way. A mod's page and the update dialog read through the 10-minute response cache, which the whole check bypasses, so a page fetched after the check can still be the older one, and replacing the record with it would show the old file under the update badge.
It also leaves the table's "updates checked <ago>" alone, since that line says the whole library was checked; only a whole-library pass that ran to the end sets it, the startup check included.

### 5.1 Checking at startup

`update_check_on_launch` (`docs/configuration.md`), surfaced in the Settings
tab's **Updates** section and **off by default**. Turned on, the same pass above
runs once per session as soon as the library has been scanned.

**Off by default is what keeps the rule above true.** "No network on launch" is
not softened for anyone who has not asked; it is opted out of, by someone who
read a switch that says so. The setting's description states the cost — it
contacts GameBanana at startup — rather than the benefit, because that is the
half a user might object to.

**It checks; it never installs.** The switch says *check* and never *update*,
and its description says so a second time in a sentence. Applying an update is
not automated in this app at all, and that is a rejected design rather than an
unbuilt one — [`applying-updates.md` §7](applying-updates.md#automatic-updating--considered-and-refused).
A control a user could read as consenting to automatic installs would be
promising something that does not exist.

Four decisions, all in `services/launch_update_check.dart` (pure) and
`screens/components/launch_update_check_host.dart`:

- **It waits for the library, not for a timer.** The plan is derived from the
  scan `ModsScreen` runs on the way in, so it is empty until that lands — and
  empty forever for a library with no tracked mods. The first plan with
  anything checkable in it is the signal, which is why there is no "has the
  scan finished" condition and no special case for an unconfigured mods path.
- **Once per session, not once per scan.** A favourite, an import, a rename and
  a resolve each rebuild the plan; without the guard an ordinary afternoon
  issues the batch a dozen times. The flag is set *before* the first await, so
  two passes cannot overlap and race their results into one map.
  **The startup moment ends whether or not a check ran**, which is why
  `launchCheckAction` returns three states rather than a bool: `wait`, `close`,
  `run`. Switching the setting on mid-session must not fire a pass on the next
  rescan — the switch says *when the app starts*, and the next start is when it
  takes effect. An **unscanned** library does not close the moment, though, or
  the commonest ordering there is — the host mounts, the scan lands a moment
  later — would skip the check every time.
- **It speaks only when it found updates.** Two silences, and neither is an oversight. A "nothing new" card on every launch is noise nobody asked for, and the badges carry that answer anyway.
  A "couldn't reach N mods" card on every offline start is what gets the setting switched off — and it does not break §5's rule that *"no updates"* and *"no updates among the mods we could reach"* are different statements, because a silent pass asserts **neither**.
  The manual check is still the loud one and is one click away. A pass that found updates *and* failed reports the updates: that is the actionable half.
  The card's body says the check happened *at startup*, since a notification nobody pressed for has to explain its own presence. It is an Update card with **Review**, which opens the Updates page.
- **It never opens the resolution screen.** The manual check does when there is something to sort out ([§6](#the-results-screen)); a modal thrown over an app the user has just opened is exactly the interruption that arrangement exists to avoid.
  The screen stays reachable from the Updates page's Pick the files one by one and Sort out tracking…, and rebuilds itself from the records this pass leaves behind, so it costs no second request.

**It is hosted above the page switcher**, beside `DownloadQueueHost`, because nobody pressed anything to start it and it outlives whatever the user does next.
The pages are keyed `AnimatedSwitcher` children with no keep-alive, so a pass owned by the Library page would die the moment the user looked at the marketplace.
Unlike the download host it raises no dialog, so it does not need to sit below the `Navigator`.

**The manual check lives above the page switcher too**, in `LibraryActionsHost`, for the same reason ([`library-screen.md`](library-screen.md) §8).
The two share `libraryCheckRunningProvider`: whichever pass is running, the other does not start.

**Both save the titles of the pages they fetched** on each download they name (`ModDownload.name`, `rememberDownloadNamesFrom`), before the results screen opens. The update dialog's own check does the same for its mod.
Only a title that differs is written, so a pass with nothing new touches no file. Why a title is saved at all is in [`origin-tracking.md` §10](origin-tracking.md#where-it-is-shown).

**Both surfaces run the same code.** `services/update_check_run.dart` holds the
request (including the cache bypass, for the reason the marketplace's refresh
button has one) and the merge rule — *merge, never replace*, since a per-mod
check the user ran on a mod this pass could not reach is still the best answer
available for it. Two copies of that would be wrong in a way nobody notices.

**A folder whose tracking changed while the pass ran keeps what it has** (`UpdateCheckStart.changedSince`). An Ignore, an update, a marking or its Undo, the tracking screen, a patch taken out or put into a mod, and the update dialog's own check can all write a folder or its verdict while a pass is out, and the pass's answer was worked out from the block as it was; merged, it would bring back the update just ignored or the verdict just taken back.
A folder is left out of the merge when:
- a write on it was running when the pass started, started after it did, or is still running (`modWritesStartedProvider` and `modWritesInProgressProvider`, both kept by `whileWritingMod`). This catches a write that has ended but whose rescan hasn't landed, which neither of the next two can see. Every tracking write above goes through `whileWritingMod` for this reason;
- its session verdict was set or dropped since the pass started, as the update dialog's own check does without writing anything;
- its tracking on the last scan differs from what the pass started with, which catches a write made some other way once its rescan has landed;
- or it is gone.

One case is left: a write that ended just before the pass started, whose rescan lands only after the pass's results. The pass started from the block before the write, and nothing above tells. Its window is a library scan, which is local and usually done long before a pass's requests come back.
So nothing has to be disabled while a check runs to protect its results: Ignore, Undo and Update stay on, and only the controls that would start a second pass are off, except the check button that started the pass, which shows it working and ignores a press. A folder left out reads what its write left it; the next check answers it.

---

## 6. Where a result lives, and what it looks like

**Session-scoped and deliberately not persisted.** A verdict restored from disk
would be an assertion about a mod page nobody has looked at since, on a surface
whose whole job is to say what is true now. Emptying on restart costs one press
and cannot be stale — and for anyone who has turned on
[§5.1](#51-checking-at-startup) it costs not even that, since the badges are
filled in by a fresh pass rather than by a remembered one. That is the fix for
"the feature looks off until you find the button", and it is the *only*
acceptable one: caching the verdict would buy the same appearance by asserting
something nobody has checked. It is keyed by mod folder id, which is also the rename key —
so renaming a mod orphans its verdict until the next check, which is the correct
way round.

### The card

The library card's status badge renders **one** state, and `modSlotStatus()` folds the origin block and the verdict together so precedence is a single decision in a single place.
An update beats every origin state: the two overlap exactly where it matters (a mod tracked by date only can be flagged possibly-outdated, a mod with no recorded version can still be identified by a banked hash), and "something newer is published" is the newer and more actionable fact.
The origin state it replaces is one click away in the same dialog.

Amber, the one colour the card keeps for an update; blue is tracking and asks for something else ([`library-screen.md`](library-screen.md) §6).
The badge reads "Newer file" for `updateAvailable` and "Maybe newer" for `possiblyOutdated`, keyed on the outcome.
`isGuess` changes the **tooltip**, not the badge: a clean outcome resting on a guess stays a clean outcome, and the sentence says how sure it is.

`tracking: "off"` never shows an update: the card shows "Local" and nothing else.
The check cannot produce a verdict for it, so this is belt and braces — but the promise attached to "not from GameBanana / it's my own" is permanence.

A `sourceGone` verdict is not written to the mod's sidecar.
The page's own flags are read on every check, so a page that comes back is checked as if it had never gone.

**The All mods table's Updates column is not the card.** It shows the verdict wherever the mod could be checked, Up to date, Not on GameBanana and Couldn't check included, and the tracking prompt where it couldn't: Which file? stays the prompt even beside an update, and an ignored update reads Up to date ([`library-screen.md`](library-screen.md) §16).

The "needs attention" filter deliberately does **not** count updates. It answers
"what have I not dealt with", which is a property of the sidecar; folding in a
network result would make its count change whenever a check ran.

### The results screen

A whole-library check reports through **one** of two surfaces, and which one is
decided by whether the pass turned up anything the user could act on beyond the
badges:

| the pass found | shows |
|---|---|
| nothing to resolve | the summary as a notification |
| mods whose origin can be sorted out | the results screen, which states the summary itself |

The summary is an Update card with **Review**, which opens the Updates page, when the pass found newer files; a warning when it found none and some mods could not be reached; and a note when it found none among every mod it checked.

On a fully sorted-out library a modal would stand between the user and the badges
they pressed the button to see; when there are questions, raising a notification
*behind* the dialog would be two reports of one press, which is how a user ends up
reading neither.

**Auto-opening is not the only way in**: a screen reachable only as a side effect of a check can be seen once and, if dismissed, not again.
**Pick the files one by one** and **Sort out tracking…** on the Updates page (below) reopen it from the records the check left behind.

The screen itself belongs to origin tracking rather than to this document, because
what it writes is origin data:
[`origin-tracking.md` §7](origin-tracking.md#7-the-bulk-resolution-pass).

### Where the controls live

The All mods table and the Updates page hold the check's controls: **Check all for updates** in the header of both, **Check for updates** in the table's selection bar for the ticked mods ([`library-screen.md`](library-screen.md) §16), and on the Updates page **Check them now** for the mods just marked as current and **Pick the files one by one** and **Sort out tracking…**, which open the tracking screen on demand ([`library-screen.md`](library-screen.md) §17).
The Updates page lists what the last check found, each with the file you have and the newer one. The **Updates** chips filter to the same set: the table's, the one above a character's mods and the one in the character list ([`library-screen.md`](library-screen.md) §7).
What follows are the rules that belong to the check.

**Two scopes meet here, deliberately.** The *check* covers the whole library, because its badges are drawn on every character.
The grid's *Updates filter* covers the character on screen, because that is all it can narrow; the character list's Updates chip is how the characters with an update are found, and the table's Updates filter lists every mod with one.

**The character view's Updates filters switch themselves off when the library has no updates left**; the All mods table's stays on and says nothing matches. Ignoring the last flagged mod would otherwise leave the grid filtered to nothing, with a control the user has to work out they need to press.
That is keyed on the **library**, not on the character's own count: on that count the filter would switch off whenever the user looked at someone with no updates of their own.
So on such a character the grid *is* empty, the filter stands, and the chip stays to be switched off by hand.

**The Updates chips show no number until a check has run.** "0 updates" and "not checked" are different claims, and a zero before any check would make the first one.

### The dialog

One dialog serves both entry points — the context menu's "check for updates", which arrives with nothing on record, and the card's amber badge, which arrives with a verdict from the last pass.
The only difference is whether a request is made on open, so they are not two dialogs.

A save in the resolve dialog drops that mod's stored verdict, so its dialog arrives with nothing on record and checks on open rather than answering about the origin block as it was.
The bulk resolution screen's Apply does the same for each mod it writes, except a verdict that found an update: that screen never rebinds a folder, so the update is still about the right page ([`origin-tracking.md` §7](origin-tracking.md#7-the-bulk-resolution-pass)).

**A per-mod check asks `Mod/Multi` for one id, not `Mod/<id>/ProfilePage`** —
`fetchModRecord` in `update_check_run.dart`, with the same `updateCheckProperties`
the whole-library pass sends. That the two paths share one property list is the
point rather than a tidiness win: the comparator reads six fields off a `GbMod`,
and a list that drifted would let the card badge and the dialog give one mod two
different verdicts, with neither surface looking wrong on its own. It is also a
quarter of the bytes — measured live, 7.7 KB against 31 KB for one mod and 11 KB
against 48 KB for one with a long description — because a profile carries a
gallery, HTML prose, credits, licence text and requirements that no comparator can
use.

The two resolve dialogs read the mod through the same `fetchModRecord`, so they make this request too and share its cache entry: opening the resolve dialog and then this one, or the other way round, within ten minutes fetches the record once.
What they need from it is the name, the creation date and the file list, which the record carries whole ([`origin-tracking.md` §5](origin-tracking.md#5-the-resolve-dialog)).

**`Mod/<id>/DownloadPage` is cheaper on paper and cannot serve this**, which is worth stating because it is the obvious choice.
It returns the two file lists plus `_bIsTrashed` / `_bIsWithheld` and nothing else, so four of the six fields are missing or partial: without `_tsDateAdded` and `_tsDateUpdated` a date-only verdict ([§3](#when-only-a-date-is-known)) loses both its sanity floor and its last fallback, which makes it *wrong* rather than quieter; `_bIsObsolete` silently leaves every verdict; and `_bIsPrivate` is one of the three flags `sourceGone` is read from.
`Mod/Multi` is smaller than it anyway — 7.7 KB against 8.1 KB — since it sends no licence or submitter instructions.

**A folder holding two downloads gets a full report each.** Not a verdict plus a
summary of the other one: a check is about *the mods in a folder*, both are in scope,
so both get the whole treatment — a header naming the layer with a Mod or Patch badge, its verdict, the "You have" box, the file list
where there is a choice, and their own Ignore and Update. A
block per download, separated by a rule, ordered mod then patch; the dialog's own footer is then only Close.

Anything less answers a different question for the second mod than it answered for
the first. Before this, a download was named at all only when it **won** the fold, so
a folder holding a patch and reported *up to date* said nothing about the patch —
indistinguishable from a folder holding one mod.

Three things this rests on:

- **`UpdateCheck.layers` holds every layer's own verdict, the winner included.**
  Under the shape this replaced, the fold discarded exactly one — the primary's —
  so the single folder whose *patch* had the update was the one that could say
  nothing about the mod it patched, and a `folderOwn` field existed to carry it
  back. A stack has no privileged entry, so the field is gone and the section list
  is a plain lookup.
- **Everything per-download is keyed by layer** — which file the user picked, what Ignore and Update act on.
  One shared "chosen file" would let a choice made for the patch install the mod it patches, and a mod id would do the same for a base and a patch from one page.
- **Two layers of one page each name their file** under the page's name: the filename, with the variant text in grey beneath ([§7](#7-how-a-file-is-named)).
- **Actions live in the section, not the action bar.** Two subjects cannot share one
  Update button: it would have to pick a mod on the user's behalf, and picking wrong
  writes another mod's archive over this folder. A **folder with one download is
  untouched** and keeps its buttons where they have always been — introducing
  per-section controls for a single subject would move a button for no reason.

Dismissing from a section re-runs the fold rather than flipping the folder's verdict,
because with two downloads a dismissal changes which one wins: waving away the
patch's update on a folder whose mod also has one must leave the mod's finding
standing.

**Sections are in stack order, bottom-most first** — the order the files themselves
go on disk, and the same order the details and resolve dialogs list them in
([`origin-tracking.md` §10](origin-tracking.md#where-it-is-shown), whose patch
marker this shares). No ranking is applied and none is needed: a stack records the
order, so nothing here has to work out which download is which.

**One id per request, not one request per folder.** A batch is all-or-nothing, so
folding one layer's id in with another's would let a layer whose page has been
deleted fail the whole folder's check — where the rule is that an unreachable layer
is left out and the folder is simply not called clean
([§2](#a-folder-with-two-identities-still-gets-one-verdict)). Recovering inside a
batch is the halving the bulk pass does, and it is not worth it for the two or
three ids a folder has.

It states both sides of the comparison as a **filename with the author's own
words underneath** — `v74.zip` over a greyed `7.4 · Main file`, against `v77.zip`
over `7.7 · Main file`. Those two rows sit directly above one another and are
frequently the same variant, so the version has to be there or the before and
after render identically with the date as the only difference.

That naming rule is shared by every surface that shows a file — see
[§7](#7-how-a-file-is-named).

**The "Update" button is the primary action, and it is the only control in this
feature that touches a live install.** It puts the file the list marks in the download queue as a job of an update run, which writes it over the mod folder, and closes the dialog —
see [`update-runs.md`](update-runs.md) §9 for the run of one and [`applying-updates.md`](applying-updates.md) for the mechanism, the snapshot and the standard facts the dialog states beside the button.

Two rules about *when* it appears, and both are about not guessing on the user's
behalf:

- **Only where a file could actually be named.** With the installed file gone
  from the page and nothing identifiably its successor, the check reports the
  finding and names nothing; the honest offer there is the mod page, not a guess
  installed over a live mod.
- **An ignored update is still installable.** The user waved the badge away, not
  the file, and this dialog is where they come to change their mind.

A verdict about a mod the folder does not record is refused by the write, so its files are listed and there is no Update button, rather than one that could never be pressed.

The chip on a row the user chose says `your choice` rather than
`matches your variant` or `newest published` — those are the app's grounds for
its own pick, and reusing them for the user's would be taking credit for a
decision it did not make.

**There is no "check again", and a retry appears only after a failure.** The
dialog has two entry points and neither leaves anything to press: arriving from
a card badge the bulk pass has just answered, so re-asking spends a request to
redraw the same sentence; arriving with nothing on record it checks on the way
in. A check that *failed* is the one state where pressing something helps, and
without it the only way back is closing and reopening — so the retry sits
**inline with the error message**, not in the action bar, which already carries
up to three buttons in every other state.

That retry bypasses the client's response cache, for the reason the marketplace's refresh button does: a re-check answerable from a ten-minute-old copy is a control that sometimes cannot do its one job, with no way for the user to tell which press was which.
Re-checking the whole library, cache and all, is the job of the All mods table's Check all for updates.

**Ignore and its undo live here.** Ignore is in the dialog and on the Updates page's Newer files rows ([`library-screen.md`](library-screen.md) §17), both of which show the file you have beside the newer one, so an update is read before it is waved away; it is never on a card or a badge, where it would dismiss something the user has not read.
It writes to the sidecar, so the dialog reports back whether it wrote anything and the mods screen rescans on the way out; the status slot is drawn from `ModInfo.origin`, which only a scan re-reads. See [§4](#4-dismissing-an-update) for what it stores and why it is a date.
The report is the same however the dialog closes, by a button, Escape or a click outside, and comes once every write it started has ended (`ModUpdateWrites`): closed while Ignore's write is still running, the rescan waits for that write rather than reading the folder before it.
The verdict is re-folded when the write ends through the app's container, not the dialog's, so a dialog closed mid-write still leaves the badge reading as ignored.
The titles this dialog's check saves on the folder's downloads are written inside `whileWritingMod` too, so a check running on that folder sees the write like any other. The titles the library-wide checks and a mod page's fetch save are not, and skip a folder that is being written.

The undo is also on the History tab of the mod's page
([`library-screen.md`](library-screen.md) §15): taking a dismissal back only
brings the badge back, so it needs no finding read first. It re-folds the
session's verdict with the same `refoldDismissal` the dialog uses, so the badge
speaks up without another check.

**A folder of one download collapses to "Update ignored" when Ignore is pressed in the dialog**: the title, what stopped showing as an update (the files ignored count, and "anything uploaded after them will" still does), and Undo and Done in the footer.
The dialog stays open, and Undo opens the files again with the pick cleared.
A mod that was already ignored when the dialog opened does not collapse: it shows the same files with a line saying so, **Stop ignoring it** in the footer's place of Ignore, and Update still on.
The words never say the ignored files are "never offered again": they stay installable from here, and only a newer file brings the mark back.

The button's label, "Ignore", is worth guarding against "Not now", which would read as a deferral; this is not one, and **Later** beside it is the way out that writes nothing. An ignore lasts until the author publishes something newer.

**A verdict with nothing to install has no list.** Up to date, not tracked, version unknown, tracking off, the page gone: the title says which, hints under it say what to do, the file the mod holds is in a "You have" box when one is known, and the footer offers Open mod page and Close.

**The flag is flipped on the verdict already in hand, never re-derived from a mod page**, and that matters more than it looks.
Opened from a card badge this dialog fetches nothing — the bulk pass already answered — so re-folding would produce null, and a write that *succeeded* would leave the dialog, the card badge and the Updates count all showing the state before the dismissal.
The button would look dead with nothing thrown, and only the entry point that fetches a record would show it working.

**The latest update post — what the author says changed — sits under the file list** when one says something and is newer than the file you have: the same card the mod page's History tab shows (`LatestUpdatePost`), with the link "Open the mod page to compare screenshots" in place of its source line.
There is no per-release list and no release-name chip; the History tab and the mod page carry the rest of the feed.
Two shapes, and they are complementary rather than
alternatives: `_aChangeLog` is a categorised bullet list and `_sText` is prose,
and captured feeds carry each without the other. The prose is HTML and goes
through the same `htmlToMarkdown` a mod page's description does.

`_aChangeLog` is **the one object in this API whose keys are not
Hungarian-prefixed** — bare `text` and `cat`, not `_sText` / `_sCat`. Reading them
the usual way yields an empty changelog for every mod, silently; that is exactly
how the `_aTags` two-shape bug went unnoticed, so it is pinned by a fixture test.

The post is **fetched when the dialog opens on a verdict with an update**: one `modUpdates` request, which the client caches for ten minutes.
When the dialog checked on the way in, the feed was already fetched for [`ReleaseGroups`](#where-this-stops-and-why-it-stops-there) and nothing more is asked.
A feed that does not load leaves the card out and the verdict as it is; a mod with no post that says anything shows the link alone.

Scoping it to posts newer than the installed file is the point: a mod with
forty update posts is not offering to tell you about all of them, it is offering
to tell you what you would be getting. With no date to compare against — an
`assumed_latest` install, or a page whose files carry none — the newest post is
shown rather than nothing. The reverse does not hold: a post with no date of its own cannot be shown to be newer than a file that has one, so it is left out rather than shown as news.
In a folder with a patch each layer that has a finding carries its own page's post and the link, once per page when two layers share one, and the posts of every page the folder's layers come from are fetched on open.

### One file gets a line; several get a list

When more than one file has been published since the installed one, the dialog
shows **all of them**, newest first, instead of naming the winner. That is not a
courtesy — it is the honest shape for the mods this feature actually meets. A
ZZZ mod routinely ships an SFW and an NSFW build in one release, and the choice
the check has to make is exactly the one the *user* is best placed to make: they
know which variant they installed and why.

The row the check would pick carries a chip saying **on what grounds**, and the
two grounds are very different:

- **`matches your variant`** — a real match on the author's own label
  (`SFW Variants Only` → `SFW Variants Only`). This beats recency: where a mod
  publishes an SFW and an NSFW build minutes apart, the SFW successor is marked
  even though the NSFW file is newer.
- **`newest published`** — the fallback, used when labels drift between
  releases. It may well be somebody else's variant. Rendering the two
  identically would hide precisely the case that needs a human.

`UpdateCheck.newerFiles` carries the list and is already filtered by every
suppression, so a co-released sibling or a file stamped with the installed
version never appears in it. When the installed file is archived or gone, files
published before it are left out too, by its date on the page or the one recorded
at install; with only such files left, they are all listed. On the `assumed_latest` path every file published
since the baseline is listed and none is marked, because nothing there knows
which file is installed.

Two behaviours worth knowing, both pinned by tests:

- **An old ignore never carries forward.** Having ignored the previous NSFW
  build does not silence the next release, because the dismissal is a date.
- **A superseded install with no matching successor names nothing.** The verdict
  is still `updateAvailable` — the installed file is archived, which is a fact —
  but the candidate is null and the list is the answer.

**The rows are a radio group, and the pick is what Update installs.**
The row the check would pick starts selected with its chip, so Update is on at once; a tap moves the pick and the chip reads `your choice`.
With several files and no candidate nothing starts selected and Update waits for a tap: guesses inform, they never drive.
The file the Update button writes goes through the same flow as every other update ([`applying-updates.md`](applying-updates.md)); the link to the mod page opens the in-app Browse page of the mod, for screenshots.

### The other mods from the same archive

One archive can have installed several mods, and picking them together in the Update N list writes all of them from a single download —
that write and its rules are [`applying-updates.md` §4](applying-updates.md#one-archive-several-mods-one-download).
This dialog's Update writes only the mod it is about. What belongs *here* is the one line it carries about the others:
*"2 other mods came from the same archive as this one. This updates only this mod; updating them together from the Updates page downloads the file once."*

**It promises nothing about those mods**, and cannot. Whether each one's folder
still matches this archive is a question about the archive, which is not
downloaded yet. What this line *can* say exactly is who is in the group and who
already holds the file being installed, because both are on record.

The count is screened offline on the rule the group's preview uses: a matching
`ingest.sibling_group`, a stack that puts this download at the bottom, and a
recorded file id that is not already this one.

**Two gates keep it free, both about not paying for a folder walk over the whole library.** No sibling group is the case for every mod that predates the origin block, so the field being absent ends it rather than starting a scan — and no finding means there is no Update button for the line to sit beside, so an up-to-date mod that *is* in a group does not pay for it either.
The library is read from disk when the dialog opens rather than off `libraryProvider`, for the freshness rule in [`../mod_manager_flutter/CLAUDE.md`](../mod_manager_flutter/CLAUDE.md)'s State section.
The provider holds what the last scan found, and this dialog is reachable from a card the marketplace has just installed, before anything has invalidated that scan: the sibling the line looks for is the mod that came out of the same archive, the one most likely to be missing from it (`test/modal_freshness_test.dart`).

---

## 7. How a file is named

Every surface that lists a GameBanana file — the marketplace detail view, the
resolve dialog's picker, the update dialog's "You have" box and its file list —
names it the same way, from two pure helpers in
`services/gamebanana/file_selection.dart`:

```
v77.zip                                     ← fileDisplayName: the filename
7.7 · Main file · uploaded 2026-06-19       ← fileDisplayDetail plus the date, greyed
```

**The upload date joins the greyed line rather than the title.** It used to be
appended to the filename with a dash, and `v77.zip — 2026-06-19` reads as a file
called that. It is a fact *about* the file, the same kind as its version, and on the
rows where the author's labels are identical — which is the common shape of an
update — it is the only thing telling the two apart, so it has to be legible as a
date rather than as a suffix.

**The title is the filename, and this reverses an earlier decision.** It used to
lead with `_sDescription`, on the reasoning that the description is what
distinguishes rows in practice — which it often is. But that field is free text,
not a name. A real captured file describes itself as *"Put it in the folder with
the mod (replace it)"*: an instruction, standing where the file's identity
should be, with the filename — the thing actually downloaded, and the only field
guaranteed to exist beside the id — nowhere on screen at all.

So the filename leads, and the author's words go on a greyed line beneath it.
Three rules follow:

- **`fileDisplayDetail` returns null when the author said nothing**, so the
  caller draws no second line rather than an empty one.
- **The version joins the detail, never the title.** `_sVersion` is a free-form
  author string; it identifies a *release*, not a file, and it is routinely
  absent.
- **Neither is ever presented as a version.** `_sDescription` may be `Main
  file`, `white hair ver` or `v3.4`, and the app cannot tell which — the whole
  reason [§1](#1-why-this-is-a-suggestion-system) exists.

The cost, since it is real: a row is three lines rather than two, so fewer fit
the resolve dialog's height-bounded picker and more of it scrolls. That is the
trade that dialog already makes explicitly — anything new in it is paid for by
the list that scrolls, never by the escape hatches beneath, which have nowhere
to go.

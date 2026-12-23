# Importing mods

**Scope:** what happens between a folder or archive being dropped or pasted and the mod being in the library — the order of the questions, the review step that shows each mod's name and character before anything is copied, Keep both, Update it, Turn on after import, and the progress dialog.
What a download from Browse does on the way in is [`marketplace.md`](marketplace.md) §5, and what is written over an installed mod when its author publishes a newer file is [`applying-updates.md`](applying-updates.md). This document stands on both, and Update it is the place they meet.

## 1. The order of the flow

A drop on the Library or the All mods table and Ctrl+V reach one function, and it asks in this order:

1. **Collect.** Every dropped or pasted path that is a folder or a `.zip`, `.7z` or `.rar` archive. A path that is neither is ignored.
2. **Passwords.** Every archive is listed before any is unpacked, and a locked one asks for its password. A password that is not given ends that archive's import.
3. **Unpack.** Every archive is unpacked to a temp directory before any question about it, so the Working card is down before the first question opens.
4. **Already installed.** An archive whose md5 matches a file the library already holds asks whether to install it again. It is a question about the archive, so it comes before anything about the mods in it.
5. **Folders.** Per dropped item, and only for one that holds more than one mod: an archive that unpacked to more than one folder, or a single folder, dragged or unpacked, with no `.ini` ZZMI loads at its top and two or more subfolders that each hold one, which are then what it offers; One mod with every one of those ticked installs the whole folder, the files beside them included. A dragged folder is otherwise one mod, and an item of one mod is not asked about. The question is which folders to install, whether they become separate mods or one, and what each mod is called and filed under, and the answer is about that item alone, so one drop can create a combined mod beside separate ones. Don't install leaves that item out and its archive on the disk; closing the window ends the whole drop. It decides how many mods the next step lists.
6. **Review.** One row per mod about to be created, for every drop ([§2](#2-the-review)).
7. **Patch.** A folder that looks like a patch asks where it goes ([`origin-tracking.md`](origin-tracking.md) §10). A pick that can't take it is refused in the window, and an answer that can't be carried out by then (the picked mod gone, or one the patch matches nothing in or whose matched files it holds twice) reopens the window with the reason. Each mod a patch is answered to go with is then downloaded in its wait window, and one whose file holds the patch's files twice, or gives no folder to write as the mod, reopens the window with the reason. A base the user cancels says nothing, one that fails says so on its own card, and a new mod whose name the library already has is not downloaded and says the name is taken. A drop whose window could not be asked, its screen gone during the scan, leaves the patches out and says so.
8. **Write.** The blocking Importing dialog is up. New mods are copied, then each Update it is written ([§5](#5-update-it)), then each patch with a named base is made into its folder base first, then patches into existing mods.
9. **Turn on**, for the new mods, when the switch is on ([§6](#6-turn-on-after-import)).
10. **Report.**

Nothing is written before step 8. Cancelling at any question deletes the temp directories and leaves the library as it was, and a consumed archive is deleted only once its mod is installed. One whose patch or Update it failed, or was not recorded, stays for another try.

The review comes after the folders question because that answer decides how many rows there are, and before the patch question because the review settles each mod's final name, which the patch question then uses to name it.
A row the user sets to Update it leaves the patch question: the user has said what that folder is for, and asking where it goes as well would give it two answers. A patch with the name of a whole mod can't be set to it ([§3](#3-a-mod-the-user-already-has)).

A download from Browse is not reviewed. The user picked a mod page and a file, so the name comes from the folder the archive holds and the character from the page, unless the folders question says otherwise, and the Library shows the result.

**The folders question also asks each new mod's name and character**, one row per ticked folder, or one for One mod. A name starts as the folder's, and One mod's as the archive's. A character starts as the mod page's for a download, and as the review's guess for a drop.
On a drop the review still follows and starts on these answers: a character the window showed stays through a rename, and where it showed none the review guesses from the name typed. A download has no later step, so the window's answers are what it installs, and a row left alone keeps the page's character.
The window refuses an empty or invalid name and two rows with the same name. For a download it also refuses a name typed there that the library has; a folder's own name that the library has is left to the install, which leaves that folder out and reports it only when nothing is left to install. A name installed this session from the same mod page is the exception: the folder goes in beside it as `Name (variant)`.

## 2. The review

The review is shown for every drop, a single folder with a known character and no clash included. The name and the character are guesses, and without the review the user sees them only once the mod is in the library.
Keeping the step out of the easy case would mean deciding which guesses are good enough to skip, and the dialog is one Enter away when they are right.

A row is the mod that will exist, not the folder that was dropped. A drop of three folders installed separately has three rows; the same three combined into one mod have one, named after the combined mod.

| Part | Rule |
|---|---|
| Source line | The archive's file name or the folder's, and the size of what will be copied in, which is the unpacked folder's for an archive too, so every row is measured the same way. |
| Character | The character chosen in the folders window, when one was. Else the character the user dropped on, when they dropped on one they picked or on one of an agent's tiles other than Everything. Otherwise the app's guess from the name and the archive's name. Otherwise no answer, drawn in the amber needs-a-choice look. Unassigned is an answer. |
| Changes | Only for an agent with members, under the character: the whole agent ("All three") and each member as a row of buttons (`MemberChoice`, as in Edit info), with the reason under it when the name gave the answer or found none, and "Picked by you." after the user's own pick on a row whose name gave none. See below. |
| Name | The folder the mod will be, defaulting to the name given in the folders window, else the dropped folder's name. It follows the rename rules (no `\ / < > : " | ? *`, no leading `.` or `__`, and no name Windows refuses, one ending in a dot or a device's such as `CON` or `nul.old`, on Linux too), checked as the user types. A row that updates an existing mod keeps that mod's name, whatever it is. |

Importing is enabled when every row has a character, every row of an agent with members says what it changes, and no row has an empty, invalid or repeated name. The button names how many mods the press will write, updates included. While it is disabled, a line under the card names the first row that stops it, and how many more do.

**A name clash is library-wide.** The library is flat, so a folder of that name exists whatever character it is filed under, and the check ignores letter case, as the filesystem of the other platform would. Two rows with the same name are told apart the same way, and stop the import until one changes.
Where the filesystem tells `Foo` and `foo` apart and the library holds both, a row matches the folder spelled exactly like it. A name spelled a third way matches neither, rather than one picked at random, and is a new mod.

The guess is drawn as a plain answer the user can change, never locked in. Dropping on a character the user picked is the user saying where, and it replaces the guess.

The guess is `detectCharacter` (`utils/zzz_characters.dart`), tried on the mod's name and then on the archive's. It matches whole words before substrings, and within each an agent's own names and aliases before any member's, longest first. So "Beefier Eldreda" and "Dracie" find Sunbringer through a member's name, while "Dracaene Roxy 2.5" is Roxy's.

**What a mod of an agent with members changes** ([`agent-members.md`](agent-members.md) §5) starts on one answer, in this order:

1. Files let go over one of the agent's tiles other than Everything: that tile's member, or the whole agent for its whole-agent tile, whatever the name says. The tile also gives the character, on a page the user did not pick too ([`library-screen.md`](library-screen.md) §18). Everything is a way of looking rather than a place, so files let go over it are a drop anywhere else on the page.
2. A drop or paste anywhere else on an agent's page: the tab on screen, the same way, when the mod is filed under that agent. On an agent the user picked it always is; on one they did not, the name gives the character, and the tab answers when the name finds this agent. A name that finds another character files the mod there, whatever the tab.
3. On Everything, or anywhere else: the member the name names, with the reason under the row, "Guessed from “Dracie” in the name.".
4. A name that names only the agent leaves no answer. The buttons are drawn in the amber needs-a-choice look with "The name doesn’t say which of them it changes. Pick one, or All three.", and Import waits, saying "Choose what Sunbringer Gala changes to continue". The whole agent is not taken as a default: it would turn off every member's mods once turned on, a choice the user makes rather than the app.

A guessed member holds only while the row is filed under the guessed agent. Picking another character forgets a member the user picked, and coming back to the guessed agent brings the name's guess back. After a pick, a row whose name gave the answer says no reason, since the name is no longer why, and a row whose name gave none says "Picked by you.".
A Keep both row is a new mod, so it starts on the guess like any other; an Update it row starts on the member of the mod it updates ([§5](#5-update-it)).

## 3. A mod the user already has

A row whose name matches a folder in the library says so, with the character it is filed under ("Sunbringer · Eldreda" for an agent with members) and the date it was installed, and offers two answers: **Update it** and **Keep both**. Update it is selected.

That default is the user's decision. The argument against it is that a guess must never drive a write, and a name match is a guess. It is held anyway for three reasons: the user dropped the files and the dialog is the user being present, the dropped mod has the name of the one they have so an update is the likelier intent, and the snapshot taken before the write is the way back. Keep both is one press away and leaves the library as it is.

A mod whose folder is being written at that moment cannot be updated, so the segment is off for that row and the row says why. Keep both still works.

The check is made again when the update starts, since a write can begin on that mod from another screen while the review or the patch question is open, and the copy of the new mods runs first. A row whose mod is busy then is **skipped, not turned into Keep both**: a card names the mod and says the dropped files were not written into it, and the other rows go ahead. Keep both would install the mod under a new name after the user chose Update it, which is a second decision made for them, and the files are one drop away when the other write is done.

**A patch with the name of a whole mod offers neither answer.** Patches are often named after their mod, and Update it would leave that mod with the patch's files alone. The row says it looks like a patch and won't replace the mod, starts on the mod's character, and after Import the patch question asks where it goes, as for any other patch. As a new mod with its base it takes the first free `Name (2)`; the mod's record always calls it by the name in the row.
Whether both are patches is read from their files (`scanPlannedMods`). Where the library's mod is itself a patch with nothing under it, the dropped one is a new version of it, and Update it is offered as usual.

## 4. Keep both

The dropped mod is installed as a second folder named after the first free `Name (2)`, `Name (3)` and so on, free meaning not in the library and not a name another row will take. The row shows the name it will get. The existing mod is not touched.

## 5. Update it

Update it writes the dropped folder into the existing mod's folder, and it is an update in the sense of [`applying-updates.md`](applying-updates.md) §1 and nothing less: the same order, the same refusals, and the same safety argument. The existing mod is **not swapped for the dropped folder**. The folder stays where it is and is rewritten in place.

**What it does, in order:**

1. The mod is turned off for the duration (open file handles only) and put back exactly as it was.
2. **A snapshot of the whole folder is taken.** If it cannot be, nothing is written.
3. **Everything but the sidecar is deleted.** No file is kept because it looks like the user's, none is removed because it looks old, and nothing is overwritten file by file. What the folder holds afterwards is the dropped folder's contents and nothing of the old version, and a hand edit goes with it into the snapshot ([`applying-updates.md`](applying-updates.md) §1).
4. **The dropped folder's contents are copied in.** For a drop of several folders combined into one mod, each goes into a subfolder named after it, as a combined install lays them; two with the same name take `Name`, then `Name (2)`, so neither loses its files. A `.zzz-mod-manager/` inside the dropped folder is never copied, since it would replace the user's own metadata with a stranger's.
5. **A recorded patch is put back** on the new layout, by placement, as for any base update. When the patch is recorded and the placement cannot be settled, nothing is written, because a patch with nowhere to go is not a reason to lose it. When a patch is on the folder and its files are not recorded, it goes with the old version, and the row says so before the write.
6. The mod is turned back on if it was on.

The folder keeps its name, its active link, its favourite, note, character, cover, tags and description. The sidecar's origin block is the one thing that changes ([§5.1](#51-what-the-mod-is-recorded-as-afterwards)). Edit info's key changes are replaced with the author's, as after any update.

**The layout is the user's answer, not a replay.** An update from a download replays the layout recorded at install because there is an archive to compare it with and the user has already answered that question once. A dropped folder has nothing to compare: it is the mod, as the folders step and the drop itself established. So the mapping is built from the review rather than from the recorded `ingest`, and the record is rewritten to match it, so a later update from GameBanana replays what was just written.

Update it takes the existing mod's character, and for an agent with members what it changes, and the row shows both. The pill and the Changes buttons move the mod only if the user changes them, after the update is written. A guess from the dropped name never moves a mod the user filed somewhere else.
A move to another character switches nothing, as a card dropped on a row of the character list does. A move inside its agent, to another member or the whole agent, is turning it on there when it is on ([`agent-members.md`](agent-members.md) §6.2): it runs as dropping its card on a tile does ([`library-screen.md`](library-screen.md) §18), the popup asking first where that needs it, over the Importing dialog. Cancel keeps the member it had, and the update has landed either way. With the page gone by then, a move that would ask keeps the member too.

### 5.1 What the mod is recorded as afterwards

The origin block says which remote mod the folder is and which of its files. The wipe changes which bytes are in the folder and nothing about which mod page the user said it belongs to, so the two kinds of fact are treated differently.

| Kept | Why |
|---|---|
| The layers of the stack, their mod ids, confidences and names | The identity was confirmed by the user or by a download, and a local update is no evidence against it. Dropping it would also stop the update check for a mod the user has tracked, and lose the patch layers that make a mixed folder rebuildable. |
| `tracking`, including Local | The user's own statement. |
| `updates_dismissed_until` | A statement about what the remote has published, which an update from a disk does not change. |
| Each patch layer's record, rewritten with where its files are now | As for any base update. |

| Cleared | Why |
|---|---|
| The base layer's `file_id`, `version`, `version_label`, `file_name` and `file_uploaded_at`, its version confidence back to `unknown`, and `baseline_remote_date` | They describe the old bytes. Left in place they claim the folder holds a file it no longer holds. |
| The base layer's `archive_md5`, replaced by the dropped archive's when there was one | The old hash is a fact about an archive that is no longer what is in the folder. |
| `ingest.sibling_group` | The folder is no longer a member of the archive that installed it, and a group update would write that archive's folder over it. |

| Rewritten | |
|---|---|
| `provenance` | `imported_archive` or `imported_folder` for what was dropped, since the bytes in the folder now came from there. |
| `installed_at` | Now, observed, so not a proxy. |
| The base layer's `files` | What the copy wrote. |
| `ingest` | The layout just written. |

So a tracked mod that was on a known GameBanana file comes out as a mod on that page with no file on record, which the card shows as **Which file?** and the tracking screen answers like any other. A dropped archive's md5 is kept on the layer, so when the user opens that screen a file whose published checksum matches is found by the hash, as for any imported archive: a matching key, never a claim that the files are intact.
An untracked mod comes out as an untracked mod that was imported now.

A local update is never recorded as a tracked file. The app never decides which published file a dropped folder is from its name or the version in it, because a guess recorded as a file id would make the next check report a wrong verdict in a plain voice.

### 5.2 What was rejected

- **Leaving the record as it was.** The card would go on saying the mod is on a file it no longer holds, and an update the user has just taken by hand would be reported as outstanding, or its absence as certain.
- **Keeping the file as it was and marking it `inferred`.** A name that matches is not the evidence that a file id needs, and an `inferred` file is still offered Reinstall, which would write the old file over what the user just dropped.
- **Clearing the whole origin block.** It is the simplest, and it loses the identity the user confirmed, the update check for that mod and the patch layers, to record nothing the folder could not equally say with the identity kept.
- **Writing only the files that share a name.** It is a merge: files the new version dropped would stay and load beside their successors, which is what the wipe exists to prevent ([`applying-updates.md`](applying-updates.md) §1).
- **Keep both as the preselected answer.** It is safer, and the user decided otherwise ([§3](#3-a-mod-the-user-already-has)).

## 6. Turn on after import

A switch in the review's footer, off until the user turns it on and remembered after that (`import_turn_on_after` in `config.json`, [`configuration.md`](configuration.md)). It applies to the mods the import **created**, Keep both's included. A mod that was updated is put back as it was, on or off, since turning it off was never the user's wish.

The new mods are turned on one by one the way the Library's switch does it, so One at a time applies to them, a mod that would turn off a mod covering other members of an agent asks first, Cancel leaving it off ([`library-screen.md`](library-screen.md) §10), and a shader refusal or a network-link refusal is reported as it is there. A mod that cannot be turned on stays imported and off, and a warning names it.

## 7. The Importing dialog and the report

The Importing dialog is blocking, because a copy of a large mod is the one moment the library is not in a state the user can act on. It names how many mods it is writing, updates included, with a note that it may take a moment.
It does not close on Escape or on a press outside it.

A mod that was created is listed in the existing success dialog. An update reports a success of its own, because a rewritten folder looks the same on the grid as it did before; a failed one reports the error and points at the History tab, where the snapshot is.
A refusal of the new mods' copy (no space, a folder that cannot be written) is reported by its own card whatever the updates came to, so neither hides the other.

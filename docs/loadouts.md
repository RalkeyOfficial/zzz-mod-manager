# Loadouts

A loadout is a saved setup of which mods are on, applied with one press. This doc owns what a loadout stores, what saving and applying do to the library, how a loadout is changed without applying it, and what happens to mods that are gone, being written or clashing.

Status: built, checked in widget tests and renders, not yet in the running app or on Windows. The board is `LoadoutsSnapshot` in [`design/v3/`](../design/v3/) ("option B, save and apply only"), with Add to loadout in the `AllMods` board's selection bar. The `Loadouts` board ("option A, edit in place") is kept as the alternative and is not built.

## 1. Why

A user keeps themed sets of mods, a summer set or a Halloween set, and switches between them now and then. Switching by hand means visiting every character. A loadout makes it one press. First run already names the feature ("1 click, whole squad", [`first-run.md`](first-run.md)).

## 2. What a loadout is

A loadout is a name and a set of mods: exactly the mods that were on when it was saved. **Applying it makes that set the whole setup**: its mods are turned on and every other mod is turned off. A character with none of its mods in the set goes to the default look.

- **Vanilla is built in**: a loadout with nothing in it, so applying it turns every mod off. Making it by hand would mean turning every mod off first, which is the chore it saves. It is not stored in `loadouts.json`, is always last in the list, has a translated name, and can't be renamed, duplicated, saved into, deleted or added to; it is not in Add to loadout's menu. Otherwise it applies and reads Applied like any other loadout.
- **Characters are not stored.** Which character and member a mod belongs to is read from the library when the page is drawn, so a mod refiled after saving shows under its new character. A character with none of its mods in the set is not in the loadout; there is no stored "default look" pick.
- **Agents with members** need nothing new ([`agent-members.md`](agent-members.md) §6): a loadout keeps the mods that were on, which is one per member where One at a time is on.

### 2.1 Rejected

- **Editing a loadout in a picker** (the `Loadouts` board): a per-character list of mods with tick boxes, radio rows per member under One at a time, and a mod for the whole agent replacing each member's own. That repeats the Library, which already shows the mods' pictures and switches and enforces those rules, in a smaller box that would have to enforce them a second time. A loadout is changed by applying it, switching mods in the Library and saving it again (§4), plus the two small edits of §6.
- **"Characters not in this loadout: leave them as they are"**, as a setting or the only behaviour. Going from Halloween to Summer would leave on every Halloween mod of a character Summer doesn't include, and the only way out is applying a full setup in between. With the whole setup, the result of Apply never depends on what was on before. What is lost is a partial loadout applied on top of what is on (a "Streaming" set that only turns a few mods off). If that is wanted, it can come back as a setting on each loadout without changing anything else here.
- **A loadout built on another** ("Summer is Everyday plus these 8 characters"), which would keep the shared characters in one place. More to build and to explain; kept for later if the cost below proves real.

**The cost accepted:** each loadout keeps its own copy of the characters it shares with others. Changing what a character normally wears doesn't reach a loadout saved before; applying that loadout brings the older pick back until it is saved again, and the save window shows that change before it is written.

## 3. Storage and identity

- **A mod is stored by its `uid`** ([`metadata-schema.md`](metadata-schema.md)), which survives a rename, an update, a reinstall, a restore and a round trip through the system trash. The folder name does not, which is why the `config.json` maps keyed by folder name are not the model here.
- **Each entry also keeps the mod's name, character and member as they were at saving.** They are read only when the mod is not in the library, so a gone mod can still be named on its character's row (§5.3).
- **A mod without a `uid`** (its sidecar could not be written) cannot be saved into a loadout. The save window names it as left out, and Add to loadout (§6) names it in a warning and adds the rest.
- **The file is `<appData>/loadouts.json`**, with its own `schema_version`, written like `config.json`: a temporary file flushed and renamed over it ([`configuration.md`](configuration.md)). It is a separate file because one value of the wrong type in `config.json` fails the whole load ([`migrations.md`](migrations.md)), and a loadout must not be able to cost the user their settings.
- **A `loadouts.json` that cannot be read is never overwritten.** The page says it can't be read, and saving, renaming and deleting are refused until it can, so a write never replaces loadouts the app failed to read.
- The Rename to Zenith phase moves the whole app-data folder, `loadouts.json` with it.

## 4. Saving

"Save what's on as a loadout" makes a new loadout, and "Save what's on into Summer" replaces Summer's set. Both record every mod that is on, in every character and category, Unassigned included. Saving never changes the game.

- **The save window shows what changes** for each character before anything is written: what goes into the loadout and what leaves it. Characters whose mods already match are counted, not listed.
- **There is no "also add the characters that aren't in Summer".** With Apply setting the whole setup, a save that left out a character with mods on would make applying right after the save turn those mods off.
- **A mod being written** (an update, a reinstall, a restore, a patch put in or taken out) is saved as it will be when its write ends: a write turns a mod off and back on, so reading it mid-write would drop it.
- **Neither save can be pressed before the library's first scan, while a bulk action runs, Apply included, or while a switch press is in flight**, since a save then would store an empty or half-applied setup.
- A name must not be empty or match another loadout's, ignoring case: Add to loadout (§6) picks a loadout by name. Vanilla's name is not checked against, since it is translated and is never a choice in that menu.
- **Saving into a loadout has Undo**, on the notification that confirms it: a mistaken save would lose the loadout's set with no way back. The set it replaced is kept in memory until that notification goes, and nowhere else. A save that would store exactly what the loadout holds, each mod under the name and character it was saved with, in any order, writes nothing and offers no Undo. A newer save into the loadout, or a character taken out of it, replaces that set, so it takes the earlier notification away. An Add to loadout (§6) that adds or swaps out a mod, and deleting the loadout, drop the set too, and take that notification away with it. Renaming it keeps both. Saving a new loadout needs none, since deleting it undoes it.

## 5. Applying

Apply makes the loadout's set the whole setup. It plans on the library as it is at the press, and the page shows every change before the press (§5.4).

### 5.1 Order and what is touched

- **Every mod that goes off is turned off first, then every mod that goes on is turned on.** Two mods with different shader files at the same path can't be swapped the other way round: the dry run of turning the second on refuses while the first is on ([`library-screen.md`](library-screen.md) §10).
- **Only mods go off.** A dead link is never touched ([`library-screen.md`](library-screen.md) §16): `deactivateMod` leaves any link that isn't the mod's own. A Folder missing row stays as it is.
- **Mods are turned on through `ApiService.enableMod`**, dry run first, as every enable from the Library is.

### 5.2 One at a time and members

**Apply puts back what was saved, One at a time or not.** One at a time decides what a press turns off when it turns a mod on ([`library-screen.md`](library-screen.md) §10); Apply decides nothing, it sets a state the user saved. So the mods of the set are turned on without One at a time switching any of them off, and two of a character's mods that were on together when saved are on together again, even if One at a time was turned on for that character since. The user saved them that way; leaving both off, or picking one, would break the one promise a loadout makes.

- **The member clash popup is never asked**, for the same reason: every mod outside the set goes off anyway, as the page showed before the press.
- **Mods that can't be on together on disk are the exception.** Two mods with different shader files at the same path can't both be on: the dry run refuses the second, as it would refuse its switch. It is skipped and reported as bulk Enable reports it, with the shader files and the mod that holds them.

### 5.3 Mods that can't be applied

- **A mod that is not in the library** (deleted, its folder moved away, or on a drive that isn't mounted) is skipped and named in a warning. It stays in the loadout: a folder put back from the trash keeps its `uid`, and a drive mounted again brings the mod back. The user removes it from a loadout by taking out its character (§6) or saving again.
- **A mod being written that should go on** is skipped and named, as bulk Enable does: linking a folder halfway through its write would load half a mod.
- **A mod being written that should go off** is handed to its write, which leaves it off when it ends, as One at a time does when a press turns off a mod being written ([`library-screen.md`](library-screen.md) §10). The off side reaches mods the user didn't name one by one, so it follows the rule for a mod turned off as a side effect rather than bulk Disable's skip.

### 5.4 The whole setup is shown before the press

All mods' bulk actions act only on ticked rows that are shown ([`library-screen.md`](library-screen.md) §16), so the user has seen every mod a press changes. Apply also reaches mods of characters that aren't in the loadout. The page lists them, so nothing Apply changes is off screen: the header counts every mod that goes on and off, and the characters outside the loadout whose mods go off are listed with those mods.
The rows Apply changes come first, then the characters outside the loadout, then the loadout's rows that stay as they are, each in the character list's order: a loadout of many characters would otherwise push a lone change, such as one UI mod, below the fold.

### 5.5 Running it

- **Apply is a bulk action, run the way All mods' bulk actions are** ([`library-screen.md`](library-screen.md) §16). It sets the same running flag, so it does not start, and its button is greyed out, while a switch press is in flight or another bulk action runs. The switches are greyed out until it ends, and the flows that wait for a bulk action to end (`bulkActionEnded`) wait for it too. It reads the app's container rather than the page's `ref`, so leaving the Loadouts page mid-run still reports and rescans.
- **Apply has no Undo.** Going back would mean keeping the setup it replaced, which is a loadout the user didn't save. The page shows every change before the press (§5.4), and a setup worth keeping is saved first.
- **It reports what failed and nothing that worked** ([`notifications.md`](notifications.md)): a Working card with progress while it runs, and the card turned into an error naming any mod it couldn't turn on or off. A mod whose shader files or link are refused is reported as bulk Enable reports it, and the mods not in the library and the mods skipped while their folders are being written each get a warning of their own. Like every bulk action it raises no F10 reminder; the sidebar's ZZMI card already says to press F10 after changes.
- The library is read again when it ends.

## 6. Changing a loadout without applying it

Two small edits don't need the apply, change and save round:

- **Taking a character out** removes that character's mods from the set, so applying the loadout puts that character on the default look. For an agent with members it takes out the whole agent. It has Undo on its notification, kept the way a save's is (§4), since it asks nothing first and a misclick would lose that character's mods in the loadout.
- **Add to loadout**, in All mods' selection bar, adds the ticked mods to a loadout picked from a menu. It follows bulk Enable's rules, since the loadout's page isn't on screen to show what it changes:
  - where One at a time is on for a mod's character, the loadout's mods that clash with it leave the set, as turning it on would turn them off;
  - two ticked mods that clash with each other are both left out, with a warning like bulk Enable's;
  - a mod whose adding would take out a mod that covers other members (a mod for the whole agent over a member's own, or the reverse) is left out, with a warning like bulk Enable's member warning, since the member clash popup is never asked mid-action ([`agent-members.md`](agent-members.md) §6.2);
  - a mod already in the loadout is left as it is.

  The menu lists the stored loadouts in the page's order.
  With none stored, the button is disabled and says why.
  While `loadouts.json` can't be read the button stays pressable, and the press names the file (§3).
  The button is greyed out while a bulk action runs, Apply included, or a switch press is in flight, as the bar's other actions are.
  It reports its success, since the loadout isn't on screen.
  A mod One at a time swapped out of the loadout is named, each reason a mod was left out gets its own warning, and a press whose mods are all in the loadout already says so.

Renaming, duplicating and deleting a loadout are in its menu. Deleting asks first, naming the loadout.
After a delete, the loadout below it is shown, or Vanilla after the last.

## 7. What a loadout reads as

- **Applied** shows on every loadout whose set is exactly what is on now, leaving out mods that are not in the library. It is worked out, never stored: turning one mod on or off by hand takes it away, and applying the loadout again brings it back. Two loadouts with the same set both read Applied.
- **The list's summary** counts the characters and mods in the loadout, and nothing else. The board's "8 change" is left out: it counts characters outside the loadout too, so "7 characters · 10 mods · 8 change" reads as 8 of 7. What Apply would change is in the loadout's header, and Applied already marks the one that matches.

## 8. What the build settled

- **Folders that share a `uid`**, as a folder copied in a file manager does: the one whose folder name is the name the entry was saved under stands for the entry, otherwise the first in library order (`standInsOf`). The other copies count as outside the set, so Apply turns them off. A save keeps one entry per `uid`, the first copy that is on, and the save window names the other copies that are on as left out.
- **Apply hands every mod being written that the loadout doesn't hold to its write**, whether it reads on or off. A write turns its mod off while it runs and back on as it ends, so a mod that reads off mid-write may still be on once its write ends.
- **Add to loadout and a mod already in the set:** a ticked mod that clashes under One at a time with a mod of the set swaps that mod out (§6). When two ticked mods clash and one of them is in the set already, that one stays in it and only the other is left out.
- **Ticked copies of one folder:** one goes into the loadout, the first in library order of the copies the add doesn't leave out, since a set holds a `uid` once. A copy left out keeps no other copy out, and only the copy that goes in swaps the loadout's mods out.
- **Apply can't be pressed before the library's first scan, or while it would turn nothing on or off.**

## 9. Out of scope

- Applying a loadout from the command palette: not offered, since Apply shows the whole setup before the press and has no Undo; the palette reaches the Loadouts page ([`command-palette.md`](command-palette.md) §6).
- A loadout applied on top of what is on, and loadouts built on another (§2.1).
- Exporting a loadout or sharing one with another user.

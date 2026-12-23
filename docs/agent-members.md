# Agents with members

Some agents are several characters in the game. Sunbringer is one agent made of three: Eldreda, Lindverne and Dracaene. This doc owns how Zenith models those characters, called members: where a mod's member comes from, what clashes with what, and how the Library, Browse and the dialogs show it.

Status: built, checked in widget tests and renders, not yet in the running app. What the build settled is in §13. The boards are `Members`, `MemberClashModal`, `Browse`, `BrowseMod`, `EditModal`, `ImportModal` and `AllMods` in [`design/v3/`](../design/v3/).

## 1. Why

- Mods named only after a member ("Beefier Eldreda", GameBanana 749518) land in Unassigned: the roster knows only "Sunbringer", and the GameBanana category check looks one level up, where 749518's parent is "Sunbringer" rather than Character Skins.
- With One at a time on, turning on a Lindverne mod switches off an Eldreda mod that could stay on, and nothing tells the user that a mod for all three replaces their member mods.

## 2. What a member is

A member is a separate model in the game. This is measured, not assumed: the `.ini` files of 9 Sunbringer mods from 6 authors were compared, and every `TextureOverride` hash belongs to exactly one member, the three sets disjoint (sections name it: `TextureOverrideEldredaBodyBlend`, `TextureOverrideDracieLegsBlend`). So:

- An Eldreda mod and a Lindverne mod can be on together.
- An Eldreda mod clashes with every mod that changes Eldreda, including a mod for all three.
- Mods "for all three" ship one `.ini` per member (749604), or one archive per member on one page (749447, four files).

Members come from the game, so they are roster data, never something the user makes. Nothing in the app names Sunbringer: an agent with members is any roster entry that lists them, and every screen below works for 2 to 5 members. Orphie & Magus is not such an agent: Magus is Orphie's gun, one character and one model.

## 3. The roster

`CharacterData` gains an ordered list of members. Each member has:

- an id, unique across the roster, since it is stored (`eldreda`, `lindverne`, `dracaene`);
- a name ("Eldreda");
- aliases for recognising names, like an agent's (`dracie` for Dracaene);
- a short label for the marker bubble, defaulting to the first two letters of the name ("EL"), set by hand only where two members would collide;
- a portrait, found the way an agent's is (`assets/characters/<member id>.png`), with an initials tile on the agent's element ground until one exists.

The mods for the whole agent are labelled by the member count: "Both", "All three", "All four", "All five".

## 4. What a mod records

A mod of an agent with members records one member, or none. None means the whole agent: the mod changes every member. The sidecar holds it as an optional `character_member` string next to `character_id`, written only when set. It is an additive field, so `currentSchemaVersion` stays as it is (the versioning rules of [`metadata-schema.md`](metadata-schema.md)).

A mod records one member or all of them, never two of three: GameBanana can't file a mod that way either, and a two-member pack is filed as the whole agent, clashing a little more than it must.

A member id that the mod's agent doesn't list (a roster change, or a mod moved to another agent) reads as none.

Mods installed before members existed have no member, so they show under the whole agent until the user moves them. Sunbringer came out on 2026-11-26, so there are few, and a backfill from GameBanana would cost more than moving them by hand.

## 5. Where the member comes from

The rule of [`library-screen.md`](library-screen.md) §2 holds for members too: a mod is filed by what is stored for it, never by a guess from its name at scan time.

- **GameBanana install:** the category is the answer. A mod filed under a member's category ("Eldreda Sunbringer") gets that member; a mod filed under the agent's own category ("Sunbringer") gets none, the whole agent. An author who files a mod wrongly gets it filed wrongly, and the user moves it (§8). The install's "Install for" row shows the pick and can change it.
- **Recognising the agent through a nested category:** Character Skins (30305) has one child per agent, and an agent with members has one child per member: 30305 → 52084 "Sunbringer" → 52085 "Eldreda Sunbringer", 52086 "Lindverne Sunbringer", 52087 "Dracaene Sunbringer". So a mod's agent is found by walking up its category chain to Character Skins, not by looking exactly one level up. The member is the category whose parent is the agent's category, matched by name against the agent's members.
- **Dropped or pasted:** the import review suggests the agent and the member from the name, as it suggests a character today, and says why ("Dracie in the file name"). A name that says only "Sunbringer" leaves the member unpicked, and Import waits for a pick, as for an unknown character. A file dropped while a member's tab is open starts on that member.
- **Automatic tagging** (Settings) files the mods in Unassigned the same way: a name naming a member gets the agent and that member, and a name naming only the agent gets the whole agent. It cannot ask, and the whole agent is the choice that clashes too much rather than too little; the user moves the mod.
- **Name recognition:** an agent's detection terms include its members' names and aliases, so "Eldreda" and "Dracie" find Sunbringer. Matching a member never goes beyond the name: `.ini` sections would name the member reliably, but reading them is the kind of content guess the scan dropped after "NormalMap" matched Norma.

## 6. What clashes

A mod covers its member, or every member of its agent when it has none. A mod of an agent without members covers that agent. Two mods clash when they are in the same group and what they cover overlaps.

One at a time stays one switch per agent, and works per member: turning a mod on switches off the mods that are on and clash with it. Inside one member that is every other mod of that member, as for an ordinary agent.

### 6.1 The confirm popup

With One at a time on, turning a mod on asks first (`MemberClashModal`) when it would switch off a mod that covers something else than it does:

- a mod for the whole agent turning off member mods;
- a member's mod turning off a mod for the whole agent. A mod is on or off as a whole, so the other members go back to their default look.

The popup names the mods it switches off, shows each member's look now and after, says nothing is deleted, and its button names the mod ("Turn on Gala Night"). It has no "Don't ask again". Cancel changes nothing. Switching inside one member needs no popup, since the mods it switches off are the ones on screen: it behaves exactly as switching an ordinary agent's mods does, F10 reminder included (shown only while the game runs, with no Undo when other mods were switched off, [`notifications.md`](notifications.md)). The `Members` board's notification with Undo is not built.

With One at a time off, nothing is switched off and nothing asks.

### 6.2 Every way a mod is turned on

The rule of §6 replaces "same group" wherever a press decides what to switch off: the card's switch, the mod page, the right-click menu, the command palette's Space and its Turn on ([`command-palette.md`](command-palette.md) §4, §6), Turn on after import, and All mods' bulk Enable. Applying a loadout decides nothing and so never asks: it puts back the set the user saved and turns everything else off ([`loadouts.md`](loadouts.md) §5.2); its Add to loadout follows bulk Enable below.

- **Turn on after import** runs in the Library after the review, so it asks like a press.
- **Turn on after install** runs in the background with the download queue and cannot ask. For the popup's cases it switches nothing off: the mod stays off, and its "installed" notification says why, with a Turn on button that asks.
- **Bulk Enable** leaves a ticked mod off, with the reason, when turning it on would need the popup, as it already leaves off two ticked mods of one character with One at a time on. One popup in the middle of a run of many mods is worse than a list of what was left off.

Moving a mod that is on from one member, or the whole agent, to another is turning it on there: the same rules apply, popup included, and Cancel leaves the mod where it was. In Edit info the popup comes on Save, before anything is written, and Cancel returns to the dialog. A move from another agent keeps today's behaviour, which switches nothing.

Loadouts need nothing new: a loadout keeps the mods that were on when it was saved, which is one per member where One at a time was on.

## 7. The Library

The character list keeps one row per agent; its counts are the agent's mods.

An agent with members has member tabs under its header, a row of tiles: Everything, the whole agent ("All three"), then each member, each with its mod count.

- Each member's tile shows what that member wears now: "◆ Battle Maid", or "Default look". The whole agent's tile shows which of its mods is on, or "None active". Turning on a mod for all three updates every tile in view.
- A tile shows the amber update dot of the character list when one of its mods has an update.
- Picking a tile shows only that group's mods. The chips (All, Active, Updates, Favorites) and the sort count and work inside the picked tile.
- Everything shows all of the agent's mods as one titled section per group, the whole agent first, as the `Members` board draws it. The section titles say whose mods they are, so Library cards carry no member marker.
- The row stays at the top of the page as the grid scrolls, so what each member wears and the drop targets never scroll away.
- The page opens on the tile used last for that agent, and on Everything the first time. "Find mods" opens Browse filtered to the picked member.

Tabs are what holds up at the user's size: 35 mods for one character today, and something like 40 for Eldreda alone with 100+ for Sunbringer. As sections on one page, the same library put Dracaene six window heights down.

Moving a mod: drag its card onto a tile. The target lights up and reads "Move it here"; the others get a dashed outline. A card dragged onto an agent-with-members row in the character list opens a small menu of the whole agent and its members. A drop onto a tile is a move (§6.2 applies when the mod is on).

## 8. Edit info, import and naming a mod

- **Edit info:** under the character, "Changes: All three · Eldreda · Lindverne · Dracaene", as a row of buttons. When the pick differs from GameBanana's category it is marked Edited, with "Use GameBanana's". An update never changes it ([`applying-updates.md`](applying-updates.md)), and the footer says so.
- **Import review:** the same row of buttons per mod, with the reason for a suggestion.
- **Folders window:** each mod's character picker is the install picker, with the member step of §9. A member the name points at is already picked on a drop ([`importing-mods.md`](importing-mods.md) §1).
- **Wherever a mod's character is named** (the mod page, All mods' character cell, the Updates page, dialog bylines): "Sunbringer · Eldreda", or "Sunbringer · all three".

Edit info and the import review keep a row of buttons for now; with five members they would want the picker of §9.

## 9. Browse

- **The character picker:** clicking an agent with members picks the whole agent and keeps the picker open, with "Show Sunbringer mods for: Everything · All three · Eldreda · Lindverne · Dracaene". That box takes keyboard focus (← → move, Enter picks). Picking a member closes the picker; clicking away keeps Everything. So a single click works as for any agent, and the filter bar shows one pill, "Sunbringer · Eldreda", whatever the number of members. The whole agent's option uses the group mark below.
- **What a pick asks GameBanana for:** Everything lists the agent's category, which includes its members' mods (measured: 52084 returns all 15). A member lists the member's category. The whole agent is the agent's category without its members' categories.
- **The member marker:** a card for a member's mod carries a small bubble after its character badge with the member's short label ("Sunbringer (EL)"); a mod for the whole agent carries a small two-person mark. Hovering names the member, and a screen reader hears "Sunbringer, Eldreda". The marker stays when a member is picked, since it belongs to the mod. The creator page grid carries it too.
- **A mod's page:** "Install for: Sunbringer · Eldreda · Picked from the GameBanana category · Change", like an ordinary agent's row. Change opens the install picker it opens today, which also offers Unassigned and the built-in categories, and that picker gains the same "Show Sunbringer mods for" step for an agent with members.

## 10. Not part of this

- **Mods for two of three members** (§4).
- **A member per file or per folder.** A page filed under the agent that ships one file per member (749447: `hamster_s_eldreda.zip`, `hamster_s_lindverne.zip`, `hamster_s_dracie.zip`), or one archive with a folder per member, installs every mod it makes as the page's category says: the whole agent. Telling them apart from file names would second-guess how the author filed the mod and add questions to an already complex install; the user moves the mods instead.
- **Searching a member's name or nickname in the Browse picker** to land on that member. The Library's character filter matches detection terms, so "Eldreda" there finds Sunbringer, and All mods' search finds "Sunbringer · Eldreda" in the character text; both come free and stay.
- **Telling members apart by `.ini` hashes.** Hashes change with game patches, and a table of them would be one more thing to keep current.

## 11. Approaches considered

- **How members are modelled:**
  - *One agent, each mod records its member* (chosen): it matches the game, and a mod for all three stays one mod in one place.
  - *Three separate agents:* single-member mods are simple, but a mod for all three has no home, needing a fourth row or appearing in three.
  - *Recognition only:* cheap, but leaves the clash problem to the user.
- **The Library page:** member tabs (chosen) over sections, folding sections and member chips, all drawn on the `Members` board at both sizes. Sections and folding sections bury the last member at a realistic size; chips put what each member wears apart from where it is picked, and make small drop targets.
- **Browse:** the member inside the character picker (chosen) over member chips in the filter bar, which pushed the bar onto a second row, and a separate member dropdown, which is two controls for one choice and wraps sooner in a narrow window.

## 12. GameBanana facts this rests on

Measured on 2026-12-02 against GameBanana's API; the captured responses are in `test/fixtures/gamebanana/`.

- Character Skins has 67 children. Sunbringer (52084) is the only one with children of its own (`_nCategoryCount` 3).
- A profile names `_aCategory` and its parent `_aSuperCategory`: 749518 is 52085 under 52084, and 749447 is 52084 under 30305. `Mod/Multi` can return `_aRootCategory` for either.
- A listing record names `_aRootCategory` (Character Skins) and `_aSubCategory` ("Eldreda Sunbringer", or "Sunbringer" for a mod filed on the agent) without `_idRow`; the id is in `_sProfileUrl`, which `GbCategoryRef.idRow` already reads, so a listing record is matched to a member by category id.
- Listing 52084 includes its children's mods; listing 52085 returns only its own.
- Authors file loosely: of the 4 mods filed on Sunbringer itself, 2 are Eldreda-only, and 1 mod for all three is filed under Eldreda.

## 13. Decided in the build

What the sections above left open, and where the app settles or departs from their text. The docs that own each area say how it works: [`library-screen.md`](library-screen.md), [`marketplace.md`](marketplace.md), [`importing-mods.md`](importing-mods.md), [`metadata-schema.md`](metadata-schema.md), [`metadata-autofill.md`](metadata-autofill.md) and [`gamebanana-api.md`](gamebanana-api.md).

- **The category chain** is walked with a cached two-level tree of Character Skins: its children, and the member categories under an agent with members ([`gamebanana-api.md`](gamebanana-api.md) §9). A mod is filed by looking up its own category id: a profile's `_aCategory`, a listing record's `_aSubCategory` through `_sProfileUrl`, `Mod/Multi`'s `_aCategory`. The one tree serves the install, the Browse picker and the crumb. Without it the one-level rule applies: a listing record finds its agent with no member, and a member mod's profile, whose parent is the agent, finds none ([`marketplace.md`](marketplace.md) §5).
- **The whole agent in Browse** reads every page of the agent's category, 50 mods a request and at most 20 requests, keeps the records whose own category (`_aSubCategory`) is the agent's, and serves them as one complete page ([`marketplace.md`](marketplace.md) §2). The page count stays true, at the cost of one request per 50 of the agent's mods, three for 101 to 150.
- **The word for the whole agent** is "Both", "All three", "All four", "All five", then "All {count}"; in Ukrainian "Обоє", "Усі троє", "Усі четверо", "Усі п'ятеро", "Усі {count}". The word itself changes with the number, so it is one string per count, not a plural form.
- **`config.json`'s `mod_character_tags` mirror** holds the character only, never the member. The sidecar is the truth, and a character read from the mirror alone means the whole agent, which clashes too much rather than too little.
- **The boards** draw Genesis Flare in the app's reddish orange. What they don't draw is built in their style: the drop menu on a character row lists the whole agent and each member, each with its tile; a tile's update dot is the character list's amber dot; the group mark is a two-person icon in the marker bubble; the creator page puts the marker after the byline's character ([`design/v3/`](../design/v3/)).
- **Name recognition** matches whole words before substrings, and within each an agent's own names and aliases before any member's, longest first. So "Dracaene Roxy 2.5", which GameBanana files under Roxy, is Roxy's ([`importing-mods.md`](importing-mods.md) §2).
- **Aliases:** `dracie` only. The misspelling "Eidreda" (749587) is not added, since GameBanana's category files that mod anyway.
- **Member portraits:** a member's roster entry says whether it has one, and none of Sunbringer's three does yet, so each shows its initials tile.
- **The popup** is asked at the press's turn in the queue of presses, so it names what would be switched off then; a press whose page is gone by then does nothing ([`library-screen.md`](library-screen.md) §10). For a move it says "Move Battle Maid?" and "Move Battle Maid".
- **Turn on after install, in a popup case,** leaves the mod off, with a note beside the "installed" card and a Turn on button that asks ([`marketplace.md`](marketplace.md) §5).
- **Bulk Enable** reports the popup cases in a second warning under "Some mods were left off" ([`library-screen.md`](library-screen.md) §16).
- **The tile used last** is kept per agent for the session, not saved: tabs are a way of looking, not a setting.
- **Everything** leaves out a section the chip leaves empty.
- **Dropping files:** the drop zone is the grid's drop tile, with the board's words per tab, and files dragged over a tile turn it into a drop target reading "Add it here".
- **The drag hint** leaves out the board's "Esc cancels.": a card's drag has no cancel key.
- **A file dropped on a page the user didn't pick** (§5) still takes its character from its name, and when the name finds that page's agent, the open tab's answer applies, as on a picked page ([`library-screen.md`](library-screen.md) §18).
- **The import review** reads "Picked by you." under a member the user picked on a row whose name gave no answer ([`importing-mods.md`](importing-mods.md) §2).
- **The install picker's member step** (§9) is titled "Members", the one place the word is shown, and offers the whole agent and each member, with no Everything, since Everything can't be stored as a filing (§4). "Show Sunbringer mods for" describes a filter, and an install files under one answer ([`marketplace.md`](marketplace.md) §9). It shows whenever the picker's pick is an agent with members, so opened on a Sunbringer row it is already there, unfocused, on the row's member, and changing the member is one click.
- **Closing the install picker** without pressing an agent changes nothing. After a press on an agent with members it picks the whole agent for a newly picked agent, and pressing the agent the row already names keeps its member.
- **The Browse picker's step** shows for an agent that lists members and whose category has member categories in the tree, with the members in roster order ([`marketplace.md`](marketplace.md) §2).
- **Find mods** opens Browse on that character's mods for every agent, and for an agent with members on the open tab's group or the pressed section's ([`library-screen.md`](library-screen.md) §3 and §18).
- **While GameBanana's category tree loads,** Find mods opens Browse at once, unfiltered, and applies the filter when the tree lands only if the user hasn't changed the query or the pages over the grid. A category link tapped meanwhile acts when the tree lands, on the same terms, and of two presses or taps the later one wins ([`marketplace.md`](marketplace.md) §2 and §9).
- **Edit info's footer** reads "The rest of your edits stay", which covers an update keeping the member, so it has no line of its own for it.

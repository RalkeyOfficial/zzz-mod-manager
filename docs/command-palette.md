# The command palette

**Scope:** the palette that finds characters, mods, tags, pages and actions from anywhere on the main screen, and the search field in the title bar that opens it: how it opens, what it lists and in what order, the keys, what each result runs and which code it shares, what it does while other work runs, and the All mods tag filter it sets. The look is the canvas's (`design/v3/boards/Palette.dc.html`, and the field on `Main.dc.html`); the rules are here.

Status: built, checked in widget tests and renders, not yet in the running app or on Windows.

Not in scope: the character list's filter and All mods' search ([`library-screen.md`](library-screen.md) §2, §16), the right-click menu's keys (§5.1 there), and how the title bar handles the window ([`desktop-integration.md`](desktop-integration.md) §4).

---

## 1. Opening it

- **Ctrl K, or a press on the search field in the middle of the title bar**, which reads "Search mods, characters and actions" with the shortcut as a keycap. Either opens the palette, and closes it when it is open. The field is a pointer target and takes no keyboard focus, as the window buttons beside it take none; the keyboard has Ctrl K.
- **One handler owns Ctrl K**, the host's `HardwareKeyboard` handler. Flutter hands a key to every `HardwareKeyboard` handler and to the focus tree whatever the handlers answer, so a second binding in the palette's own field would close it and open it again on one press.
- **Only the main screen hosts it.** The loading spinner and first-run setup have no library to search: the title bar draws no field there and Ctrl K does nothing. First run's intro names the palette ("Everything in Ctrl K") as part of the app it sets up.
- **It opens over a page, never over a dialog, the right-click menu, a popover or the Downloads panel**, by Ctrl K or by the field. A dialog owns the keyboard, Edit info's description binds Ctrl K to "insert link" and its key recorder records it, and an action run from under a dialog would change a library the dialog's question is still about. While the palette is open, Ctrl K and the field close it only when nothing is over it, such as the member clash popup a Space press opened.
- **A drop-down on the page is the exception**: Group by, Browse's chips and Browse's character picker are not routes, so Ctrl K opens the palette over one, and the drop-down closes at the first click, as it does on any click outside it. Only routes keep the palette shut: dialogs, the right-click menu, popovers, Settings' selects and the Downloads panel.
- **It is a route on the root navigator**, as the Downloads panel is, so it sits under the title bar like every dialog, and the window can still be dragged, maximised and closed. Its scrim (`downloadsScrim`) covers the sidebar and the page. It opens and closes at once, with no transition, as the app's menus do.
- **It closes before a result runs**, and the host runs the result from its own place under the page, so a dialog the result opens lands on the page and a notification it raises outlives the palette. Space on a mod row is the one thing done with the palette open (§4).

## 2. What it lists

The groups come in a fixed order, and a group with nothing in it is not drawn: Characters, Mods, Tags, Pages, Actions. A group shows at most Characters 5, Mods 8, Tags 3, Pages 7 and Actions 8 rows, and the list scrolls when the window is too short for them.

| Group | Searched | Row | Enter |
|---|---|---|---|
| Characters | every row of the Library's character list, with or without mods and whatever Hide empty and the list's chips say: the roster, the four built-in categories and Unassigned. By the name the list shows, the agent's own names and aliases, and its members' names and aliases, as the list's filter matches them | the tile, the name, and the list's own "N mods · N active" or "No mods yet" | the Library on that row, as a click on the row does |
| Mods | every mod in the library, by its name, the character it is filed under as the Library names it ("Ellen Joe", "Sunbringer · Eldreda"), and its tags | its cover or its character's dotted ground, its name, its character with "· <tag>" after it when a word of the query matched only a tag; Active when it is on, Update when this session's check found a newer file | the mod's page |
| Tags | the library's tags, each once whatever its letter case | a tag icon, the tag, "N mods" | All mods narrowed to the tag (§8) |
| Pages | the sidebar's pages (Characters, All mods, Updates, Loadouts, Browse, Downloads, Settings), and a Settings section by its whole row ("Settings · Storage"), listed only when a word of the query names the section, so "settings" alone lists the Settings page | the sidebar's icon, the label | goes there as the sidebar's row does; Downloads opens its panel |
| Actions | §6 | an icon, the sentence | runs it |

**It searches what a user knows a thing by**: a character's name, a mod's name, a tag, a page. Descriptions, authors, file names and keys are left out: a mod's page and the All mods table show them, and the author is known only once the session holds the mod's page. A member's alias finds the agent's row but not the mods filed under the member, whose line shows the member's name.

**A mod row says only what the palette's keys act on.** Active is what Space changes and Update is what "Update N mods" acts on; Which file?, Not tracked and the rest of the status badge stay on the card and the mod's page. Update is the card's "Newer file" in the canvas's shorter word, and like it shows only after a check this session.

**With nothing typed**, it lists up to three favourite mods under Favorites, those that are on first and then A to Z, every page, and the global actions that can run now. It keeps no history: recent items would be a new thing to store and to clean up as mods go, for a list that the favourites and a two-letter query already reach.

**With nothing found**, it says "No results for “<query>”", suggests a character, a mod's name, a tag or an action, and offers one row, "Search GameBanana for “<query>”", which opens Browse's grid searching for that text with its chips and sort as they were. A pasted mod link shows that mod, as it does in Browse's own box. The row is there only when nothing else matched, since beside real results it would bury them.

**Before the library's first read**, characters show without their counts, which would all read "No mods yet", Mods and Tags are empty, and the actions that need the library are absent.

## 3. Matching and ranking

- **Every word of the query must match** somewhere in the entry, in any order, so "maid winter" finds Winter Maid Uniform. Case is ignored; accents are not folded.
- **A word matches where a word of the text starts**: when it equals the text, starts its first word, or starts one of its later words, in that order of preference. A word is a run of letters and digits, in any script: every other character (a space, `-`, `+`, `"`, `[`, `★` and the rest) ends one. Words also split where a lower-case letter or a digit meets an upper-case letter or a letter meets a digit, so "maid" finds `EllenMaidOutfit` and `Ellen+Maid`. The query splits the same way, so "[nsfw]" finds `[NSFW] Ellen Maid`.
- **Nothing matches inside a word, and nothing is fuzzy.** "ell" sits inside eight roster names (Belle, Norma Hollowell, Seth Lowell and five more) where the user means Ellen, and a subsequence match turns every short query into noise over a roster of nearly seventy and a library of hundreds, with highlighted letters that are not the ones typed.
- **A match in a mod's name beats one in its character's line, which beats one in a tag**, and for a character its name beats its own aliases, which beat its members' names. A mod called "Ellen Swimsuit" filed under someone else ranks above Ellen's own mods for "ell".
- **Ties break on what the user cares about**: characters with mods before those without, then in the character list's order; mods that are on, then those with an update, then favourites, then by name; tags by how many mods carry them, then A to Z; pages in the sidebar's order; actions as §6 lists them.
- **The order is fixed while the query stands.** It is worked out when the query changes and when the library's set of mods, their names, characters, members or tags change, never when a mod is turned on or off. Badges and counts read live, so turning a mod on with Space never moves a row from under the cursor. A typed change puts the current row on the first row. When the list is worked out again because the library changed under a standing query, the current row stays on its entry if it is still listed, and goes to the first row otherwise. A row the current row lands on by itself was reached by no arrow key, so Space types a space again there. Either way the list scrolls to keep the current row in view, so Enter never runs a row out of sight.
- **A query that starts with `>` lists only the global actions**, filtered by what follows, and the footer says "Actions only".
- **The matched letters are drawn in the accent, at 600**, in every line a row draws.

## 4. The keys

| Key | Does |
|---|---|
| Up, Down | move the current row, skipping the group labels, wrapping past either end and keeping the row in view |
| Enter | the current row's Enter (§5), then closes. With no row, nothing |
| Space | on a mod row reached with Up or Down, turns the mod on or off and leaves the palette open. Anywhere else, types a space |
| Escape, Ctrl K | close, whatever is typed |
| Tab, Shift+Tab | stay in the field |
| A click on a row | its Enter. The pointer over a row paints it and does not move the current row |
| A click elsewhere in the palette | nothing: the keys stay with the field |

**Space turns a mod on or off only after an arrow key, and only on a mod row.** The field is a text field, and a query such as "winter maid" needs its space. An arrow key takes the list in hand; typing, deleting or pasting gives the field back. The footer shows the Space hint only while Space would act, and calls Enter "Run" while an action is current. Holding Space acts once.

Rejected: Space as a toggle at all times, as the canvas's footer reads, which makes a two-word query impossible. Also rejected: another key for the toggle (Ctrl+Enter, Shift+Enter), a second chord for "do it and stay" that nothing on the canvas draws.

**A toggle is a press of the mod's switch** (§5), with everything a switch press does: One at a time, the member clash popup when turning it on would switch off a mod that covers another member ([`agent-members.md`](agent-members.md) §6.1), opened over the palette, the wait for a write on that mod, the F10 reminder while the game runs, and a report only when it fails.

## 5. What each result does, and what it goes through

Every result runs code another control already runs; the palette has no flow of its own.

- **A character**: the Library's Characters view on that row, counted as the user's own pick (`characterPickedByUserProvider`), so a drop then files under that character as after a click on the row. A mod's page left open is closed. The character list's chips are left as they are. An agent with members opens on the tab used last, as a click on the row does, even when a member's name found it.
- **A mod**: its page, on Overview (`showModPage`, which Settings' Storage section also uses). Over the Library view on screen when the app is on one, over Characters otherwise, with the mod's character on screen and the mod selected, so Back lands on the mod with its details panel open. For an agent with members, the mod's own tab opens when the tab on screen doesn't show it, as `showModInCharacters` does.
- **Space on a mod**: the switch's own press (`pressModSwitch`), which the card, the details panel, a mod's page and the right-click menu call.
- **A tag**: All mods with no search, no chip but All, no folded group and no mod's page, narrowed to the tag (`openAllModsFiltered`).
- **A page**: the sidebar's own rule (`goToLibraryView`): a Library view picked while on the Library closes a mod's page, and picked from another page returns to whatever the Library showed. Loadouts and Browse switch the page. Settings opens on its first section and a section's row on that section (`openSettings`, which a notification's Open Settings and a mod's History tab also call). Downloads opens the panel (`downloadsPanelRequestProvider`).
- **Search GameBanana for "…"**: Browse's grid with that text as its search (`marketplaceQueryProvider`, `toGrid`), and Browse's search box shows it.

## 6. The actions

An action is listed only when it can run now, and runs what its button runs. It checks again when it runs, since the list stands still while the query does (§3), and does nothing when it no longer applies.

**For the character the query names.** When the Characters group holds exactly one row, found by its own name or one of its own aliases, that character's actions follow in the Actions group, so a change to someone's mods is offered only when the query names one character. A member's name finds the agent but offers none, and so does a query that names a member beside the agent ("sunbringer eldreda"): "every mod for Sunbringer" reaches past the member typed. Not in `>` mode, which has no character row. In this order:

| Action | Listed when | Runs |
|---|---|---|
| Turn on <mod> for <short name> | one of the character's mods that is off is a row of the Mods group, and no bulk action runs; <mod> is the first such row | turns that mod on (`setModOn`), the switch's flow with the state named, so a press after the mod is already on does nothing |
| Find <full name> mods on GameBanana | the row is an agent, not a category or Unassigned | what the character header's Find mods does (`showBrowseFor`): Browse's grid on that agent, with the search cleared and the sort kept ([`library-screen.md`](library-screen.md) §3) |
| Turn off every mod for <short name> | the character has a mod that is on, every such mod is a row of the Mods group, and no bulk action or switch press is under way | the selection bar's Disable over those mods (`bulkDisable`, run through `runBulkAction`) |

The first names the mod it turns on, so Enter on it is the user's choice and not a guess acted on, and it is never the row the palette lands on: the character's row is above it. Every mod the last one turns off is a row above it with its Active badge, as All mods' bulk actions reach only the rows that are shown ([`loadouts.md`](loadouts.md) §5.4): a character with more mods on than the Mods group shows gets no such row. It turns off only the mods that were those rows, those that are on when it runs, so a mod of the character turned on since the list was made, which was never a row, stays on.

**Global**, in this order:

| Action | Listed when | Runs |
|---|---|---|
| Check all for updates | no check runs and some mod can be checked | the header button's whole-library check (`LibraryActionsHost.checkForUpdates`) |
| Update N mods | some mod has a newer file to install and is not already in an update run | the Update N button's list (`openUpdateList`); the list's own Update is the press that starts the run ([`update-runs.md`](update-runs.md) §3) |
| Launch game | no launch is starting | the sidebar's Launch game (`launchGame`) |
| Show favorite mods | some mod is a favourite | All mods on Favorites (`openAllModsFiltered`) |
| Show mods that can't be checked | some mod needs attention | All mods on Can't be checked (`openAllModsFiltered`) |

**No verb acts on a mod but the switch.** Favourite, Edit info, Open in file explorer, Check for updates, Reinstall, Update tracking, Make this a patch for…, Remove patch and Delete belong to a mod's page, its panel and its right-click menu: a row for every verb of every mod would bury the results, and Delete would sit one Enter from a loose match.

**Not offered:**

- Applying a loadout. Apply shows the whole setup it makes before the press and has no Undo ([`loadouts.md`](loadouts.md) §5.4, §5.5), and a row can show neither; the Loadouts page is one Enter away under Pages. Loadouts are not searched by name either: the page that lists them is where Apply is.
- Turning off every mod in the library, which one Enter on a loose query would do with no Undo where All mods asks for the mods to be ticked first.
- Showing the mods with a newer file, which is the Updates page, under Pages.

## 7. While other work runs

- **A write on a mod** (an update, a reinstall, a restore, an install into it): Space on that mod waits for the write and then lands, as the switch's press does, and its Active badge changes when it lands. "Turn off every mod for <name>" leaves a mod being written as it is and names it, as the selection bar's Disable does. "Update N mods" counts the mods not already in a run, and its list adds those.
- **A bulk action from the All mods selection bar or a loadout's Apply**: Space on a mod row reached with an arrow key does nothing, types nothing and keeps the list in hand, and its hint is hidden, as the switches are greyed out, and "Turn on <mod> for <name>" is not listed.
- **A bulk action or a switch press still landing**: "Turn off every mod for <name>" is not listed, and is refused if one started after the list was made. A Space press while another press lands waits its turn, as a second click on a switch does. A press that waits, behind a write or an earlier press, and then needs the member clash popup is dropped when the palette has closed meanwhile: nothing changes, as with the Library's own press when its page is gone.
- **A check for updates**: Check all for updates is not listed, and Update badges appear as the verdicts land.
- **A launch starting**: Launch game is not listed, and the sidebar's button is off while a start from the palette runs, as a check button is off while another check runs.
- **A failure** of anything the palette ran is a notification drawn above the palette and the page, since notifications sit above the navigator.

## 8. The tag filter

All mods can be narrowed to one tag. The palette's Tags group sets it, and so does pressing a tag on a mod's details panel or page; while it is on, a selected chip "Tag: <name>" with an × stands after the search box, and pressing it clears the tag. "Show all" on an empty table clears it too, and so does anything that opens All mods on a filter (`openAllModsFiltered`), which the palette's tag row then sets again.

- It composes with the search, the chips and the grouping, and the chips' counts stay the whole table's.
- A tag is free text the user or a GameBanana page wrote, compared trimmed and without regard to case. Each tag is shown in the spelling Edit info's suggestions show, the first one met, from one count shared with them (`libraryTagCounts`).
- A Folder missing row has no tags, so a tag hides it.
- The bulk actions reach only the rows shown, as under any filter.

Rejected: matching tags in the All mods search box. "Maid" would also find every mod with "maid" in its name, so the rows would not be the mods carrying the tag.

## 9. Facts that are easy to get wrong

- The contextual actions name the character's short name ("Ellen"); the character's row and Find on GameBanana name the full one ("Ellen Joe").
- The order is fixed while the query stands; badges and counts are not.
- The palette's own field binds nothing to Ctrl K.
- Not yet run on Windows: Ctrl K, and Space not being typed once the palette has handled it. Not yet run with a Ukrainian keyboard layout active: Ctrl K is matched by its logical key.

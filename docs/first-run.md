# First run

What the app does the first time it starts, before there is a library: an opening screen, then a short setup with four steps on Windows and five on Linux. The screens are the boards of [`design/v3/`](../design/v3/README.md): `OnboardingWelcome` (the opening screen), `OnboardingIntro` (step 1), `Onboarding` (Find ZZMI), `OnboardingLaunch`, `OnboardingLibrary` and `OnboardingImport`.
This note holds the rules behind them. Where the app departs from a board, it says so.

## 1. The steps and when anything is written

| # | Step | Windows | Linux |
|---|---|---|---|
| 1 | Welcome | yes | yes |
| 2 | Find ZZMI | yes | yes |
| 3 | Set up launching | no | yes |
| 3 or 4 | Pick a library folder | yes | yes |
| 4 or 5 | Bring in mods you already have | yes | yes |

The opening screen comes before step 1 and isn't a step: it isn't numbered or counted in the total. The step list isn't clickable; Back is the way back, and it keeps every answer. A folder or file picker runs beside the window (on Linux as a process of its own), so a step can be left while one is open; a pick that lands after that changes nothing.

Nothing reaches `config.json` before the library step's Continue. Any save writes `first_run: false` ([`configuration.md`](configuration.md) §1), so an earlier save would make a quit mid-setup skip the rest on the next start. A development build that reopened the setup writes `true` instead, until the setup finishes ([`dev-sandbox.md`](dev-sandbox.md)). The answers of steps 1 to 4 are held in memory and written together, in this order: the library is checked for an overlap and made, then the ZZMI folder and the library are saved, then the language, then the launching settings. The folders go first because any save marks first run complete: saved after the language, a failed folder save would leave a config that skips first run with no folders in it. A library that is refused, can't be checked (an error while its links are resolved) or can't be made writes nothing. The overlap check is Settings' Change's own, run once before the folder is made; the folders are then saved without Change's relink, since first run has no library before it to relink from, a second Continue included. Each launching setting is written every time, Skip and untouched values as their defaults, so a second Continue after Back stores what the screen shows. The settings' own saves report a failure only by returning false, which isn't passed on, so a save that fails that way isn't noticed here; one that throws stays on the step, the card naming what wasn't saved.

The last step runs with that configuration in place. Quitting during it starts the app normally next time, except in a development build that reopened the setup, where the setup opens again. Either way, the mods it had not moved are still in ZZMI's Mods folder, where they load as before.

## 2. The opening screen and Welcome

The language starts on the system language when the app has it, and on English otherwise. The opening screen is the only place first run asks for it. A pick applies at once, so the rest of the setup is read in it, and it is saved with the rest at the library step's Continue (§1).

The fan of agents' cards is decoration, so its hover is quiet: the pointer keeps its arrow, and the cards are out of the focus order and of what a screen reader reads. The cards deal in once per run of the app, so Back from step 1 finds them in place. The board's other taglines are design variants, not built.

Step 1's demo of turning mods on and off is local to the screen: it reads and writes nothing, and its example mods aren't real mods. One of the intro's claims names a feature v3 ships that is not built yet: RabbitFX and ReShade ("Addons, handled"). The other two are built: the command palette ("Everything in Ctrl K", [`command-palette.md`](command-palette.md)) and saved loadouts ("1 click, whole squad", [`loadouts.md`](loadouts.md)).

## 3. Find ZZMI

### Where it looks

A folder counts when `resolveZzmiFolder` accepts it, so it holds `d3dx.ini`, as the Settings picker requires ([`configuration.md`](configuration.md) §2, Picking the ZZMI folder). The search is read-only, bounded to the places below, and runs once when the step opens:

- **An XXMI Launcher folder** (one holding `Resources/Bin/XXMI Launcher.exe`). Its ZZMI folder is the `importer_folder` under `Importers › ZZMI › Importer` in `XXMI Launcher Config.json`, relative to the launcher folder unless absolute, and `ZZMI/` when the config is missing or doesn't say. A Windows-style path in the config (`Z:/home/…`, `C:/XXMI/ZZMI`) is mapped through the prefix's drive letters on Linux; one that can't be mapped falls back to `ZZMI/`.
- On Windows the launcher folder is looked for at `%APPDATA%\XXMI Launcher`, XXMI's quick install.
- On Linux it is looked for at `~/Games/XXMI Launcher` and `~/XXMI Launcher`, and inside every Wine prefix found, at `drive_c/XXMI*` and `drive_c/users/*/AppData/Roaming/XXMI Launcher`. The prefixes looked in are Steam's `steamapps/compatdata/*/pfx` in every library `libraryfolders.vdf` lists, Heroic's `~/Games/Heroic/Prefixes/*/*`, umu's `~/Games/umu/*`, Bottles' `bottles/*` (native and Flatpak), Lutris' `~/Games/*` and Twintail's `compatibility/prefixes/*/pfx` (native and Flatpak). A folder counts as a prefix when it holds `drive_c`, or `pfx/drive_c`, and is listed once by its resolved path.
- **Twintail Launcher's own copy**, `extras/xxmi/zzmi` under its data folder: `~/.local/share/twintaillauncher`, Flatpak's `~/.var/app/app.twintaillauncher.ttl/data/twintaillauncher`, and `%APPDATA%\twintaillauncher` on Windows.
- **The old standalone ZZMI**, a folder holding `3DMigoto Loader.exe` and `d3dx.ini`, found only where it sits in one of the places above. The board's `/mnt/games/ZZMI-old` is outside them; such a folder is picked with Choose a different folder.

A folder reached by two paths is listed once, by its resolved path. The app doesn't read the game's own install or ask a launcher where it put things.

**A development build looks in one place only: its sandbox's `XXMI/` folder** ([`dev-sandbox.md`](dev-sandbox.md)). None of the places above are searched. A ZZMI folder that turns out to be outside the sandbox, through a link or the launcher's config, is skipped before anything in it is opened or listed.

### What a card says

A card is titled by the kind of install, so two installs of one kind share a title and differ by their paths.

- **Its mods** are the folders and links directly in its Mods folder, leaving out hidden names and the app's own temporary names, which start with `DISABLED.zzz-mod-manager.`.
- **When it was last used.** For an XXMI install, the time of the last `ApplicationEvents.Launch()` line after `Loaded package: ZZMI` in `XXMI Launcher Log.txt`, the line XXMI itself counts launches by; its timestamp is the logging module's local `YYYY-MM-DD HH:MM:SS,mmm`. The log is read as XXMI's `get_launch_counters_from_log` reads it: a later `Loaded package:` line for another importer makes that one active until ZZMI's is loaded again, and a launch line without a readable time is skipped. For the standalone ZZMI, whose `d3dx.ini` turns logging on, the modification time of `d3d11_log.txt`. With no record the line is left out; nothing is guessed from other files, since ZZMI writes none of them on every run.

**Recommended** marks the install used most recently, when two or more are found and at least one has a time. The step opens with the recommended one selected, or the only one when one is found; otherwise nothing is selected and Continue waits.

**Choose a different folder** resolves the pick as Settings resolves it, and it joins the list selected; a folder already on the list is selected instead. One without `d3dx.ini` is kept as picked with Settings' warning that shader fixes can't be installed; it doesn't block Continue. In a development build a folder outside the sandbox is refused right at the pick, with a message naming the sandbox, and never joins the list.

## 4. Set up launching (Linux only)

Every row is a setting of Settings › Launching ([`launch-game.md`](launch-game.md)), filled in from what was found; nothing here exists only in first run.

- **XXMI Launcher.** The launcher beside the chosen ZZMI folder (`xxmiLauncherBeside`). With none there, the launch button asks for it on its first press, as it does after Settings. A picked file is stored as `launch_target`, while the one beside ZZMI is stored as nothing, as Settings' Reset does.
- **Proton.** The Proton builds of `findWineRunners`, Wine builds left out: the step is about Proton, and a Wine setup is chosen in Settings. Recommended builds come first, then the rest in the scan's order. The newest recommended build is selected, or the first build when none is recommended. A chosen Proton folder must hold a `proton` file; one without is refused.
- **Use umu-launcher.** On when `umu-run` is found. Without it the switch is off and disabled, and Proton is started directly.
- **Wine prefix.** The prefix the game runs in, since XXMI starts the game inside its own prefix ([`launch-game.md`](launch-game.md), Linux). The board's "new folder" suggestion would be a prefix without the game. Suggested in this order:
  1. the prefix the chosen ZZMI folder sits in, found by walking up from it to a `drive_c`. When that `drive_c` is inside a `pfx`, the folder above `pfx` is suggested, the layout both umu and Proton started directly take;
  2. otherwise the prefix, among those listed under Where it looks, whose `drive_c/users/*/AppData/LocalLow/miHoYo/ZenlessZoneZero/Player.log` changed last;
  3. otherwise empty, with a note to choose it. It doesn't block Continue, as Settings warns without refusing.
  A chosen prefix gets Settings' layout warnings.
- **Launch arguments.** Edited arguments are stored; untouched ones store nothing, so the default keeps following the app.

With no Proton build found, Continue is disabled and Skip stays. **Skip** goes on to the library step with nothing of this step kept: every launching setting is stored at its default, which also undoes what an earlier Continue stored. Continue waits until a build is selected and the umu-run lookup and the prefix suggestion have answered. A search that fails reads as finding nothing: a failed Proton scan as no Proton found, a failed umu-run lookup as missing, and a failed prefix suggestion as a prefix to choose. A failed ZZMI search in §3 likewise leaves Choose a different folder.

### Recommended builds

Proton-GE, Proton-Cachy and DWProton are recommended: they carry the game's umu-protonfixes entry ([`launch-game.md`](launch-game.md), Linux) and run ZZZ with mods. A build is one of them by its folder name, in any case: `GE-Proton…`, `proton-cachyos…` (the release archives' `proton-cachyos-<ver>-<date>-slr-x86_64` and the Arch packages' `proton-cachyos-slr` and `proton-cachyos-native`) and `dwproton…`. Twintail Launcher refuses to start XXMI on any runner named "dw"; DWProton is recommended anyway, since `dwproton-11.0-15` runs ZZZ with mods. Settings' Proton select marks the same builds. A Wine build is never recommended, whatever its name.

The newest recommended build is the one whose numbers after its family's name are highest, compared one by one: `GE-Proton11-17-x86_64` reads as 11, 17 and `dwproton-11.0-18-x86_64` as 11, 0, 18, with the architecture left out. The families number their releases differently, so across families this is only a rough order. A build with no number, such as `proton-cachyos-slr`, comes last, and of two equal builds the scan's first wins.

## 5. Pick a library folder

- **The suggested folder** is `ZZZ Mods` in the home folder, made at Continue. When that name is taken by anything but a folder (a file, or a link that doesn't lead to a folder, a broken one included), `ZZZ Mods (2)` and on. A development build suggests its sandbox's `library/` folder instead, so nothing in the home folder is read.
- **In a development build, a chosen folder outside the sandbox** is refused right at the pick, as in §3, and never joins the list. Continue checks both folders against the sandbox once more before the overlap check.
- **A library from an earlier install** is a folder holding mods with the app's records (`<mod>/.zzz-mod-manager/metadata.json`). The suggested folder or a chosen one that is such a library is offered as one, picked up as it is, notes and update tracking included. Its count is every folder in it the Library would show, its characters are the characters and categories its records file mods under, and its size is the shared walk of [`disk-usage.md`](disk-usage.md) §4. Any other folder is described by what it holds. Every folder on the list is read again each time the step opens, so after Back a suggested folder an earlier Continue made reads as the folder it now is.
- **The free space** shown is that of the drive of the nearest existing folder on the selected folder's path, since the folder itself may not exist yet.
- **A folder that overlaps ZZMI's Mods folder** (`libraryOverlap`, [`configuration.md`](configuration.md) §2) is refused, with the reason worded for the case (is, leads to, inside, holds), and Continue is disabled while it is selected.

Two lines of the board are corrected. The map's library line says each mod has its own folder, where the board says one folder per character. The note under it says the library can be changed later in Settings, where the board says it can be moved: the app has no Move library, and Settings' Change points it at a folder the user moved.

Continue makes the folder when it doesn't exist and writes the setup (§1). A refused overlap stays on the step with the reason under the folder, until another folder is selected. Any other write that fails stays on the step with an error naming what wasn't saved.

## 6. Bring in mods you already have

ZZMI's Mods folder often holds mods put there by hand, as real folders. This step moves them into the library and puts a link where each was, so the game loads exactly what it loaded before.

The list is every real folder directly in the Mods folder whose name doesn't start with `.`. Links stay where they are and aren't listed, as do loose files and the app's own leftovers, whose names start with `DISABLED.zzz-mod-manager.`. A folder whose name starts with `DISABLED`, which ZZMI doesn't load ([`configuration.md`](configuration.md) §2), is brought in off; any other, on. The mods are grouped by the character detected the way an import detects it, and all are ticked. Unticked ones stay in ZZMI as they are, and the app leaves them alone.

Nothing can be brought in while the list is read, also when the step is opened again, so a list read before, perhaps of another ZZMI folder, can't be used meanwhile. Back and Continue read the list again; a list that answers after a newer one, or after the moves began, changes nothing, and the moves run once. A Mods folder that doesn't exist reads as nothing to bring in; one that exists but can't be read says so, with Try again, since an empty list would hide its mods. A folder's size is measured after the list shows, one folder at a time, so a large Mods folder doesn't hold up the step.

**Bring in** moves the ticked folders one at a time, in the order of the groups. For each:

1. **The name in the library** is the folder's name without every leading `DISABLED`, each with the spaces, dots, `_` and `-` after it, since ZZMI would skip a link under such a name. A name the Library would hide, starting with `.` or `__`, loses those, and a character a mod name can't have (`\ / < > : " | ? *`) becomes a space. Dots at the end go, and a name Windows keeps for a device, such as `CON`, gets a `_` in front, so every folder brought in is shown in the Library, listed on the picking screen by the name it gets; a name that would be left empty is `Mod`. A name the library already has, or that another entry in the Mods folder has, in any letter case as an import compares names, gets ` (2)`, ` (3)` and on, so the link made for it never takes the place of anything there; with the first thousand numbers all taken, the folder stays where it is.
2. **The move** is a rename when both folders are on one file system, which keeps any links inside the folder. A copy to another file system can't make links again, so there a folder holding a link at any depth stays where it is, as does one the library's drive has no room for, checked as an import checks it. Otherwise the folder is copied into a hidden temporary name in the library, starting with `.zenith-bringing-in.`, and renamed into place; the game still loads the original, and the library has the mod off. Then the original is renamed aside in the Mods folder under a `DISABLED.zzz-mod-manager.` name, which ZZMI doesn't load, and only then deleted. At no moment is the mod in neither place: a crash before the rename aside leaves the original loading as before beside an off copy in the library, and one after it leaves the mod in the library and the original under a name ZZMI skips. A copy that fails is deleted and the original stays. When the original can't be renamed aside, the copy is deleted from the library and the original stays as it was; when that delete fails too, the mod is in both places, the copy off in the library, and All set says so. When the original is gone before it can be renamed aside, the copy is kept and reported as moved. An original that can't be deleted at the end is logged and left under its aside name. A copy that a close or a crash left under its temporary name is deleted the next time the list is read, before the moves start, and on the library's first read each time the app starts, which is what catches one left by a first run that was then marked complete. Only folders directly in the library whose names start with exactly `.zenith-bringing-in.` are deleted, each logged, and never while a bring-in runs.
3. **The record** is what an import writes: a uid, the detected character and the auto tags.
4. **A folder that was on** is turned on through the normal path, which links it under its library name and places its shader files ([`shader-fixes.md`](shader-fixes.md) §3). One at a time doesn't apply here: the game loaded all of them before, and the point is that it loads the same. A mod whose turning on is refused, or fails for any other reason, stays in the library, off, and All set names it.

**Stop** lets the mod being moved finish and moves no more, so nothing is left half-way; the ones left stay in ZZMI's Mods folder as they are. Closing the app does the same: the window's close waits for the mod being moved, as it waits for an import, during first run as after it. There is no Back once the moves start.

A folder that can't be moved, such as one whose files the game holds open on Windows, stays where it is. All set names every mod that stayed, was left behind by Stop or is in the library off when it was on, each with its reason. **Skip** finishes without moving anything. Every move and every failure is logged with both paths.

## 7. What is not done

- Wine builds, gamescope and scripts are set in Settings, not here.
- The app never edits XXMI's config, and never moves or copies an XXMI install.
- The search doesn't follow arbitrary folders: a ZZMI elsewhere is chosen with Choose a different folder.

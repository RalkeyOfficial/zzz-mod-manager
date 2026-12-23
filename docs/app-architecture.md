# App architecture — the layers of `lib/`

**Scope:** how `mod_manager_flutter/lib/` is put together — the layer boundaries,
the service layer, the platform abstraction, and our GameBanana client.

Not in scope: GameBanana's own wire protocol
([`gamebanana-api.md`](gamebanana-api.md)), or any of the subjects with their own
doc. This file is the map; the rules that must never be missed are in the
[`CLAUDE.md`](../mod_manager_flutter/CLAUDE.md) files.

---

## 1. Layers

- **`main.dart`** — app entry. Initializes `window_manager` with a hidden title bar and wraps the app in a Riverpod `ProviderScope`.
  `MaterialApp.builder` puts `ZenithTitleBar` (`screens/shell/`, mounted by `AppFrame`) above every page, the first-run screen included, since nothing else can move the window.
  `MainScreen` is `AppSidebar` + `AnimatedSwitcher` + `AppStatusBar`; the switcher shows the page for the `AppDestination` in `destinationProvider` (characters, all mods, updates, loadouts, browse, settings). Loadouts is `LoadoutsScreen`, the saved loadouts and what applying one changes ([`loadouts.md`](loadouts.md)). Settings holds its own list of sections, Storage and About among them ([`configuration.md`](configuration.md) §5).
  Characters, All mods and Updates are the Library's three views and one page, `ModsScreen` under one key, so moving between them keeps it ([`library-screen.md`](library-screen.md) §1).
  **The pages are keyed children with no keep-alive**, so the inactive page's `State` is *disposed* — which is why nothing a page owns may be the only copy of something another surface needs.
  The library is the case that decided the rule: it belongs to `libraryProvider` (§3), not to the Library page.
- **`services/`** — all business logic.
- **`utils/state_providers.dart`** — the **central Riverpod provider registry**.
  All app state (current page, the character on screen, mods, theme, locale, One at a time) is declared here.
  Add new global state here, not ad-hoc.
- **`core/constants.dart`** — `AppConstants`, including `appVersion`, the single
  source for everything that *says* the version (UI badge, GameBanana User-Agent).
- **`core/type_scale.dart`** — the app's one type scale, from the v3 design. Unbounded for display and headline roles
  (40/34/28 at 800, 26/24/20 at 700), Geist for the rest (titles 17/15/14 at 600, body 14/13/12, labels 13/12, and 11/600
  for a badge or counter), with `bodyMedium` at 13 as running text. `ZenithType` carries what Material has no role for:
  the tracked-out caps label, Geist Mono for paths and file names, the keycap size, the wordmark and the watermark initials.
  Every `Text` takes its size from a role on the theme — `bodyMedium` to be read, `bodySmall` for the line explaining it,
  `labelSmall` for a badge or counter — never a `fontSize:` literal, since a literal is invisible to the scale
  and a screen written with them drifts from the rest of the app.
  Theme styles are `inherit: false` and carry the surface's text colour, so text inside a button or chip drops its style
  and takes the widget's own role rather than overriding its colour.
  The widget-test harness mounts the app's own theme (`buildAppTheme`, dark, violet), so a layout test at 480px measures the text and the controls the app renders.
  Markdown has its own scale in `MarkdownScale` (§2), built on the same 13px body.
  The fonts are bundled as static weights in `assets/fonts/`, with their OFL licences registered by `core/font_licenses.dart`:
  a variable font's weight axis does not follow `FontWeight`, and the app never fetches a font at runtime.
- **`core/palette.dart`** and **`core/app_theme.dart`** — every colour the app paints with, and the theme built from it.
  `ZenithPalette` holds the dark ink and light paper grounds, the four accents, amber for updates, red for missing and
  destructive, blue for information, the badge pairs and one portrait tile per element. It is a `ThemeExtension`, so a widget
  needing a colour Material has no slot for reads `ZenithPalette.of(context)` rather than writing a literal.
  The colours drawn over a mod's cover art are the same on both grounds, since the art under them is: `artworkScrim`, `onArtwork`, `artworkLine` for a badge's border, `artworkTitle` for a heading such as the mature veil's, and the `badgeOverArt` badge built from them.
  Every primary, default, ghost and icon button draws on itself what the canvas's `ButtonStates` board draws (`core/button_feedback.dart`): its fill and border stay in every state, and its text colour at rest goes over the fill at 8% under the pointer and 16% while pressed, in over 60 ms and out over 150 ms, so a dark-text button darkens and a light-text one lightens in either theme and with any accent. A ghost button's text turns to `text` under the pointer while the overlay keeps its grey (`text2`), as the canvas draws it.
  The press starts on the pointer's down, not on the button's `pressed` state, which a button in a scrolling list only reaches 100 ms later or at the release. A style with an overlay of its own (`styleFrom(foregroundColor:)` sets one) keeps it and gets none of this, so the two never add up; every call site on the v3 screens, the first-run screen's included, that sets a foreground also sets `overlayColor: Colors.transparent`, so none of them shows Material's ink.
  A segment of a `SegmentedButton` takes no background builder, since the segmented button passes its segments only part of the style, so its hover and press are Material's highlights in the same colours, the press set so the two stacked make 16%.
  While pressed the whole button shrinks to 97%, fill and border included, in over 60 ms and out over 150 ms on the canvas's `cubic-bezier(.2,.8,.2,1)`, and not at all with reduced motion. A theme cannot wrap a button in a transform, and Material paints the fill and border from the button's shape, so the shape shrinks: the themes' shape is `pressShape`, which reads how far into the press each button is (kept by `ButtonFeedback`, keyed by the button's set of states) and returns a `PressedBorder`, and the label shrinks inside the feedback layer. A call site whose style sets `shape` passes it through `pressShape`, as `smallButtonStyle` does, or only its label shrinks. Material's own easing of a state change (`animationDuration`) is off, so the press runs on the canvas's timing and a colour change is instant, as on the canvas. The one exception is first run's Get started, whose board (`OnboardingWelcome`) gives it a press of its own (95% in 80 ms, springing back over 350 ms), so its `ButtonFeedback` takes `press: false` and the button moves itself, keeping the overlay and the focus ring.
  A button whose action waits on disk, network or the game shows it working through `WorkingAction` (`core/button_working.dart`): the action wraps its wait in the `WorkSpan` it is handed, leaving a question asked first outside it. The working state shows once the wait has run 200 ms and stays at least 500 ms, without holding back the result: the 8% overlay, no press, presses ignored, and a spinner turning every 0.8 s (2.4 s with reduced motion) in the label's place, the label still laid out so the width stays, or in the icon's place for a button whose icon is a `WorkingIcon`. Only the button that started a wait shows it: the check buttons are off while any check runs, and the one that started it stays on, showing it, though its caller has turned it off. Once its wait is over and the rest of its action still runs, such as a check writing what it found before its results screen, a button is off rather than at rest and ignoring a press.
  Wired: Check all for updates (All mods, Updates), the selection bar's Check for updates, Check them now, Launch game (the launcher's start), Delete on a mod's page and details panel (the delete, after its question), and on the History tab Restore (the copy, after its question), Take out (the write, after its question) and Reinstall (the fetch of the mod page, before the update window, which has its own). A button that hands a download to the queue, such as Install and Update in Browse, returns at once and shows none.
  Keyboard focus draws a 2px accent ring 2px out from the button's edge, the canvas's `:focus-visible`; the gap keeps it visible around a button filled in the accent. It uses the readable accent (`accent`: violet, or the accent darkened for paper) rather than the primary button's fill, so it stays visible on paper whatever the accent. The ring is drawn in the nearest `Overlay`, because a button with a background builder clips to its shape and a border set by the call site would replace a ring drawn as the border. Only the focused button adds it, as an overlay entry painting at the button's place in the overlay (`getTransformTo`), clipped to the boxes of every scroll view the button is in so it never draws over what a view scrolls under. The button can move with nothing telling it (an outer list scrolling, a layout shift, an ancestor's animation), so after every frame while the ring shows its place and clip are measured again and it repaints when they changed; a post-frame callback asks for no frame of its own, so a still screen costs nothing, and a button without focus costs no layer. The entry can outlive its button by a frame, as a menu's focused item does when the menu closes, so the button's place is read from its render object, which is detached once its element is inactive, and never looked up through the element, which throws. A button with no `Overlay` above it, a notification's, draws the ring as its border instead (`focusRingOr`, with `clipBehavior: Clip.none`), and a `SegmentedButton`, which clips its segments, is wrapped in `KeyboardFocusRing`.
  The ring follows the keyboard only: `KeyboardFocusHighlight`, above the `Navigator`, hides every focus highlight on a pointer press and brings it back on a key other than a modifier alone. A click takes no focus from the button Tab left focused, and Flutter's own highlight mode stays on the keyboard's for a mouse on a desktop, so without it the ring would stay on that button.
  Rejected: overlays and a ring done through Material's ink. Its pressed highlight fades in over a fixed 200 ms and only from the button's `pressed` state, so a quick click in a list shows nothing.
  `buildAppTheme` maps it onto the Material colour scheme and sets the component themes (buttons, fields, chips, checkboxes, dialogs, menus) to the design's sizes; on paper the accent is darkened to read, and the primary button takes the canvas's `ButtonStates` fills: violet darkened with white text, ink with paper text for the *Paper* accent, and lime's and teal's own bright accent with ink text. Those fills belong to the primary button alone: on paper the colour scheme's `primary` and `onPrimary`, which older screens use for text and icons, are the readable accent and its text colour, and `error` is the darker `redText`, while the danger fill is the canvas's `#D2392B`.
  The *Paper* accent fills only the primary button and a selected chip, and keeps violet for everything else the accent marks (configuration.md, Appearance).
  The switch is `ZenithSwitch` (`screens/components/zenith_switch.dart`), because Material's switch track is a fixed 52×32 and the design's is 38×22.

## 2. Markdown rendering

`utils/markdown_style.dart` is the one definition of how rendered markdown looks
(`buildMarkdownStyleSheet` plus the `MarkdownScale` tokens it derives from). Every
description surface goes through `utils/markdown_description.dart`, which builds
from it — **a second style sheet anywhere is a bug.**

Library quirks it works around, all of which look like mistakes:

- a `hr` builder is **ignored** (the widget overwrites it), so the rule is shaped
  entirely by `horizontalRuleDecoration`;
- `fitContent` must be `false` or every block shrink-wraps to its text;
- a fenced block reuses the inline `code` style — including its chip background —
  unless a `syntaxHighlighter` cancels it.

Vertical rhythm is split in two on purpose: `blockSpacing` is the gap between *any*
two blocks, while `pPadding` tops paragraphs up to a full blank line apart.
`<br><br>` (how GameBanana writes a paragraph break) must look like the empty line
a browser shows, and a run of blank lines keeps its height instead of collapsing —
markdown would otherwise flatten `<br>`×6 to the same break as `<br>`×2.

## 3. The service layer

- **`ApiService`** (static facade) — lazily initializes and holds the singletons of
  `ConfigService` and `ModManagerService`, and is what screens call for the
  config-backed settings (paths, language, sort, the switches) and the activation
  toggles. **Anything on `ModManagerService` itself is reached through
  `modManagerServiceProvider`**, never through `ApiService.getModManagerService`:
  the provider is the one seam a test overrides to hand a widget a library of its
  own, and a facade call beside it is a second path that override cannot see.
  A flow that outlives its widget reads the provider through the app's
  `ProviderContainer` rather than a `WidgetRef`, which throws once the widget is
  gone. Despite the name it makes **no network calls** — remote work belongs to the
  GameBanana layer, which is reached through a Riverpod provider instead precisely
  because a static singleton can't take an injected transport.
- **`ModManagerService`** — core mod logic: scans the mods folder, creates/removes
  links, tracks active mods, imports mods, auto-detects characters, reads keybinds.
- **`ConfigService`** — persistence. **Dual storage**: writes through both
  `SharedPreferences` and a JSON `config.json`. See
  [`configuration.md`](configuration.md).
- **`IniParserService`** — lists the `.ini` files ZZMI loads from a mod folder and parses them into keybinds; `IniFilesStamp` is what tells a scan whether a mod's keys must be parsed again ([`library-screen.md`](library-screen.md) §12), and `readKeybinds` runs both over many folders on a worker isolate (§3).
- **`ArchiveService`** — extracts `.zip` in-process (`archive` package) and
  `.rar`/`.7z` by shelling out to 7-Zip: the copy bundled with the app first (below), then a system one.
  The system lookup is `where 7z` and the Program Files `7-Zip\7z.exe` on Windows, and `7z`, `7za`, `7zr` on PATH, in that order, on Linux.
  Only the full `7z` reads `.rar`; `7za` and `7zr` are reduced builds that handle `.7z` but not RAR, including the ones Arch's `7zip` package installs.
Nothing here reloads mods in the running game. That is deliberate and
[`mod-reload.md`](mod-reload.md) is why.

### The bundled 7-Zip

The portable builds ship their own 7-Zip, because without one the `.rar` and `.7z` mods that make up most of GameBanana cannot be installed, and nothing behind a portable build can supply it.
`ArchiveService._locateBundled7Zip` looks beside `Platform.resolvedExecutable` and in a `tools/` beside it, for each name on `PlatformService.bundledSevenZipNames` (`7zzs`, `7zz` on Linux; `7z.exe`, `7zz.exe` on Windows), before any system copy.
The AUR package bundles nothing and declares `7zip`, so pacman keeps it current.
No pub package covers this: `archive` has the 7z codec but not the container and no RAR, `rar` skips Linux and Windows entirely, and `unrar` is RAR-only.

- **Never bundle `7za`.** 7-Zip's own readme calls it "reduced formats support", and RAR is among what it drops, so it would be found, run, and decline the one format the bundle exists for.
  Windows ships the `7z.exe` + `7z.dll` pair from `7z<ver>-x64.exe`, not `7za.exe` from "7-Zip Extra".
- **Linux ships `7zzs`, the statically linked build.** A portable tarball runs against a libstdc++ it cannot know, which a dynamic binary cannot promise. It is 3.6 MB against `7zz`'s 2.9 MB.
- **The version is pinned in both workflows** (`build-linux.yml`, `build-windows.yml`), because 7-zip.org serves each build at its own `/a/` URL with no "latest" alias, so a bump is a deliberate act.
  Both fail the build if the binary cannot report `Rar5`, so the packaging cannot silently regress to shipping an extractor that cannot open a `.rar`.
- 7-Zip's `License.txt` ships beside it as `tools/7-Zip-License.txt`; it is LGPL.

Not verified from a built artifact. The Linux fetch has been run by hand and the binary lists `Rar5`; the Windows step and the installer's `[Files]` entries for `tools/` have not run.

### The platform abstraction

The most important architectural decision. `PlatformService` (abstract) defines symlink creation, removal and replacement, reading where a link points and comparing paths as the platform does, listing the dead links in ZZMI's Mods folder, app-data paths, the system description for the log header, free space on a volume, opening folders and URLs, and moving a mod's folder to the system trash (`gio trash` on Linux, `SHFileOperationW` on Windows; [`deleting-mods.md`](deleting-mods.md) §2).
`PlatformServiceFactory.getInstance()` returns `LinuxPlatformService` (real symlinks) or `WindowsPlatformService` (a directory symlink, or a junction where a symlink is refused). Windows links are made and told apart through the Win32 API (`services/windows/`), never through `cmd`, which would read `&`, `^` or `%` in a folder name as its own syntax.
Each path goes to Win32 in its long-path form (`\\?\C:\…`, `\\?\UNC\server\share\…`), so a link whose path passes 260 characters can still be made. A symlink's target is the exception where it fits, since the symlink keeps it as the name `dir` and Explorer show. The symlink is tried once more without its unprivileged flag only when Windows refuses that flag (`ERROR_INVALID_PARAMETER`, Windows 10 before build 14972), as dart:io's `Link.create` does, so any other failure is reported with its own error. A junction is the fallback only when the symlink fails for want of rights (`ERROR_PRIVILEGE_NOT_HELD`, Windows without Developer Mode); a symlink that fails for another reason, such as a links folder on exFAT, fails with its own error, since a junction would hide it, and is reported as a plain failure to turn the mod on. A junction leads only to a local folder, so a link to a network share or a mapped network drive is made only as a symlink: where that fallback would be needed, the link is refused rather than left as a dead junction. That refusal is the one link failure the platform service throws (`NetworkLinkRefused`) rather than returns as false, with the old link untouched, so the user is told why: the card's switch, bulk Enable and a library change each say that a mod on a network folder can only be turned on with Windows Developer Mode on.
A symlink to a mapped network drive leads to the share it is mapped to (`WNetGetConnectionW`), not its letter, since the game, started elevated through the launcher, may not see the user's drive letters; when the share can't be read, the letter is kept and that is logged. Paths compare with a mapped drive's letter read as its share, so such a link still reads as the mod's own while the library path uses the letter. A symlink to a network folder is stored as `\??\UNC\server\share\…`, which Dart's `Link.target` hands back as `UNC\server\share\…`, and reading it gives that back its `\\`. "Open folder" goes through `ShellExecuteW` as well, since `explorer.exe` given a path reads a comma in it as a separator. `WindowsLinkCalls` holds the Win32 calls, so making and replacing a link are tested against a fake on Linux. The Recycle Bin call is `WindowsTrashCalls`, with the same seam. Not yet run on Windows.

**Never branch on `Platform.isX` for these in business logic** — add a method here
and implement it in both subclasses.

### Pure units beside the services

Each is a pure function so its rule can be tested with no I/O, and each has a doc
that owns its reasoning:

| Unit | Answers | Doc |
|---|---|---|
| `installed_mods_index.dart` | do I already have this remote mod/file? | [origin-tracking](origin-tracking.md) §9 |
| `origin_status.dart` | what may the card's status slot render? | [origin-tracking](origin-tracking.md) §4 |
| `origin_summary.dart` | what is already recorded, and how strongly? | [origin-tracking](origin-tracking.md) |
| `origin_resolution.dart` | which published file is probably yours? | [origin-tracking](origin-tracking.md) |
| `bulk_resolution.dart` | the same, over a whole library | [origin-tracking](origin-tracking.md) §7 |
| `update_check.dart` | is there a newer version, and how sure are we? | [update-checks](update-checks.md) |
| `bulk_update_check.dart` | the same, over `Mod/Multi` | [update-checks](update-checks.md) |
| `metadata_autofill.dart` | what may an install copy from a mod page? | [metadata-autofill](metadata-autofill.md) |
| `update_apply/` + `backup/` | how is an update written, and undone? | [applying-updates](applying-updates.md) |
| `folder_contents.dart` | the one walk of a mod-shaped folder | [applying-updates](applying-updates.md) |
| `palette_search.dart` | what does a palette query find, and in what order? | [command-palette](command-palette.md) |

### The library is a provider, and the root of everything about it

`libraryProvider` (an `AsyncNotifier` in `state_providers.dart`) owns the scan and holds its result: every mod, once each, flat.
In a development build the scan skips a mod folder that leads outside the sandbox through a link, and logs a warning ([`dev-sandbox.md`](dev-sandbox.md)).
**Everything else about the library is derived from it** — `modsProvider` is the plain-list view for readers that cannot await, `installedModsIndexProvider` builds `InstalledModsIndex` over the same read, and the Library's character list (`libraryGroupCountsProvider`, `currentCharacterSkinsProvider`) is derived from it, so it follows a change made on any page.

Three rules follow, and breaking any of them produces a wrong answer rather than an error:

- **A screen may not own the library.** The Library page is disposed while the user is anywhere else (§1), so a library kept in its `State` is unrefreshable exactly when installs are happening.
  A patch destination prompt asking such a list which folders exist is told every one except the mod installed a minute earlier.
- **Whoever changes the folder invalidates the library**, and never just something derived from it. `ref.invalidate(installedModsIndexProvider)` alone rebuilds the index from the same cached scan, which answers for the library as it was.
- **A question asked mid-install reads the disk**, not the provider — the archive is being unpacked, so nothing has invalidated anything yet.
  That is the rule `test/modal_freshness_test.dart` pins, and the two readers of it are the patch destination prompt and the sibling preview.

A refresh is not something to design around, the one on every return to the window included.
Over made-up libraries of 100 files a mod, in a debug-mode test, a scan takes:

| Mods | First scan | Later scans | Longest hold on the UI isolate |
|---|---|---|---|
| 100 | 70 ms | 30 ms | 5 ms |
| 300 | 220 ms | 92 ms | 15 ms |
| 1000 | 700 ms | 310 ms | 50 ms |

Building the index over it is **under 1 ms**.

**The in-game keys are read on a worker isolate** (`readKeybinds`), every folder's in one go: the listing of each mod's files, their stamps, and the parse of the `.ini` files that changed.
A first scan parses every `.ini` of the library, and on the UI isolate that holds the window for about 0.4 seconds at 1000 mods.

**An unchanged rescan publishes nothing.** `rescan()` compares what it read with what it holds (`listEquals` over `ModInfo`'s value equality) and keeps the old list when they match, so a rescan that found nothing changed doesn't rebuild the grid.
`library-screen.md` §4 is what that guard costs when a field escapes it.

**One walk at a time.** At launch the provider is read from two places within a frame of each other — the bulk update check's plan reads it from above the pages, then the Library page mounts and asks for a scan of its own.
A `rescan()` that finds a scan already running waits for it rather than starting a second walk of the same folder alongside, and waits until it is published — the caller's next act is to read the library, and a rescan that returned early would hand the grid an empty list to draw.
Then it walks once more, or joins a walk that started after it began waiting: the running walk may have read the folder before the caller's change, as a scan on return to the window does midway through a bulk Enable. A walk that finds nothing changed publishes nothing, so the extra walk costs one scan.

**A scan never overwrites an edit or an invalidate that came in while it was walking.** A rename or a delete (`put`) publishes what it already knows, and an invalidate after an install or an update starts a new read of the folder, so a walk that started before either is the older answer however late it lands.
It isn't published, failed or not, and another walk reads the folder as it is now, until a walk ends with nothing come in while it ran. That holds for the read an invalidate starts too: an edit made during it is followed by a walk, rather than kept, since the edit's list was built from the library as it was before the invalidate.

`folder_contents.dart` excludes `.zzz-mod-manager/` throughout: a sidecar image
counted as a shipped resource would make a patch look complete.

## 4. The GameBanana client (`services/gamebanana/`, `services/http/`)

Read-only client for `apiv13` — browse, search, mod detail, category tree. Read
[`gamebanana-api.md`](gamebanana-api.md) before writing any request.

- **`GameBananaClient`** — the only public entry point, reached via
  `gameBananaClientProvider` (never construct one in a widget: the response cache
  is meant to be shared). **JSON GETs only** — file downloads belong to
  [`downloads.md`](downloads.md).

  **One method per endpoint, and no method that isn't an endpoint.** The whole
  surface is `browseMods`, `searchMods`, `topSubs`, `modProfile`, `modsMulti`,
  `modUpdates`, `categories` — plus `close`. That is the rule that keeps upkeep
  proportional when the API changes, and two consequences of it are easy to
  misread as gaps:

  - **There is no file-list call.** GameBanana returns a mod's files *inside* its
    profile (`_aFiles` / `_aAlternateFileSources` → `GbMod.files` and
    `archivedFiles`), so `modProfile` already carries them. A separate `files()`
    would be a second request for data we are handed.
  - **There is no by-url call.** A url becomes an id in
    `utils/gamebanana_url.dart` — pure, and therefore reachable by the offline
    origin backfill, which is why it lives there rather than here — and callers
    pass the id. A `modProfileByUrl` convenience wrapper existed and was removed
    once every call site had gone to the util directly; it is the shape this rule
    exists to prevent, since it made the client's surface look like it had two
    ways in when it has one.
- **`HttpTransport`** (`services/http/`) — **the single seam** between our network
  code and the outside world for JSON, with `PackageHttpTransport` as the real
  implementation. Every GameBanana test injects a fake through it and runs with no
  network; if a test here ever needs connectivity, the seam is in the wrong place.
  Note `http.Client` exposes no `badCertificateCallback`, so the old inline
  download code's blanket SSL bypass cannot be inherited here.
  - **`ImageFetcher`** is a **second, tiny** seam beside it rather than a `bytes`
    method on it: `HttpTransport.body` is a decoded `String` precisely because
    everything above it is JSON, and widening that interface would put a binary
    body on the one type every GameBanana test fakes. It is not the file
    downloader either — a preview image is ~115–310 KB and wants a plain GET with a
    timeout. `fetch` returns **null** on any failure, because every caller's answer
    is "skip this image": a gallery one short beats an install that reports failure
    after the mod is already in place.
- **`GameBananaEndpoints`** — pure `Uri` builders, kept separate so request shapes
  can be asserted with no transport. Browse is built on `Mod/Index` (not `Subfeed`,
  which supports neither filters nor sort). **One builder per method above and no
  others**, so the two files stay in step and neither accumulates a url for a
  request nobody makes. `Mod/<id>/DownloadPage` is the one the API offers and this
  app does not use, and the reason is not batching: it returns just the file lists
  and the trashed/withheld flags, so it is missing four of the six fields the
  update comparator reads — and a one-id `Mod/Multi` is both complete and *smaller*
  (measured: 7.7 KB against 8.1 KB). Its captured response and parse test are kept
  (`test/gamebanana/gb_parse_test.dart`) — evidence about an undocumented API costs
  nothing, an unused `Uri` builder does.
- **`GameBananaResponseCache`** — in-memory, keyed by full `Uri`, TTL from the
  server's `cache-control: max-age` when one is sent. **apiv13 sends none**, so the
  10-minute default is ours. Injected clock. **A user-initiated refresh has to be
  able to bypass it** — re-issuing the same request otherwise hands back the
  byte-identical page for ten minutes, i.e. a refresh control that cannot refresh.
  Keep the bypass scoped to that explicit action.
- **`GameBananaErrorMapper`** — status + body → typed `GbException`. Backoff is
  **reactive** (429/503 only); a 400 is never retried, since it means our url is
  wrong.
- **`models/gamebanana/`** — `Gb`-prefixed **wire DTOs**, one type per file. Not
  domain models; `ModInfo`/`ModMetadata` are ours. `GbMod` is deliberately lenient
  because Index, ProfilePage and Multi return three different subsets of the same
  object: `idRow` is the only required field, and **null means "not in this
  response", never "zero"** (`files == null` is "not requested", `[]` is "none
  published").
- **`utils/gamebanana_url.dart`** — pure `source_url` → mod-id parsing, kept
  outside the client because the offline metadata backfill runs it during a normal
  scan with no network. A `/dl/<id>` link is a *file* id and correctly yields null.
- **`content_filter.dart`** — pure (visibility hint, user setting) → show / blur /
  omit. The API filters nothing itself, so **this is the entire NSFW filter**.
  Default is `blur`, the only value wrong in neither direction: `show` would
  un-blur adult content on a corrupt setting, `hide` would silently empty the grid.
  `ContentFilterMode.parse` degrades anything unrecognised to `blur` for that
  reason. Applied to already-fetched records, so toggling re-filters without a
  request — and a page of the grid can therefore add fewer cards than it fetched.
- **`file_selection.dart`** — preselects a download **only when the mod publishes
  exactly one file**; anything else returns no default with a reason the UI shows.
  Not laziness: [`gamebanana-api.md`](gamebanana-api.md) §6 measured that
  `_sVersion` is routinely null on *every* file with the version written into
  `_sDescription`, and that a mod's current files are often a main file plus
  patchers plus demos. There is no orderable version and no reliable "main file"
  marker, so any multi-file default would be a guess — and guesses may inform,
  never drive.

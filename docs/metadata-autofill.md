# Metadata autofill at install

Reference for what a marketplace install copies from a mod's GameBanana page into the
new mod folder — description, author, character, tags and gallery — and the rules that keep
it from overwriting something better.

**This documents what the code does today.** Where behaviour is planned but not
implemented, it says so.

> Scope: the autofill pass only. The **shape** of the fields it writes is
> [`metadata-schema.md`](metadata-schema.md#2-metadatajson--the-per-mod-sidecar);
> the identity half of an install — which remote mod and file this is — is
> [`origin-tracking.md`](origin-tracking.md); the remote fields it reads from are
> [`gamebanana-api.md`](gamebanana-api.md#5-the-mod-object).

Related: [`../CLAUDE.md`](../CLAUDE.md) for the service/layer architecture.

---

## Why it exists

A mod installed from the marketplace used to arrive with an `origin` block and
nothing else — no description, no gallery, no tags, no link back to where it came
from, and a character only if its folder name happened to contain one. The mod page
it came from knows all five, and the profile response was already fetched to render
the file list, so four of them cost nothing.
`ModMetadataRepository.applyRemoteMetadata()` writes them, once, right after the
import.

## The units

Two pure units, plus the I/O layer around them — split this way so every judgement is
testable with no filesystem and no network:

| Unit | Owns |
|---|---|
| `services/gamebanana/remote_mod_metadata.dart` | Translating a `GbMod` into `RemoteModMetadata` — *what the page is worth*. Pure. |
| `services/metadata_autofill.dart` | `planMetadataAutofill()` — *what may be written*. Pure. |
| `ModMetadataRepository.applyRemoteMetadata()` | The I/O: fetch, store, save. |

## The one rule: fill absence, never displace

It is not politeness. A mod folder can arrive carrying somebody else's sidecar —
`_copyDirectory` copies `.zzz-mod-manager/` wholesale, and the sidecar format
deliberately *keeps* the user-facing half of an inbound one (only `origin` is
dropped, see [`origin-tracking.md`](origin-tracking.md#2-where-an-origin-comes-from)).
So "this field is already set" routinely means "the author wrote this", and their
text is better than the mod page's copy. Applied per field, so a folder with a
description still gets a gallery.

The tracking dialog's "Download the description, images and tags from GameBanana" runs this same fill, off by default, and its note says so: it fills in only what the mod is missing and replaces nothing it has. Replacing the description with the page's is Edit info's "Use GameBanana text".

## What each field is filled from

| Field | Source | Notes |
|---|---|---|
| `description` | `_sText`, converted | HTML upstream, markdown here, through `utils/html_to_markdown.dart` — shared with the editors' paste-as-markdown so the two conversions can't drift. |
| `author` | `_aSubmitter._sName` | Filled when the sidecar has none, so a mod shows who made it before any check has fetched its page. The user's own edit in Edit info replaces it and is never overwritten. |
| `character_id` | the **category** name | Not the mod name, not the tags. Under Character Skins the category is the character's full in-world name, picked from a list; `detectCharacterId()` resolves it, and a member's category gives its agent. On a marketplace install it is passed *into* the import and replaces folder-name detection — see below — and the user's pick under the mod page's Install for replaces the category ([`marketplace.md`](marketplace.md) §5). |
| `character_member` | the **member's category**, when the mod is filed under one ("Eldreda Sunbringer" under "Sunbringer") | Filled only together with `character_id`, never on its own: a mod that already has its character keeps its member, or the whole agent, as it is ([`agent-members.md`](agent-members.md) §4). |
| `tags` | `_aTags`, flattened | All-or-nothing: a non-empty local list is a curation, and merging into it would produce a set nobody chose. |
| `images` | `_aPreviewContent`, fetched | The only field that needs the network, because our `images` are paths inside the mod folder. Comes from the mod's **profile**, which is what carries the full gallery — a listing record holds only the cover. |

Five decisions inside that are load-bearing rather than arbitrary:

- **No link is written, because the install already recorded which mod this is.**
  The page's own url and a url built from the id say the same thing as
  `origin.mod_id`, and a stored copy would be a second answer to the question the
  block exists to answer — editable where the block is not, and read by nothing.
  Every link the app shows is built from the block instead
  ([`origin-tracking.md`](origin-tracking.md#2-where-an-origin-comes-from)). So a
  page with no description, tags, character or gallery is genuinely `isEmpty` and
  no sidecar is written for it, which is what makes the early-out worth having
  again.

- **The character comes from the category because that mapping is exact, and
  measured.** All **67** children of Character Skins resolve to a roster id, and
  **none** of the 4 root categories or the 22 Bangboo categories falsely matches one.
  A test pins the 67/0 result as a canary: if GameBanana adds a character our roster
  doesn't know, it fails and names it.
  The category is found by its id in the Character Skins tree, two levels deep, so a mod filed under a member's category ("Eldreda Sunbringer") gets the agent and that member, and one filed under the agent's own category gets the whole agent ([`gamebanana-api.md`](gamebanana-api.md) §9).
  Without the tree, when it can't be fetched, only a mod whose parent is Character Skins maps, by its category's name and with no member: a listing record still finds the agent, and a profile of a member's mod finds none.

  **On a marketplace install it beats the folder name, and it is handed to the import rather than filled in afterwards.**
  The category is the author's own filing; a folder name is a guess made by substring matching, and the two disagree in the case that matters — a Zhao skin published as `Zhao Nicole` reads as Nicole, because the longest matching term wins.
  Filling it after the fact could not fix that: the rule above is *fill absence*, and detection has already filled the slot.
  So `importMods` / `importCombinedMod` take the character as a parameter (`knownCharacters` / `knownCharacter`), with its member beside it (`knownMembers` / `knownMember`), and skip detection for the folders it covers.
  Everything else about the fill is unchanged, and the fill still assigns the character on the paths that were never told one — notably the resolve dialog, which runs against a mod that was installed long ago.

  Two consequences worth stating. **Unassigned is told too**, for a page whose category names no character, such as one filed under `Other/Misc`: the mod is filed under Unassigned, stored as absence, and its folder name is never read. Only an import given no character, a drag-and-drop or a paste with none picked, reads the name.
  And the told character is one fact for the whole archive, so an archive that became several mods files them all under the page's character — which is what a mod page filed under one character is asserting. The folders window starts each mod there, and what the user changes in it is told instead ([`importing-mods.md`](importing-mods.md) §1).
  A genuinely mixed pack cannot be filed under a character upstream, so every folder of it goes under Unassigned unless the user picks a character under Install for.
- **`Software Used` tags are dropped.** Each tag is a badge on the Library's details panel, read as a fact about the mod, so noise there costs more than a noisy sentence in a description does.
  And this is not a marginal family: 3 of the 6 distinct tag values across the captured listings are it.
- **A shipped `Preview.png` keeps the cover slot.** When the gallery is imported, an
  author-shipped preview found at the folder root is written *first*, so nothing
  local is lost or demoted. Rare — 1 of 16 mods in a real library ships one — which
  is exactly why the autofill is worth having. The lookup is
  `utils/shipped_preview.dart`, shared with the scan's own cover fallback so the two
  cannot disagree.
- **Ten images, and the cap is not about bandwidth.** Measured: GameBanana's
  full-size screenshots are web-compressed at ~115–310 KB, so whole galleries of 15
  and 26 images came to 2.3 MB and 5.5 MB against a median mod archive of 21.9 MB.
  The cap is about what a gallery is *for* — the same real library's hand-built
  galleries run 1–7 images (median 3), and a 26-shot marketing gallery copied into
  every mod folder is clutter. Images are stored at full size for the same measured
  reason: only the *cover* publishes a smaller rung at all
  ([`gamebanana-api.md`](gamebanana-api.md#images)).

## Three properties of the I/O half

- **Each image is fetched once, however many mods the archive became.** One archive
  installing as five folders must not mean five downloads of the same screenshot; the
  fetch is a separate pass between planning and writing.
- **It re-reads and re-decides immediately before writing**, for the same reason the
  origin backfill does ([`origin-tracking.md`](origin-tracking.md#3-the-offline-backfill)):
  the fetch is a network await, and a scan runs after every toggle and rename, so a
  user's `save()` can land inside that window.
- **Best-effort, and it never writes an empty sidecar.** A mod arrives installed and
  working, so nothing here may fail an install: an unreachable image is skipped, and
  if *nothing* survives (every image failed and nothing else was missing) no file is
  written at all — the don't-litter rule
  ([`metadata-schema.md`](metadata-schema.md#dont-litter-empty-sidecars)) holds.

Measured end to end against the live API: profile fetch 366 ms, then 827 ms to fill
**two** sibling mods with the same 8-image gallery — 8 downloads, 16 files, 882 KB
per folder.

The bytes seam is `services/http/image_fetcher.dart`, deliberately separate from
`HttpTransport` (whose body is a decoded `String` because everything above it is
JSON) and from the file downloader (which earns its ranges and resume on
hundred-megabyte archives).

## How it reaches the sidecar

`applyRemoteMetadata()` writes through `ModMetadata.replaceUserFields()`, the same
method a user's `save()` goes through, with no `ModInfo` in sight — passing the
existing value for every field it is not filling. That is the save design working as
intended: a user-editable field is replaced wholesale by *whoever* writes, so the way
to leave one alone is to hand back what was already there, never to omit it. See
[`metadata-schema.md`](metadata-schema.md#save-semantics-three-classes-of-field).

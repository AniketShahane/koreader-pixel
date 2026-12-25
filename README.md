# KOReader Pixel

A fork of [KOReader](https://github.com/koreader/koreader) (the free, open-source
e-book reader for Kindle, Kobo and more) with a retro game-terminal look, and
**Explain**: long-press any word and Claude tells you what it means *in that
sentence of that book*.

| Library | Reading | Explain | Options | Sleep | Dashboard |
|---|---|---|---|---|---|
| ![Library](pixel/screenshots/library.png) | ![Reading](pixel/screenshots/reading.png) | ![Explain](pixel/screenshots/explain.png) | ![Options](pixel/screenshots/options.png) | ![Sleep screen](pixel/screenshots/sleep.png) | ![Dashboard](pixel/screenshots/dashboard.png) |

*Screenshots from the Mac simulator at Kindle Paperwhite resolution.*

<p align="center"><img src="pixel/screenshots/transitions.gif" width="320" alt="Halftone transitions: a page turn, then OPTIONS opening and closing"><br>
<em>Halftone transitions: a page turn, then OPTIONS opening and closing, at about the speed of a Paperwhite.</em></p>

> **Status:** runs on a Kindle Paperwhite 12 (2024) and in the Mac simulator.
> Based on KOReader nightly `v2026.07.2-311` (commit `4102790`). The original
> KOReader README is in [README.koreader.md](README.koreader.md).

## What it changes

- **Library:** a big **NOW READING** card on top for the book you're on (cover,
  author, chapter, minutes left, progress; tap it to keep reading), then the
  other books 4 across. Every cover shows whole (never cropped) in a notched
  pixel frame, with the title under it and a block progress bar. ALL / READING /
  DONE / NEW tabs, and a bottom bar with BOOKS / RECENT / FIND / SYNC / OPTIONS.
  Books with no cover get a pixel pattern. Turn the card off in
  **Settings > Pixel theme > Now reading on top of library** (then it's 3 × 2).
- **Reading:** Space Mono text, pixel chapter titles with a dashed rule, a
  header with the title and chapter, and a footer with the page, one square
  per page of the chapter, and minutes left.
- **Explain:** long-press one word for the normal dictionary, which now has
  an **ASK CLAUDE** button for when the dictionary misses the meaning. Select
  several words and tap **EXPLAIN WITH CLAUDE** (the first button). A "CLAUDE"
  box shows MEANING and HERE (tap ▼ MORE for DEEPER), plus related words you
  can tap. To send single words straight to Claude, turn on
  **Settings > Pixel theme > Explain with Claude > Use Claude for single words too**.
- **OPTIONS** (tap the page number bar at the bottom): font, size and spacing with ◀ ▶ (SIZE scales the menus and library too),
  plus CONTENTS / BOOKMARKS / SEARCH. ALL SETTINGS opens KOReader's full panel.
- **Google Drive sync:** tap **SYNC** in the library bar to download new books
  from one Google Drive folder (shared as "Anyone with the link"). Put the
  folder's link in `koreader/gdrive_folder.txt`, or set it in
  **Settings > Pixel theme > Google Drive sync**. It adds any file KOReader can
  open (EPUB, PDF, TXT, DOCX, HTML, MD, RTF, ODT, MOBI, AZW, FB2, DJVU, CBZ,
  images…). Google Docs come down as EPUB and Google Slides as PDF. Links saved
  with your phone's "Save to Drive" share option become an EPUB of the article,
  images included. It never
  overwrites, and it tells you which files it skipped.
  **Books you delete stay deleted.** Deleting a book in KOReader leaves it in
  Drive, and sync won't download it again. To get one back, use **Settings >
  Pixel theme > Google Drive sync > Deleted books**, or upload it to Drive again.
  A book that went missing any other way (say, removed over USB) is downloaded
  again. Books you rename or move, in KOReader or in Drive, and exact copies
  under another name aren't downloaded twice.
  **Automatic sync** (on by default, Settings > Pixel theme > Google Drive sync):
  new files show up on their own. The Kindle checks the folder when Wi-Fi
  connects, shortly after waking, and every 15 minutes while awake. It never
  turns Wi-Fi on, its timer stops while the Kindle sleeps, and a check is one
  small request, so the battery cost is small. With Wi-Fi off it does nothing.
- **File types:** everything stock KOReader opens. Reflowable: EPUB, FB2/FB3,
  MOBI, AZW, PRC/PDB, DOC, DOCX, ODT, RTF, TXT, MD, HTML/XHTML, CHM.
  Fixed layout: PDF, DjVu, XPS, CBZ/CBR/CBT, PPTX, and images (JPG, PNG, GIF,
  WEBP, TIFF, SVG). Zipped TXT, FB2, HTML and RTF open too. AZW3 (KF8) isn't
  supported by KOReader: convert it to EPUB with Calibre.
- **Books in folders:** the library lists every book under the home folder,
  including ones inside folders such as the Kindle's `documents` folder. Turn on
  **Settings > Pixel theme > Show folders in library** to browse folders instead.
- **Halftone transitions:** a quick ink-dot animation whenever the screen
  changes. Page turns, library pages and tabs, the top menu, opening a book
  and going home play 3 frames: the old screen breaks into small dots, then
  the new one forms from big dots that get finer. Popups (OPTIONS, dialogs)
  play 2: they form out of dots when they open and break up when they close.
  Only the part of the screen that changes gets dots; a header that stays put
  stays still. The frames use the fast black-and-white e-ink refresh, and a
  short flash at the end wipes away the specks it leaves, so the page is
  clean. Switch them off (popups/menus and page turns separately) in
  **Settings > Pixel theme > Halftone transitions**.
- **Dashboard:** press power and, before your book, you get only what needs you:
  the few messages that matter with the logo of their app, your next events and one article a day,
  each in its own box. **SAVE** adds the article to your library. The articles can come from a Google Doc of
  your own; tap the title to see that list, with what's read and what isn't. On top is the time and a small strip of sky
  that follows the real weather; tap it for the next 12 hours. Tap the
  book to go back to your page, or the shelf for your library.
  Messages come from a small Android app ([`pixel/phone`](pixel/phone/README.md)) through a
  script in your own Google account ([`pixel/relay`](pixel/relay/README.md)). They are
  encrypted on the phone, and only your Kindle has the key.
  The Kindle goes online for this only when Wi-Fi is already on. Weather is from
  [Open-Meteo](https://open-meteo.com). Settings > Pixel theme > Dashboard.
- **Sleep screen:** the cover of the book as big halftone dots that fade into the page, with the title, chapter
  and a progress bar, the time left in the chapter and the Kindle's battery. With the phone app connected, small icons
  count what's new, what needs you and the events left today, with the time of the next one, as of when you locked it. While
  locked it checks again after 5 minutes and then every 30 (or 60, 180 or never: Check while locked), and on the
  charger every minute.
- **Everything else:** pixel fonts, notched corners, pixel icons and capital
  letters on buttons across KOReader's menus and dialogs.

Every part can be switched off in **Settings > Pixel theme**.

## Try it on a Mac (Apple Silicon)

```sh
git clone https://github.com/AniketShahane/koreader-pixel.git
cd koreader-pixel
pixel/setup.sh      # downloads the matching KOReader builds + a few free books
pixel/run-mac.sh
```

- click = tap, click and hold = long-press, drag = swipe
- **F2** = power button (sleep screen), Page Up / Page Down = turn pages
- tap the top of a page for the menu, the bottom for OPTIONS

For Explain, run `export ANTHROPIC_API_KEY=sk-ant-...` first, or add a key in
**Settings > Pixel theme > Explain with Claude**.

## Put it on a Kindle

**Full step-by-step guide: [KINDLE-SETUP.md](KINDLE-SETUP.md)**: jailbreak (Véra), install, and how to undo it. It's written for a Paperwhite 12th gen on firmware 5.20.1, and most of it applies to other recent Kindles.

In short:

1. Jailbreak the Kindle (see [kindlemodding.org](https://kindlemodding.org/jailbreak-wizard.html) for which method fits).
2. On the Kindle, type `;kpm install koreader` in the search bar to install official KOReader.
3. Download `koreader-pixel-kindlehf.zip` (firmware 5.16.3 or newer) or
   `koreader-pixel-kindlepw2.zip` (older firmware) from
   [Releases](https://github.com/AniketShahane/koreader-pixel/releases), or build it with `pixel/deploy-kindle.sh`.
4. Replace the Kindle's `koreader` folder with the one from the zip. Newer Kindles use
   MTP, so copy with [OpenMTP](https://openmtp.ganeshrvel.com) (they don't show up in Finder).
5. For Explain, put a text file named `claude_api_key.txt`, containing only
   your key, in the `koreader` folder on the Kindle.
6. For the dictionary: **Settings > Dictionary settings > Download dictionaries**
   (for example WordNet, for English).
7. Add **DRM-free** books (EPUB etc.) to `documents`. Books bought from Amazon are locked and won't open.

### Updating over Wi-Fi

On the Kindle: **☰ menu > Update > Check for updates**. It only looks when you
tap it, downloads just the files that changed, checks them, and asks before
installing. Books, settings and your Claude key stay as they are.

Every push to `pixel` builds and publishes an update
(`.github/workflows/pixel-ota.yml`). Builds from before this feature need one
last install by cable.

## Explain and Claude

- Each new word is one request to the Claude API: Claude Sonnet 5.5 by default,
  effort "low", answering as JSON that follows a fixed schema. You can switch to
  Opus 5.5 or Haiku 5.5 in the menu.
- Answers are saved per book and word, so looking a word up again is free and
  works offline.
- Requests send `fallbacks: "default"`: if a model declines, another one answers.
- Your key is read from `ANTHROPIC_API_KEY`, then from the settings, then from
  `koreader/claude_api_key.txt`.

## How it's built

All new code is in [`frontend/pixel/`](frontend/pixel) and
[`plugins/pixel.koplugin/`](plugins/pixel.koplugin). A few small hooks go into
stock files:

- `reader.lua`
- `frontend/apps/filemanager/filemanager.lua`
- `plugins/coverbrowser.koplugin/{main,mosaicmenu}.lua`
- `frontend/ui/screensaver.lua` and `frontend/ui/elements/screensaver_menu.lua`
- `frontend/ui/data/css_tweaks.lua`
- `frontend/ui/elements/*_menu_order.lua`
- pixel icons in `resources/icons/mdlight/`

The scripts don't compile anything. They lay these Lua files over an official
KOReader build of the **same** version (kept in the `base-…` release), for both
the Mac simulator and the Kindle package.

| Path | What |
|---|---|
| `pixel/setup.sh`, `run-mac.sh`, `deploy-kindle.sh`, `sync.sh` | download, run, package, overlay |
| `pixel/fonts/` | PixelTerm (VT323 plus pixel arrows and blocks), Space Mono, DM Mono, IBM Plex Mono, all under the SIL OFL |
| `pixel/tools/` | scripts that build the font and the icons |
| `pixel/tools/kmtp/` | `kmtp`: copies files to a Kindle over MTP from the terminal, all in one connection (newer Kindles drop off USB when a session ends). `pixel/tools/kmtp/build.sh`, then e.g. `kmtp wait putpath koreader/frontend/pixel/sleep.lua koreader/frontend/pixel/sleep.lua` |
| `pixel/dev/` | simulator remote control (`ko tap X Y`, `ko shot file.png`…), dev-only |

## License

AGPL-3.0, like KOReader (see [COPYING](COPYING)). The fonts are under the SIL Open Font License.

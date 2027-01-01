# Totum Commander — Complete Guide

Totum Commander is a two-panel file manager for macOS in the spirit of Total Commander. Everything below was gathered from the program itself: its menus, keys, buttons, context menus and settings. Keys use the macOS notation: ⌘ Command, ⇧ Shift, ⌥ Option, ⌃ Control, ↩ Return, ⌫ Backspace, ⇥ Tab, ⎋ Esc. If the program is new to you, start with "First Five Minutes" below.

---

## First Five Minutes

Two panels side by side, and nearly everything is done with keys, as in Total Commander. One panel is always active: the cursor lives there, and keys and menu commands apply to it. This is enough to start working right away.

| What to do | How |
|---|---|
| Switch to the other panel | ⇥ or a click on it |
| Enter a folder, open a file | ↩ or a double-click |
| Go one level up | ⌫, ⌘↑ or the ".." row |
| Back and forward in history | ⌘[ and ⌘] |
| Select files | ⌘-click one by one, ⇧+arrows for a run, ⌘A for all |
| Copy or move to the other panel | F5 or F6; with nothing selected, the file under the cursor is taken |
| Rename, new folder, delete to the Trash | F2, F7, F8 |
| Look at a file, edit text | Space — quick view, F3 — viewer, F4 — editor |
| Find a file in the open folder | Start typing its name — the list narrows to the matches |
| Find a file anywhere | F9 or ⌘F |
| Find a word in the open viewer | ⌘F or the "Find" button in the viewer |
| Undo a mistake | ⌘Z undoes a copy, move, rename or delete |
| Open another folder alongside | ⌘T — a new tab, ⌘W — close it |
| Find any command | ⌘P — the command palette: type what you want to do |
| Make it yours | ⌘, — settings; ⌘F there finds a setting |

**F-keys on a Mac.** The top row of a Mac keyboard controls brightness and sound by default, and F5 without fn never reaches the program. Press **Fn** in the bottom bar of the window and the F-keys work without fn (details in section 15).

From here on the guide goes section by section. ⇧⌘? and F1 always open it, and the help window has a text search.

---

## 1. The Window

The window has five parts.

| Part | What it is |
|---|---|
| **Two panels** | A file list on the left and on the right. One panel is always active: the cursor lives there, and keys and menu commands apply to it. Switch with ⇥ or a click. |
| **Tunnel** | The narrow strip between the panels: quick links to folders at the top, operation buttons at the bottom. Fully customisable (section 13). |
| **Toolbar** | The top of the window: Shelf, Trash, system monitor, disk information, theme, hidden files, settings (a red dot on the button — a new version is out, section 14). In "Settings ▸ General ▸ Toolbar" the buttons can be shown with labels or as labels alone, and the groups set apart by a line. |
| **Footer** | Bottom of the window: F2…F9 as buttons, the Fn-mode switch and the terminal button. |
| **Menu bar** | File, Edit, View, Go, Tools, Window, Help. The menu holds **every** command of the program, and it feeds the command palette and the tunnel. The full list is in the appendix at the end of this guide. |

Above each list, top to bottom: the volume bar (disks), breadcrumbs (path), tabs, the sort header. Below the list — the status bar: how many files, how many selected, how much free space.

After a change of screen resolution the window opens centred, not in a corner.


Double-clicking an empty spot of the title bar does what is set in System Settings ▸ Desktop & Dock: zooms the window or minimises it.

**Instead of Finder.** To make "Show in Finder" in other programs open Totum Commander, run in Terminal:

```
defaults write -g NSFileViewer -string com.fcxl.filecommander
```

A folder then opens in the active panel, a file opens in its folder with the cursor on it; the file itself is not launched. Back to Finder: `defaults delete -g NSFileViewer`. macOS does not document this setting officially; other file managers use it too. `open -a "Totum Commander" <folder>` opens a folder even without it.

---

## 2. The Panel: File List

### 2.1. View modes (View menu, ⌘1 / ⌘2 / ⌘3, buttons on the volume bar)

| Mode | What it shows |
|---|---|
| **Detailed** ⌘1 | A table with columns. Columns are enabled in "View ▸ Columns" or by right-clicking the header: type, size, date modified, date created, date added, permissions, owner, "From" (on the Shelf and in the Trash). Column widths are dragged with the mouse; the header menu offers "Reset column widths" and "Auto-fit all columns". Widths are remembered (setting). |
| **Brief** ⌘2 | Names only, in several columns. Column width is set in the "List view" settings. |
| **Thumbnails** ⌘3 | Picture thumbnails and icons. A name takes up to two lines, as in Finder; if it still does not fit, the second line is shortened in the middle so the extension stays visible. The cursor and marked files are shown by a backing behind the picture and a plate behind the name. The tile size, the number of columns and rows and the gap between thumbnails are set in the "List view" settings. |

A two-finger pinch on the trackpad zooms the list in place, in any mode: spread to make it bigger, pinch to make it smaller. In the detailed and brief modes it changes the font size, the icon size and the row height — a row always fits its icon and text with room to spare; in thumbnails the tile size (or the number of columns when that is set). The row under your fingers stays put. These are the same settings as the "Font" and "List view" sliders.

The mode can be remembered per tab ("Remember view mode" in the tab menu) or saved for every tab automatically (setting "Save view mode per tab").

### 2.2. Sorting

Click a column header to sort, click again to reverse. The same lives in "View ▸ Sort By": name, extension, type, size, date modified, date created, date added, owner, permissions; a separate "Descending" toggle.

The default sorting (field and direction) is set in the "List view" settings. There too lives "Remember sorting in every folder": on — a folder opens with the sorting you set in it, and a folder without one with the default; off — a click on a column lasts only until you move to another folder.

### 2.3. Cursor and selection

**Mouse**
- Click — cursor on the file, selection cleared.
- ⌘-click — add or remove the file from the selection.
- ⇧-click — select the range from the cursor to the click.
- Double-click — open (the double-click interval is a setting).
- Force Touch on the trackpad — by setting: nothing, open, or view.
- Dragging the selection — copies to the other panel or to another program (section 4.6).
- A drag rectangle, as in Explorer — by the setting “Select with a drag rectangle” (Settings ▸ General ▸ Mouse; on from the start in the drawer). Press on an empty spot of the list — past the files, or in a row away from the icon and the name — and drag: everything the rectangle touches gets selected. With ⇧ the rectangle adds to the selection, with ⌘ it toggles. At the edge the list scrolls by itself. The file itself is then taken and dragged by its icon or name.

**Keyboard**

| Key | Action |
|---|---|
| ↑ ↓ | Cursor through the list. ⇧+arrows select. |
| ← → | Detailed mode: to the start and the end; brief and thumbnails: by column. |
| Home / End, PgUp / PgDn | Start, end, page. |
| Space | By setting: quick view or select the file (like Insert in Total Commander). |
| ⌘A | Select all. |
| Num + / Num − / Num * | Select by mask / deselect by mask / invert. |
| ⎋ | Clear the selection; abandon a pending "cut". |
| Edit ▸ Select files of the same type | Every file with the extension of the file under the cursor. |
| Edit ▸ Clear Selection | Same as ⎋. |

**Select by mask** (Edit ▸ Select by Mask… / Unselect by Mask…): `*` — any characters, `?` — one. Several masks: `*.png&*.pdf` (or via `|`, `,`, `;`). Exclude: `!copy*`. The dialog remembers recent masks.

### 2.4. Navigation

| Action | How |
|---|---|
| Open a folder, archive, file | ↩ or double-click. A file opens in its default program; a .app is launched. |
| Enclosing folder | ⌫ (by default; a setting can turn ⌫ into delete), ⌘↑, the ".." row. |
| Back / Forward in history | ⌘[ and ⌘] |
| Other panel | ⇥ |
| Home, Desktop, Documents, Downloads, Applications, Pictures, Music, Movies, Root of the disk | The "Go" menu (⇧⌘H, ⇧⌘D, ⇧⌘O, ⌥⌘L, ⇧⌘A, ⇧⌘C) or the quick links in the tunnel. |
| Favorite folders | ⌘D — the list of favourite folders. Add and remove the current one there and in the context menu. |
| Browse .app as a folder | Context menu or "Go". |
| Install an app | For an .app outside Applications — on a mounted disk image, in Downloads — the first context menu item "Install": a copy into Applications, like dragging it there in Finder. If the name is taken, you are asked whether to replace it; ⌘Z undoes it. |
| Follow Symlink | For a symbolic link — into the target's folder, cursor on the target. |
| Breadcrumbs | Click a segment to go there. Right-click: edit the path, copy the path, paste a path and go. Setting "Select all text when editing path". |
| Refresh | ⌘R |

**Branch view** (⌃B, View ▸ Branch) — the files of every subfolder as one list, as in Total Commander. While the tree is being read a counter sits at the bottom; ⎋ interrupts. ⌃B again returns the ordinary folder. Every view shows which subfolder a file is in: before the name in the detailed and brief views (in a narrow column it is the subfolder that gets shortened, not the name), on the line under it in thumbnails.

**Hidden files** — ⇧⌘. or the toolbar button.

**Folder sizes** — ⇧⌘↩ calculates the size of every folder in the current folder. Automatic calculation is enabled in settings; the load of the background calculation (10…100 % of cores) can be limited. On slow external disks (USB 2, network) the program switches to an economy mode by itself: folder sizes are not calculated, metadata is loaded on demand.

### 2.5. Quick filter

Start typing in the panel — a filter bubble opens and the list narrows. The mask is the same as for selection: `*`, `?`, several masks separated by space/`&`/`|`, `!` to exclude, no asterisk — a fragment of the name (`png|pdf`). By Finder tags: `#red` (the beginning is enough: `#re`), `#` — any tag, `!#re` — without it.

Bubble buttons: **Select** what is shown, **Deselect**, **Invert**, **Delete** what is shown (with the usual confirmation). A mask can be **remembered** and picked from a list later. ⎋ closes the filter and restores the folder; ⌫ edits the text; arrows, ↩ and the F-keys keep working on the narrowed list.

### 2.6. What else the list shows

- **Finder tags** — coloured dots after the name. Set with the right button (Tools ▸ Tags), visible in Finder too.
- **Git state** — a letter before the name (M, A, D, R, ?, !, ·) and the branch name on a repository folder with an orange "uncommitted changes" dot. Enabled in the "List view" settings. Details in the "Git state" topic of the help window (⇧⌘?).
- **Colours by file type** — names are coloured by the rules in "Settings ▸ File colours": a mask (`*.dmg;*.pkg`), a colour for the light and the dark theme, "Recent files only" with gradual fading.
- **Pictures on folders** — icons assigned to folders in Finder (setting "Show custom folder pictures").
- **Folder icon styles** — "Catalog V3…V9" and "Totum" (the app's own folder: the body takes the folder colour, the outline and the white "TC" stay) in the "Folders & icons" settings, and your own: the "Custom…" tile takes an SVG or a PNG. The style is remembered separately for the light and the dark theme.
- **New-items counter** — "+12" after the name of a folder where files appeared or were overwritten; in thumbnails, a plaque in the corner of the picture. Enabled in the "File colours" settings (section 14).

### 2.7. Volume bar

Left to right: every mounted disk, the clouds you are signed in to through their own apps (iCloud Drive, Google Drive, OneDrive, Dropbox, Box, pCloud, Yandex Disk — with their logos), the network button. Click a disk to go to its root. The **⏏** button ejects a disk; if the disk is busy in other programs or in the program itself (operations running, unsaved files) you are told and offered a forced eject. After an eject — by the button, from Finder or by disconnecting a computer on the network — a tab goes back to where it came to the disk from, with the cursor on the same file, and a tab opened for the disk closes in favour of the one it was opened from. On a cloud the same button disconnects nothing: it moves the button from the bar into the network menu, where one click brings it back. Right-click — **Disk information**: interface, file system, total, free. From the disk's interface the program picks its working mode (full speed for internal SSDs and Thunderbolt, economy for USB and network).

The network button opens a menu: **Local network** (browse computers and shares), **Connect network drive** (smb://, afp://, nfs://), **FTP Disk / Clouds…** (the connection manager: servers and clouds, including one more account of a cloud; section 11.1), and below them the clouds: one with a single account opens with a click, one with several shows a list behind an arrow, one without accounts says "connect…"; **turn on in System Settings** means iCloud Drive is off. Clouds added through "Another Cloud…" (Mega, Koofr and the rest) come last. Details in section 11.4.

---

## 3. Tabs

Each panel has its own tabs. The "File ▸ Tabs" menu and the right button on a tab:

| Action | How |
|---|---|
| New tab | ⌘T, "+" on the tab bar |
| New terminal | In the tab menu or by right-clicking "+" (section 10). ⌘T inside a terminal opens a tab within the terminal. |
| Close | ⌘W, the cross. Pinned tabs do not close. |
| Next / previous | ⌃⇥ / ⌃⇧⇥ |
| Pin / unpin | A pinned tab does not close and is narrower. A terminal tab cannot be pinned. |
| Rename | Your own title instead of the folder name. |
| Colour | Red, orange, yellow, green, blue, purple, graphite, custom, none. |
| Close others | "Close Other Tabs" and "Close All Except Pinned" — in the tab menu. |
| Remember / forget view mode | The tab remembers detailed/brief/thumbnails. |
| Reorder | By dragging. |

Tabs come in four kinds: a folder, a **terminal** (section 10), a **remote connection** — a server or a cloud (section 11) — and a **network volume** mounted through macOS (section 11.3, orange icon). Clicking a local disk from a server or network-volume tab does not turn it into an ordinary one: the disk opens in the nearest local tab (or a new one), the server stays connected, and clicking it in the volume bar returns to its tab. The active tab stands above the others, so you can see at once which one is open. The look of tabs (height, width, rounding, font, lift, opacity and title colour of the active tab) — in the "Tabs" settings.

---

## 4. File Operations

### 4.1. The basics (F-keys, footer, tunnel, "File" menu)

| Key | Operation | Details |
|---|---|---|
| F2 | Rename | Right in the list. ↩ confirms, ⎋ cancels. A name with `/` is refused. If another file already has the name, you can replace it (the old one is deleted) or take a numbered name, “hair (1).svg”; with a folder — only the numbered name. Changing just the case (`hair` → `Hair`) works. While a copy is running, F2 sends it to the queue. Multi-line text pasted into a name becomes one line; a file already named with line breaks is shown on one line in the list, and F2 then ↩ fixes its name. |
| F3 | View | Section 6. |
| F4 | Edit | Section 7. |
| F5 | Copy to the other panel | A dialog with the destination folder (any path can be typed), a "To queue (F2)" button and a "Don’t show this dialog again" checkbox. |
| F6 | Move to the other panel | The same. |
| F7 | New folder | The name is asked; not inside an archive. With files selected there is a switch under the name, "Move the selection into it": it is on from the start, and the files move into the new folder. The same is in the menu of a file: "Create folder with selection". ⌘Z brings the files back, a second ⌘Z removes the folder. |
| ⇧F4 | Create text file | As in Total Commander: the name is asked, the file is made and opened in the editor at once; an existing name simply opens. |
| F8 | Delete | To the Trash, with confirmation (configurable). Where there is no Trash — on a server, in an archive, on an NTFS disk — you are always asked: it cannot be undone. A single .app opens the **program uninstaller** instead (section 9.13). |
| ⇧F8, ⇧Delete | Delete, bypassing the Trash | Permanently, with a separate warning. |
| ⌦ (Forward Delete) | Delete | Like F8; with ⇧ — bypassing the Trash. |
| ⌫ | Enclosing folder **or** delete | By the setting "Backspace — navigate to parent folder". |
| F9, ⌘F | Search | Section 8. |
| ⌘F5 | Pack into an archive | Section 5. |
| ⌘F9 | Unpack | Section 5. |
| ⌘I | Properties | Section 9.14. |

Operations on several files take the selection; without a selection — the file under the cursor. The setting "Keys ▸ Selection" adds the file under the cursor to the selection (handy after ⇧+arrows, when the cursor already stands on the next row). The ".." row never takes part.

A move to another disk is a copy, a check and a removal from the old place. Only what the check has seen is removed: if something new was written into the folder while the move was running, those files stay where they were, and the program says so — move them separately.

### 4.2. Name conflicts

If the file already exists at the destination you are asked: **Replace**, **Replace all**, **Create copy** (with a "(copy)", "(copy 2)"… suffix), **Skip**, **Skip all**, **Cancel**. The size and date of both files are shown with a hint which one is newer and larger. Copying into the same folder offers to create duplicates.

A folder is never replaced by a file, nor a file by a folder, and "Replace all" does not apply to them: you are asked separately. A folder with the same name is not erased but merged with the old one — on a disk, on a server and when unpacking. The old file gives way only to a complete new one: if writing breaks off, it stays as it was.

### 4.3. Clipboard

⌘C copies files to the clipboard, ⌘X cuts (the paste becomes a move), ⌘V pastes into the current folder. Works with Finder in both directions. The clipboard does not work with servers and clouds — use F5/F6 there. ⎋ abandons a pending cut.

### 4.4. Undo — ⌘Z and ⇧⌘Z

Move, copy, rename, delete to the Trash and create can be undone. The "Edit ▸ Undo" item names what will come back. If something is in the way (the file has already moved, the name is taken, the folder is no longer empty) you are told, and the undo can be repeated after the cause is removed. In a text field ⌘Z still undoes typing.

### 4.5. Operation queue

The button with circling arrows in the tunnel (the number of operations is inside the icon) and "View ▸ Operation Queue". Every operation has its own progress and **Pause / Resume / Cancel / Dismiss** buttons; completed ones are cleared in one go. An interrupted network transfer can **continue from where it stopped**. Below the operations in the tunnel, mini progress bars are drawn.

Settings: **concurrent operations** (how many the queue runs at once; one at a time on a single external or network disk), **speed limit** for network transfers, **remote operations straight to the queue**. The progress window asks for confirmation when cancelling (can be turned off with "Don't ask next time"). A system notification arrives when done.

### 4.6. Drag and drop

- What you drop into a panel — from the other panel, from Finder or from another program — is copied; with ⇧ or ⌘ held it is moved. Dropped onto a folder row, it goes into that folder.
- A drop takes the same road as F5 and F6: the same window with the destination folder opens. "Confirm copy/move" in "Settings ▸ General ▸ Confirmation dialogs" turns it off.
- With a single panel (and in the drawer with one half) F5 and F6 always show this window, even when confirmation is off: the second panel is hidden, and without the window the files would go to a folder you cannot see. The window is filled in with the folder you copied or moved to last time; if there is none yet or it is gone — the hidden panel's folder. Pasting with ⌘V does not count.
- From a panel into Finder and other programs it is always a copy.
- Entries dragged out of an archive are unpacked where they are dropped.
- A folder dropped into the tunnel lands where it was released (section 13).

### 4.7. NTFS disks

macOS does not write to NTFS; the program can: on the first write it asks for the administrator password. It can be saved in the Keychain ("Network & NTFS" settings), after which it is not asked again. For the time of the write the disk is temporarily remounted. Archives cannot be modified directly on NTFS — copy them to a local disk.

---

## 5. Archives

An archive opens with ↩ like an ordinary folder; inside you can browse, view and edit files (edits are offered to be written back), and copy out. A nested archive inside an archive is read-only.

**Formats**: ZIP, TAR, TAR.GZ, 7Z, TAR.BZ2, TAR.XZ, TAR.ZST, TAR.LZ, TAR.LZ4, ISO, DMG; read-only — RAR and PKG installer packages. A single compressed file (say, "table.csv.gz", or .bz2, .xz, .zst, .lz, .lz4) opens and unpacks as one file, named without the compression extension.

**Pack** (⌘F5, context menu): name and destination folder, archiver, compression level, preserve paths, include subfolders, delete source files after packing, separate archives for every file, **password (AES-256)** — for ZIP the contents are encrypted and the names stay visible; for DMG everything is encrypted. The progress shows the compression ratio and the estimated result.

**Archive here** — a submenu with formats: the archive lands next to the files, no questions.

**Links** — a row in the pack dialog; the choice is remembered and also applies to "Archive here". "All as links" (the default) stores a link as a link, as Finder's Compress and tar do: build folders with frameworks are packed as they are. "Outside ones as files" stores a link by a full path or above what is packed as what it points to, a file or a whole folder; links inside what is packed, including into another selected folder, stay links. "All as files" does that to every link. A broken link and a loop (a link to a folder it sits in) stay links; a DMG always keeps links. File permissions and dates are kept; on unpacking a link becomes a link again, and writing through a link outside the destination folder is refused.

**Unpack** (⌘F9, context menu): destination folder, "Create subfolder with archive name", "Overwrite existing files". A password-protected archive asks for it; the password is kept in memory until the program quits. An encrypted ZIP without the right password is not unpacked at all — it is refused, and no empty files are left behind; a cancelled unpack removes the half-written file.

**Editing an archive** — adding, deleting and renaming inside ZIP and other formats. If the format needs a full repack, you are warned with the archive size. Only ordinary local files can be added to an archive. What you add to a password-protected ZIP is locked with the same password. Moving into an archive and "delete source files" remove only what landed in the archive and has not changed since.

**A document from an archive in another program**: ↩ opens a temporary copy. Save edits in it, and the program asks whether to write them to the archive. The copy lives until you quit the program, even if you have left the archive; from an archive inside an archive it opens read-only.

The pack and unpack dialogs can be turned off in the "Confirmation dialogs" settings.

**Installer packages (.pkg)**: ↩ starts the installer, as in Finder. To go inside, use the first context menu item, "Open Package": the Distribution file, the installer resources and the component packages. Inside a component, Payload holds what the package installs and Scripts the install scripts; both can be entered, a pbzx Payload as in Apple's packages too. Packages are read-only.

**Disk images (.dmg, .cdr, .toast)**: by setting they open "as in Finder" (the installation window) or "in the panel" (mounted, and the panel goes inside). ⇧↩ always opens the other way; the same command is "Tools ▸ Open Disk Image the Other Way". An `.iso` file is judged by its contents: a DMG under an `.iso` name (programs are often handed out that way) takes the disk-image road, while a real ISO opens as an archive on ↩, without mounting, and is mounted the way the setting names on ⇧↩. **Mount** in a disk image's context menu mounts it without going inside: the volume appears in the drive bar. A mounted image has **Unmount** in that place, the same as the eject button in the drive bar. The same command is "Tools ▸ Mount / Unmount Disk Image".

---

## 6. View (F3) and Quick View (Space)

**F3** opens the viewer for the file under the cursor (a folder opens too — its contents are shown). With the setting "Viewer (F3) in the opposite panel" it is embedded in the neighbouring panel, otherwise it opens as a window. **Space** — quick view: native Apple Quick Look or the built-in one "with modes" (setting). ⎋ and Space close the view.

**Modes** (switch at the top, "How to show this file"): Auto, Quick Look, Image, Text, HEX, PDF, Document, Video, Info, Font, Drawing, Book, Model.

**Searching the text** — the **Find** button on the mode bar, or ⌘F: a search bar opens under the viewer's header. Every match is highlighted, the current one stronger; the counter reads "3 of 17". **Next** and **Back** — ↩ and ⇧↩ in the field, ⌘G and ⇧⌘G; **Case** and **Whole word** narrow the search; Esc closes the bar (a second Esc closes the viewer). The search starts from what is on screen. It works in text and Markdown, PDF, DjVu, HTML pages, Word documents, Excel spreadsheets (across all sheets), books (FB2, EPUB — across all chapters) and in HEX mode (bytes — "FF D8 FF" — or text). A large text file is shown in portions — "Next" past the last match reads the following one and searches it. For a scan with no text layer (PDF, DjVu) the bar says there is no text: **Read the text** first. While a viewer with text is open, ⌘F searches in it; file search is F9.

| What | Particulars |
|---|---|
| Images | Zoom and pan with the trackpad. The **Read the text** button highlights the lines found, "Copy all". The **photo info** panel: size, camera, lens, shutter, aperture, ISO, date, place (open in Maps, copy coordinates), a "Remove metadata…" button. The **Origin** section — for a picture made by a neural network: what made it (Stable Diffusion, ComfyUI, Midjourney, NovelAI, ChatGPT, Firefly…), the prompt, the negative prompt, the model and settings, C2PA content credentials. Such a picture shows itself without that section too: a "Made by a neural network" badge with a "Remove metadata…" button in the viewer's header, and a "Made by a neural network — remove metadata…" item in the context menu. What is shown is what the file says; an invisible watermark in the pixels themselves (Google's SynthID) cannot be seen this way. The **editing bar** under a picture (PNG, JPEG, HEIC, TIFF): turn, mirror, negative, **auto levels** (the magic wand), colour and sharpness sliders, horizon, crop to a proportion, size, **drawing** (the pencil: arrows, frames, captions, a blurred patch in six colours; "Remove last"), "Before" — hold it to compare, "Reset", "Save" over the file, as a copy beside it or in another format. In a file of several pages or frames the first one is edited, so it cannot be saved over the file — only as a copy. Turning and mirroring many at once — in "Convert images…". |
| PDF, DjVu | A page strip (show/hide), paging. |
| Documents | Word and Excel spreadsheets (XLS, XLSX) — as a page of our own: the text can be selected and searched; a workbook shows all its sheets one under another, with a strip of their names on top (a click jumps to the sheet). Pages, Numbers, presentations and the rest — through the system engine. |
| Text | Encoding choice, a big file is shown a million characters at a time — the **Show more** link at the bottom adds the next portion, binaries suggest HEX. **Text theme** on the viewer bar: "System" (follows the app's theme and repaints at once), "Light", "Dark", "High contrast"; the choice is remembered. Markdown is shown formatted: headings, lists, quotes, code blocks. **Code is highlighted** — 194 languages. The language is found automatically: by file name (Dockerfile, Makefile, .zshrc), by extension, by the first line (`#!/usr/bin/env python3`, `<?php`), and for a file without an extension — by its content (plain text, logs and folder trees stay one colour). The language button on the viewer bar shows what was found; its menu has "Automatic", "No highlighting", common languages and "All languages". Each text theme has its own colours, matching the editor. Code blocks in Markdown are highlighted by the language after ```` ``` ````. A file over 256 KB is shown in portions: each one is highlighted as soon as it appears, in the same language as the first. |
| HTML | Shown as a page, as in a browser: styles, pictures and scripts from the same folder work, and the page never goes online — it loads nothing and sends nothing. The **HTML code** button next to the modes shows the markup and back. Links open in the browser on a click, ⌘+ / ⌘− / ⌘0 zoom. |
| Video and audio | Built-in player. Click the picture to pause, click again to resume; a finished clip starts over. The **Details** button on the mode bar shows everything about the file, MediaInfo style, while the video keeps playing: format, duration, overall bitrate; for each track — codec and profile (High@L5.1, Main 10), resolution, aspect ratio, frame rate, bitrate, bit depth and chroma, color space and HDR (HDR10, HLG, Dolby Vision); for audio — channels and their layout, sampling rate, track language and title; subtitles, chapters, tags (title, artist, album, camera, date and place of recording — on a map). "Copy details" puts it all on the clipboard as text. MKV and WebM are read by Totum's own parser: several audio and subtitle tracks, the "default" and "forced" flags. Formats macOS can't read (AVI, WMV and the like) get the general details and an explanation. The same details are in the **Info** mode and in the **Properties** window (⌘I). |
| Fonts | TTF, OTF, TTC — a glyph table. |
| Drawings | DXF (text variant). |
| 3D models | OBJ, STL, PLY, USD/USDZ, DAE, SCN are read by macOS itself; glTF/GLB, FBX, 3DS, Blender, 3MF, STEP and dozens more — by the built-in library. Rotate and zoom with the mouse, "Show the wireframe", "Put the camera back", the number of meshes, vertices and faces. At the side (the panel button) — **size** in the model's own units (extent, surface area, volume), **nodes** with an eye to show or hide them, and **materials**. The light bulb — **light** (standard, studio, flat) and **background** (window colour, dark, light, studio gradient), remembered. An animated model gets a **playback bar** with pause. **Save as** — a copy beside it in USDZ, OBJ, STL or PLY. In the "Thumbnails" view a model shows a picture of itself. |
| PostScript | Through Ghostscript. |
| Books | FB2 and EPUB: contents, notes, ← → and PgUp/PgDn turn pages, bookmarks (add, remove, rename, list), "Count this page as the first" for numbering without the cover. |

A round button in the bottom right corner of long text, Markdown or an HTML page: the down arrow jumps to the end, and at the end it turns up and jumps back to the beginning. The **Edit** button (next to "Print") opens the file in the editor — the same way F4 does: in the panel, in a window or in an external editor, a file from an archive too. It is there for text, code, Markdown, HTML and SVG. The embedded viewer makes way for the editor and comes back when the editor closes.

The "File N of M" line — the viewer pages through the folder's files. Files from a cloud are downloaded to a temporary copy first; a big file asks whether to download.

---

## 7. Editor (F4)

The built-in editor runs on Monaco (the VS Code engine): language highlighting (a file without an extension gets its language from its name and first line, as in the viewer), several files in tabs, go to line ⌘L. ⌘S saves, ⌘W closes the tab; closing with edits asks once. The editor recognises the file's encoding itself — UTF-8, Windows-1251 or Latin-1 — and saves in the same one. A file that cannot be read as text opens read-only. A file from an archive offers to be written back after ⌘S.

**The editor toolbar** has icons with captions: font, font size, theme, "Find", "Replace", "Wrap", "Invisibles", "Minimap", "Highlight" and the language; what is on stands on an accent-coloured backing. The header, bars and status line take the colours of the text theme: dark for the dark theme, light for the light one. The themes are the viewer's — "System", "Light", "Dark", "High contrast" — but the editor keeps its own choice. A big file is read in the background while "Loading…" shows over the sheet. In the editor window word wrap, invisible characters and the minimap also toggle with ⇧⌘W, ⇧⌘I, ⇧⌘M.

**Find and replace** — a bar above the text: ⌘F or "Find", together with the replace field — ⌘R or "Replace". A selection on one line becomes the search text at once. Every match is highlighted and the counter shows "3 of 8"; the "Previous" and "Next" buttons, ↩ and ⇧↩ in the field, ⌘G and ⇧⌘G walk through them. "Replace" changes the current match and moves to the next, "Replace All" changes them all at once, and ⌘Z brings them back in one step. Toggles "Match case", "Whole word", "Regex"; $1, $2 work in a regular-expression replacement. ⎋ closes the bar, not the editor.

RTF opens in its own editor: bold, italic, underline. A document with pictures, headers or footers, footnotes, comments or tracked changes opens read-only: this editor cannot save them.

With the setting "Editor (F4) in the opposite panel" the editor is embedded in the neighbouring panel. The "Editor" field in "Settings ▸ General" replaces the built-in editor with any application.

---

## 8. Search (F9, ⌘F)

The "Advanced Search" window.

The form reads top to bottom: **what** to look for, **where** — and the folded **Filters** block that narrows the answer.

**Tabs**: **Files** (by name and by the text inside) and **Duplicates** (exact copies or same names). The list keeps the finds of the last search until a new one starts — the tab can be switched while preparing the next query.

**Name and text** work together: with one field filled in the search goes by it, with both it finds the files where both fit. **Name** is a mask, one or several separated by ";" (`*.jpg;*.png`); a word with no wildcards is looked for as a piece of a name, square brackets are just brackets; `*` or nothing means any name. **Text** is a word or a phrase inside files. Each field has a **Regex** button of its own: an expression knows letters of any alphabet and ignores case in names; in the text that is up to the **Match case** button.

**Fast, from the macOS index** answers at once, with no walk over the disk: the index (Spotlight) already knows the names and the text, including inside Excel, PowerPoint and Pages. It can search the whole Mac. In exchange there are no regular expressions, no hidden files and no package contents, and it works only on disks macOS keeps an index of.

**Read pictures too** — text recognition in pictures, scans and PDFs without text, with a cap on the number of files per search. Available once some text is entered.

**Where**: the active panel's folder when the window opens. The search goes over the disks of this Mac: when the active panel is on a server, the field gets the other panel's folder, with a reminder under it. **Go to** then opens the find in a local tab, and the server's tab stays. The clock button next to the field offers quick places: the active panel, the other panel, the home folder and the places searched recently. Below — **In subfolders** and **Hidden files** (with "Fast" on, **Whole Mac** instead).

**Filters** — the same for both tabs: **mask** (only on "Duplicates": which groups are shown), **skip** (exclusion masks, remembered), **size** from–to (units as in the panel, by the thousand; "1.5" is fine; size is a condition for files, so such an answer has no folders), **type** (all, files, folders — only on "Files"; with a text given, the condition "folders" does not apply: only files have text in them), **date** (today, past week, past month, past year or a custom range; whole days). The folded block shows what is set inside; **Reset** clears this search's conditions and keeps "skip".

**Hidden files** off means neither dot-files nor the ones the system hides (like `~/Library`) are shown, and hidden folders are not entered at all — on both tabs.

**Where the text is read**: in ordinary text files (UTF-8, Windows-1251 and UTF-16) and inside documents — PDF, Word (doc, docx), RTF and OpenDocument (odt). A file is listed once: under its name — the first matching line with its number, for a PDF the page number, and how many more places matched. A PDF made of scans is read by **Read pictures too**; Excel, PowerPoint and Pages by **Fast**.

**Duplicates**: only separate files count as copies — a link to a file and a second name of the same file (a hard link) are left out. The groups wasting the most space come first. **Select spares** under the list marks every copy but one in each group — the newest, the oldest or the first by path; next to it stands how much space would be freed, and a warning when every copy of some group is selected.

**The list of finds** is a table: name, folder (counted from where the search started), size, date modified. A click on a column header sets the order, another click reverses it; the order is remembered. Finds appear while the search is still running.

**Places not checked** — an orange line under the list: some folders, files or documents would not open (macOS gave no access, the document has a password or is damaged, its contents are still in the cloud, the folder vanished during the search), or a regular expression took too long. Everything else was checked to the end; the tooltip names the places. "Full Disk Access" in System Settings opens the closed folders.

**What to do with finds** — by button, key or right click:

| Action | Key |
|---|---|
| **Go to** — the panel lands on the file (with several selected — on the first in the list) | ↩, double click |
| **Quick Look** of the selection, arrows move through the list | Space, F3 |
| **Edit** | F4 |
| **Copy**, **Move** — with the same dialog as in a panel; to the other panel by default | F5, F6 |
| **Delete** to the Trash, with the same question as in a panel | F8 |
| **To panel** — all finds as a flat list in the active panel: everything a panel can do then works on them; ".." leads back to the plain folder | button |
| Copy path | right click |

While the search window is in front, the F-keys are about the finds, not about the panel behind it. The clock buttons next to "Name" and "Text" hold what was searched before. A big result list is capped with a hint to refine the query.

---

## 9. Tools

### 9.1. Command palette — ⌘P
The list of every command of the program with search by substring and initials ("cf" finds "Compare folders"). ↑↓ choose, ↩ run, ⎋ close. Commands unavailable right now are grey. The plus next to a row (or ⌘↩) adds the command as a button to the tunnel; a check mark — it is already there.

### 9.2. Compare folders…
The folder of the left panel against the folder of the right, with all subfolders. Filter "Differences / All", a mask, an exclusion mask (`.DS_Store;*.tmp`), "Compare by content", "Ignore date". Every file has an arrow — what will happen to it: → and ← copy, move (with a little bin), to the Trash, leave alone; clicking the row cycles the options, the right button picks one directly. A folder that would not open on one side is not compared and is not in the list — an orange line above the list says so. A summary of the plan at the bottom; the **Synchronize** button shows the total and only after confirmation does anything. Deletions always go to the Trash. Detailed help — in the window ("How it works") and in ⇧⌘?.

### 9.3. Compare Files…
Two files (two selected in one panel or under the cursor in each panel) line by line: differences highlighted, "Only differences", line wrap, ⌥↓ / ⌥↑ — next and previous difference. Binary files are compared byte by byte.

### 9.4. Checksums…
MD5, SHA-1, SHA-256 for the selected files in one pass. Copy one or all, save to a file in md5sum/shasum format, the **Verify** field: paste a sum from a website — "Matches" or "Does not match" by any of the three algorithms.

### 9.5. Split file… / Join parts…
Cuts a file into parts of a given size (10 MB, 25 MB, 100 MB, CD, DVD or your own), names them `name.001, .002…` like Total Commander and HJSplit, puts them into the other panel's folder, optionally writes a `.sha256`. Joining finds the other parts by itself, verifies the sum and can move the parts to the Trash — only if the sum matched. If the name of the joined file is taken, the program asks.

### 9.6. Multi-Rename…
Name and extension masks with tags: `[N]` name, `[N2-5]` a part, `[E]` extension, `[C]` counter (start, step, digits, letters), `[Y][M][D][h][m][s]` date and time, `[P][G][B0]` folder names, `[=tc.size]`, `[=tc.width]` metadata, `[U][L][F][f][n]` case, `[X]` clipboard. Find and replace (regex, case, first only, in extension), case of the result, `/` in the mask sorts into folders. Files from the branch view and from search results stay in their own folders. A preview with conflict highlighting, editing a name by double-click, **Undo**, presets. The tag reference — a button in the window.

### 9.7. Rules… / Apply Rules to This Folder
A rule: conditions (name by mask, extension, kind of file, size, age by date modified/created/added, tag) and an action (move, copy, rename by mask, to the Trash, set a tag, to the Shelf, unpack), with "Where to" and a subfolder by date (`yyyy/MM`). One rule can hold several forks: "IF" with its own conditions and action, "+ If" adds another, "OTHERWISE" says what to do with the rest of the files. Rules and forks are read top to bottom; a file takes the first that matches. A condition with nothing typed or chosen matches no file.

- **On command** — "Apply Rules to This Folder": first a "what will happen" list with a switch on every row. Everything can be undone with ⌘Z.
- **Automatically** — a switch in the rule itself: new files in its folder are sorted by themselves, even when Totum is closed. A file or folder still being downloaded or copied is left alone until the writing ends. The leftover of a download that nothing has written to for more than a week no longer counts as one, and does not hold back the finished file beside it. What was done is in the "Log…" window, with a button to put it back. The "Put on the shelf" action does not work in an automatic rule. To stop them all at once — "Settings ▸ General ▸ Folder rules work in the background".

### 9.8. PDF
**Make a PDF…** from pictures (page by picture size or A4 with margins, order with arrows), **Merge into one PDF…** (two or more), **Split the PDF…** (every page, every N pages, chosen ranges `1-3, 7, 12-`), **Rotate the pages…** (90° right/left, 180°, all or a range, copy or replace the original). The result lands next to the first file with a mark in the name; existing files are never overwritten.

### 9.9. Convert the images…
One picture or a whole pile. At the bottom of the window is the plan: what will come out of every file.
- **Format**: JPEG, PNG, HEIC, TIFF or keep; quality for JPEG and HEIC.
- **Colour**: as in the original, 16 or 8 bits per channel, 256 colours, greyscale. Only what the chosen format can hold is offered: 256 colours is for PNG alone, JPEG has greyscale only.
- **Size**: fit within a side, a share of the original, or an exact width and height. Leave one field empty and it follows the proportions. With both filled in and other proportions — crop the edges, add margins or stretch.
- **DPI** (for printing): a note of how large the picture is on paper. The pixels stay.
- **Turn** and mirror; **shooting information** — keep or drop.
- **Where to**: beside the original with a suffix, into a subfolder, into the other panel, into another folder, or over the original. A file with the same name is never overwritten — the new one gets a number.

When the format stays the same, every page of a TIFF and every frame of an animation is kept. Another format takes the first picture. A compressed TIFF stays compressed. A file whose name says one format while it holds several pictures of another (an animated GIF named “.png”) is not written over the original — the other pictures would be lost; choose another place for the result. The same goes for a picture that a turn, a flip or a resize would leave poorer than the original — CMYK, HDR, 16-bit grey with transparency: while the colour is set to “As in the original”, it is not written over the original. “Cancel” also works in the middle of a large file, which is then left as it was.

The window remembers the last settings, except the turn and “Replace the original”.

### 9.10. Read the text…
The macOS system recogniser, no internet: pictures, scans, PDF (page by page, honouring the document's own text layer). The text can be selected, copied whole or saved as `.txt` next to the file; if that `.txt` already exists, the new one gets a number.

### 9.11. Remove metadata…
Takes the hidden notes out of files — who made them, with what, when and where. Nothing is recompressed: the notes are cut out of the file, and the picture, the sound and the text stay byte for byte.
- **Pictures** (JPEG, HEIC, PNG, TIFF, GIF, WebP): EXIF, XMP, IPTC, the place, the camera, comments, and for pictures made by neural networks — the prompt, the settings and the C2PA content credentials. The orientation and the colour profile stay — a portrait will not lie on its side.
- **Film and sound** (MOV, MP4, M4A, WAV, AIFF): where it was shot, the camera, the program, tags; the file is put together anew from its own tracks. **MP3, FLAC** — tags and cover art.
- **Documents**: PDF — properties, XMP, the notes inside embedded photographs, the authors of comments (links and form fields are left alone; a password-protected PDF is not rewritten). Word, Excel, PowerPoint, OpenDocument — author, company, template, dates, custom properties.
- **Any file** — the macOS notes: where it was downloaded from, tags, the Finder comment. The "downloaded from the internet" mark stays: macOS checks the file by it before the first opening.

Either everything or only the place (GPS) — the latter touches only photographs and films. A copy marked "(cleaned)" or overwriting the original (irreversible). The command is in the context menu (the tools submenu) and in the Tools menu; it appears only when the file has something to say about itself.

### 9.12. Encryption
- **New Encrypted Vault…** — a safe-file with a size ceiling (space is taken as it fills), a password and optionally Touch ID. ↩ opens it as a folder, "Lock the vault" turns it back into a file. "Ask for the password, forget Touch ID" and "Open with Touch ID" — in the context menu.
- **Encrypt with a password (age)…** / **Decrypt…** — `.age` envelope files. The originals stay after encryption; delete them yourself. ↩ on an `.age` offers to decrypt.

### 9.13. Uninstall the program…
The command "Tools ▸ Uninstall the program…" or F8 on a single `.app` (or the folder a program was installed into) opens the list of everything left of it: the program itself, data, cache, preferences, containers, saved state, logs, installer receipt, cookies, login items — with sizes and check marks. What is ticked goes to the Trash. ⇧F8 and deleting several files at once take the ordinary road (no list).

### 9.14. Properties, attributes, links, tags
- **Properties** (⌘I): name, type, path, size (with folder counting), dates, permissions, owner; for folders — how many files and folders inside; for archives — the path inside the archive. Sections "Attributes" (hidden), "Permissions" (a read/write/execute grid for owner, group, everyone, the code, apply to enclosed) and "Extended attributes" with an explanation of each (quarantine, where from, tags, resource fork, encoding…) and a button to remove an attribute. A folder also gets "Folder picture", as in Finder: choose a picture, paste it from the clipboard or drop it onto the icon, or remove it — it applies at once, and Finder and other apps see it too. A picture assigned here is shown in the panels even when it looks like an ordinary folder; if showing pictures on folders was off, it is turned on. Video and audio files also show their tracks, codecs and tags below — the same as the Details button in the viewer.
- **Change Attributes…** for several files: permissions, date modified, date created ("Now"), remove the "downloaded from the internet" quarantine.
- **Create Link**: symbolic, alias, hard (not for folders).
- **Tags** (Tools ▸ Tags, context menu): the seven Finder colours, a check mark — already set, "Clear tags".
- **Send to** — the system share sheet (AirDrop, Mail, Telegram…). SVG for Telegram is packed.
- **Print** (⌥⌘P, "File ▸ Print…", the context menu; a "Print" button in the F3 viewer and in the editors) — the system print dialog: printer, copies, pages, two-sided printing, paper, preview. Selected files are printed as one job, one after another: PDFs, pictures, text and code, Markdown formatted, Word, RTF, OpenDocument and HTML, DjVu scans, EPS and PostScript. An editor prints its text as it is, with unsaved changes; the viewer prints text in the chosen encoding, and HTML as a page. Whatever could not be prepared is named before the print dialog.
- **Open With…** — choose a program with an "Always open this way" checkbox (the rule changes for the whole Mac, like in Finder).
- **Open With ▸** — with ⇧: right-click while holding Shift and you get a submenu of the programs for this file instead of the window, the default one first; "Other…" at the end opens the chooser window.
- **Show in Finder**, **Open in Terminal** (the external terminal is chosen in settings), **Copy file path**, **Copy path**.


---

## 10. Terminal — ⌘`

The footer button (in the drawer, at the bottom of the tunnel) and "View ▸ Terminal". Where it opens — by setting: **ask**, **at the bottom of the window**, **in the active panel**, **in the left** or **in the right** (as a panel tab). With "ask" a menu appears, and the choice can be remembered. ⌘` again and the terminal button, by the setting in "Settings ▸ Terminal", either **hide** the terminal — what runs in it keeps running, and the next press brings it back exactly as it was — or **close** it and stop everything running in it. The terminal takes your shell from the $SHELL variable (zsh by default) and starts in the panel's current folder. While the terminal has focus, the F-keys and the ⌃ menu shortcuts do not leak into file operations.

**Several terminals.** As many terminal tabs as you like, in either panel: "New terminal" in the tab menu or a right-click on "+" in the tab bar. From a terminal, ⌘] and ⌘[ go to the next and previous terminal of the window in a circle — in the left panel, the right one, at the bottom, through every part of split ones; the panel you land in becomes active. A click into a terminal makes its panel active too.

**Tabs inside a terminal.** Every part of a terminal has its own tabs, as in macOS Terminal: each holds its own shell, one is shown, the rest keep running. A new tab — "+" on the strip above the part, ⌘T, or "New Tab" in the right-click menu; it opens in the folder the shell is in. With two tabs or more, a tab bar appears above the part: a click selects, the cross closes, **⌥1…⌥9** picks a tab by number (while there is one tab, ⌥ with a digit goes to the shell), ⇧⌘] and ⇧⌘[ go to the neighbouring one. A tab is named after its shell's folder; give it your own name with a double-click on the tab or right-click ▸ "Rename Tab", and an empty name or "Name from folder" brings the folder name back. Tabs shrink with the window, but never below the first word of their name; when they don't fit, an arrow on the right lists every tab of the part. ⌘W and "×" on the strip close the tab shown, the last one together with its part.

**Splitting into parts.** Any terminal, the bottom one too, can be split: ⌘D side by side, ⇧⌘D one above the other. Any part can be split again; the borders are dragged with the mouse. ⌥⌘ with the arrows moves to the neighbouring part; `exit` and ⌘W close a tab of the part, the last one together with the part. A new part opens in the folder its neighbour's shell is in. The keys work while the cursor is in the terminal, in any keyboard layout. There is no need to memorise them: above every part sits a slim strip with "new tab", "split" and "close" buttons, and a right-click opens a menu (copy, paste, new tab, split, close) that shows the keys next to each item.

**Searching the terminal.** On the left of the strip above every part is a search field; ⌘F (the key of the Search command) puts the cursor into it while the cursor is in the terminal. As you type, every match in that part lights up, scrolled-back history included; the one shown is brighter and the terminal scrolls to it, with a counter like "2 of 15" beside it. ↩ or ↓ goes to the next match, ⇧↩ or ↑ to the previous one, ⎋ clears the query and returns to the terminal. Letter case does not matter. New output is searched too. A very narrow part has no field, only the buttons.

**Copying.** Select text with the mouse — ⌘C or right-click ▸ "Copy". If the terminal runs a program that takes the mouse for itself (tmux, mc, vim with the mouse on), select with **⌥** held — then the terminal selects, as in iTerm2. And what such a program copies on its own (tmux, vim — with OSC 52) lands on the Mac clipboard — up to 1 MB at a time; a checkbox in Settings ▸ Terminal turns it off if you don't want programs in the terminal (including on a server) to change your clipboard. A program in the terminal cannot read your clipboard.

The system monitor opened in a panel with a terminal covers it completely; the terminal keeps running underneath and gets the keyboard back when the monitor closes.

A file dropped into the terminal is typed into the line as its path, and the keyboard goes to the terminal at once; dropped from Finder, it also brings the window forward. The whole path is quoted — even if the name holds a line break or other control characters, only the path is typed, no command runs.

The shell gets the system ssh agent (`SSH_AUTH_SOCK`): ssh and git over ssh take keys from it, as in Terminal.app.

---

## 11. Network and Clouds

### 11.1. Connect to Server… (⇧⌘N)
The "New Connection" window in two rows of tiles:
- **Clouds — sign in with a browser**: Google Drive, Dropbox, OneDrive, Yandex Disk, Box, pCloud. Click a tile, give it a name, allow access in the browser — the cloud appears in the connection list. Another storage set up in rclone connects too.
- **Another Cloud…** — everything else the built-in connection engine can reach: Mega, Proton Drive, Koofr, PikPak, Mail.ru Cloud, Jottacloud, Backblaze B2 and dozens more. Pick a storage from the list (there is a search), fill in its fields — a login and password, a key or a browser sign-in, each has its own — and click "Connect". The sign-in is checked at once: if the storage does not open, the window says why and saves nothing. An asterisk marks required fields; the hints under the fields come from the engine itself. The list comes from the engine, so new storages appear together with its updates.
- **Servers — address and password**: FTP, FTPS, SFTP (password or key), WebDAV, WebDAV (HTTPS), SMB, S3 (access key, secret key, bucket, region, path-style addressing for MinIO, HTTPS). Fields: name, host, port, user, password, initial path, passive mode.

The **Connection Manager** keeps saved connections: connect, edit, duplicate, delete, "connect to this server (new session)", quick connect.

### 11.2. Working on a server
A server opens in a panel tab. Everything works as with a folder: browsing, copying both ways (F5/F6 between panels), deleting, renaming, creating folders, F3 and opening files (through a temporary copy, with progress and cancel; big files ask), search. The clipboard — for local files only.

- **Edits in files from a cloud**: a file opened from a cloud in an external program is watched — after saving you are asked "Send the changes back?". You are asked about unsent edits again when you disconnect and when you quit. What could not be sent goes to "Downloads ▸ Unsent Edits". The old file on the server is replaced only when the new one has arrived whole.
- **Server diagnostics** on connect: file listing, whether uploads work, one or several connections.
- **Moving from a server** removes only what was downloaded whole and has not changed since; what changed or appeared on the way stays on the server.
- **Interruptions**: resuming from where it stopped, retries with a countdown, a restart of the transfer if the server cannot resume.
- **Parallel transfers** and a **speed limit** — in settings; if the server objects, the program switches to serial mode by itself.
- Google Docs/Sheets/Slides download as Office documents (Google assembles them on the fly — slower than usual) and accept edits back.
- rclone is built into the program; nothing needs installing. By default Google Drive connects with rclone's shared key; Google is switching it off in 2026, after which you need your own — enter it in **Settings ▸ Network ▸ Google Drive — your own key** (it also says where to get one). The key applies to new connections: remove a Google Drive connected earlier and add it again.

### 11.3. Local network and network drives
**Local network** — browse computers, choose a share, sign in as a guest or by name with the password remembered in the Keychain. The program signs in the way Finder does: if the computer's password is already saved — in Finder or in the program — the shares open at once, with no window. The sign-in window appears only when the password is unknown, and when a computer shows a guest nothing (a Mac does exactly that); the login typed holds while the program is open, for both the share list and mounting. A computer is known by its name, not its address: a Mac that moved from cable to Wi‑Fi stays the same computer with its login. While the server answers, a spinner turns by the pointer; switching between a network tab and your own ones does not wait for the network — the remembered list shows at once and is refreshed when the server answers. Computers are found two ways: Macs and network storage announce themselves over Bonjour, and Windows computers are found by asking every address on the subnet about file sharing — the same on every Mac. On the first browse macOS asks for the Local Network permission; without it the list stays empty, and the program says so. **Connect network drive** — an address `smb://…`, `afp://…`, `nfs://…`, a list of recent ones and examples. The mounted volume opens in its own tab with an orange icon and stays there while you walk the local disks (section 3); **Settings ▸ Tabs** can make it open in the current tab instead. What is put into the open folder on the server itself, the panel shows by itself: macOS passes on the server's notifications, and if the server sends none, the panel checks with it every few seconds.

### 11.4. Clouds through their own apps
Google Drive, OneDrive, Dropbox, Box, pCloud and Yandex Disk can be connected without rclone — through the vendors' own apps. A cloud you are signed in to in such an app (the folders macOS keeps in Library/CloudStorage, a pCloud volume, a Yandex Disk folder in your home) takes its place in the volume bar by itself, as an ordinary place: no API quotas and no second sign-in; iCloud Drive works the same way. The eject button on such a cloud only moves it from the bar into the network menu, where one click brings it back.

In the network menu clouds are shown by account; an account is any sign-in to the cloud: through its app or through the browser. **One account** — the cloud's row opens it with a click (one removed from the bar comes back to it as well). **Several** — an arrow with the list of accounts and "Add Another Account…" at the bottom. **No accounts** — "connect…": a window with two ways, through the cloud's app or by signing in in the browser. **Installing the app** happens in that same window, with the "Install" button: for Google Drive, OneDrive, Dropbox and Box Totum downloads the installer from the vendor's official address into Downloads, shows the progress, checks the developer signature and opens the verified installer; following its steps and signing in is up to you; a file without a signature or with someone else's is deleted, and you are told. If it fails (no internet, a foreign signature), the window offers the vendor's download page. When a panel enters a cloud whose vendor app is not running, Totum starts the app itself, without a window ("Starting Google Drive…"): without it, files that are not on the Mac do not download. If you quit the app, a strip above the list offers "Start"; if the app is missing, "Install". Viewing, copying and moving out of a cloud also wake the app first, and if it is missing, say so in words right away.

**Several accounts of one cloud.** Each account has its own button in the volume bar: one account is "Google Drive", two are "Google Drive · ivan" and "Google Drive · work" (the name is the e-mail before "@"). ⏏ removes only that account from the bar; in the network menu it stays among the accounts of its cloud. To add a cloud or one more account of it: network menu ▸ "FTP Disk / Clouds…" ▸ "New Connection" ▸ the cloud's tile; from a cloud button in the bar, right-click ▸ "Add Another … Account…" (the window opens right at that cloud). After the tile the same window offers two ways: **through the vendor's app** (files can be kept on the Mac; Totum opens the app or offers to install it and tells you where to add the account, and the drive appears in the bar by itself; Box, pCloud and Yandex Disk hold one account each) and **sign in in the browser** (no app; the connection lands in the list under its own name, "Google Drive 2"). "Back" returns to the tiles. pCloud and Yandex Disk open their download pages. **Turn on in System Settings** — iCloud Drive is off: System Settings open.

---

## 12. Shelf, Trash, Monitor, Disks

### 12.1. Shelf
The toolbar button and "View ▸ Shelf". Put files from different folders on it ("Put on the shelf" in the context menu), then open the shelf in a panel and take everything at once with a single F5. The "From" column shows the source folder. "Take off the shelf" and "Empty the shelf" are in a file's context menu; to empty it, right-clicking an empty spot works too: the files themselves stay where they are. With the setting "the file under the cursor takes part in operations" it goes on the shelf too. A folder rule can put files on the shelf too.

### 12.2. Trash
The toolbar button and "View ▸ Trash". Inside: **Put Back** to the former place, **Erase forever**, **Empty Trash** (with count and volume). Columns "From" and "Date Deleted".

The Trash listing is flat: a folder lying in it can be entered and looked through, and ".." leads back to the Trash. The Trash gathers what was deleted anywhere: `~/.Trash`, the trash folders of other disks and the iCloud Drive trash (from there nothing can be put back, only erased). The real trash path (`~/.Trash`, and on other disks their own trash folders) opens as the Trash too, whichever way one arrives — by "..", by the path bar, from history, or at startup. **Renaming inside the Trash is not possible**: the system remembers the way back by the file's name in the Trash itself, and after a rename neither Totum Commander nor Finder could put it back.

### 12.3. System monitor
The toolbar button and "View ▸ System monitor" — opens in place of the list in the active panel. Tabs CPU, Memory, Energy, Disk, Network; overall figures at the top (including GPU, temperature, battery), processes below. Columns are chosen by right-clicking the header; each tab keeps its own set. Actions: quit, force quit, process information (path, parent, memory, kernel statistics, open files and ports), copy row, search, filter (all, mine, system, active), update frequency, row count. Other people's processes are shown without CPU and memory — the program does not ask for system rights. ⎋ closes the monitor.

### 12.4. Disk information
Every volume with used, free and file system; a "Refresh" button.

---

## 13. The Tunnel

The strip between the panels. Everything in it is yours.

**Folders (top)** — by default like the Finder sidebar: Applications, Desktop, Documents, Downloads, Movies, Music, Pictures, plus the "Network" button. A click opens the folder in the active panel.
- **Add**: drag a folder from a panel or Finder — a line shows where it will land; or right-click "Add the active panel's folder here".
- **Right-click a folder**: change the icon (a library of icons by section plus the icons of the menu commands), the icon colour, change the label (an empty one restores the original), move up/down, remove from the tunnel, restore the default folders.
- **Reorder**: press and drag — the button travels as a "ghost", the neighbours make way.

**Operations (bottom)** — by default Copy, Move, Delete, Folder, View, Edit. The "Move" arrow points towards the neighbouring panel.
- **Add an operation**: right-click — a submenu with every menu command by group, or the plus in the command palette (⌘P, ⌘↩). The command arrives with its icon from the menu.
- Right-click an operation: change the icon, the icon colour, change the label, move, remove, restore the default operations.
- Reordering — by dragging too.

**Icon colours.** Icons have no colour by default — they are grey. Right-click an icon ▸ “Colour” to give it one: any of eleven, or “No colour”; folders, operations and the “Network” button are coloured this way. Right-clicking “Network” opens the same menu as a click, with “Colour” below it. In “Settings ▸ Center Divider ▸ Tunnel icons”: icon size, “Coloured icons” (off — the coloured ones turn grey too) and the style — “Coloured symbol” (the icon itself is coloured) or “Coloured tile” (a white icon on a coloured square). The drawer has the same settings in its own window.

**Empty tunnel space, right-click**: centre (50/50), proportions 30/70, 40/60, 60/40, 70/30, swap the panels, open the left folder in the right panel and vice versa. The proportions follow the mouse too: drag the tunnel by its middle; a double-click there makes the panels equal again.

**Tunnel width** — drag its left or right edge with the mouse (the “↔” cursor), from 20 to 240. Only the panel on that side changes, the other one stays put. A narrow tunnel keeps only the icons, a wider one puts labels under them, a wide one shows rows with an icon and a name, in a column centred in the tunnel. The width slider in the "Center Divider" settings does the same.

At the top of the tunnel: the **swap** button, the current percentages, the **operation queue** button. When the window is low and not every button fits, the extra folders and operations hide behind a **"More"** button with a drop-down list, and the tunnel itself never leaves its bounds. The look (width, labels and their font size, spacing, offset, whether to show the links) — in the "Center Divider" settings.

---

## 14. Settings (⌘,)

A search field at the top of the sidebar (⌘F puts the cursor there): while you type, the page is replaced by the list of matching settings with their sections, and sections without matches dim. Clicking a result opens the section, scrolls to the setting and outlines it for a moment. Case and "ё" do not matter; every word you type has to occur.

The colours of the interface, cursor and tabs, the file-colour rules and the folder style are remembered separately for the light and the dark theme: you edit the theme that is on screen right now.

**Reset Section** — the button to the right of every section's title: it returns everything on that page to its default and touches nothing in other sections. The app asks before resetting. Along with the switches and sliders, what you built by hand returns too: your own shortcuts ("Keys"), the contents of the context menu, the colour rules ("File colours"), the tunnel's folders and actions ("Center Divider"), your own cursor drawing ("Design" — it moves to the Trash, it is not erased). The language, the saved Google Drive key and the NTFS password are left alone. The drawer has settings of its own: resetting in its settings window changes only the drawer.

### General
- **Language** — system, English or Russian; it changes after a restart.
- **Show hidden files** — the same as ⇧⌘. and the toolbar button.
- **Auto-calculate folder sizes** — subfolder sizes are computed by themselves. **Background calculation load** — from 10 % (a couple of quiet threads, sizes appear gradually) to 100 % (all cores). When something changes inside, the size updates by itself; the bigger the folder, the less often it is recounted. A manual recount with ⇧⌘↩ always runs at once and at full speed.
- **Save view mode per tab** — every tab remembers detailed, brief or thumbnails.
- **Remember column widths across sessions.**
- **Opening disk images (.dmg)** — as in Finder (the installation window) or in the panel (the volume is mounted and the panel goes inside). ⇧↩ always opens the other way.
- **Toolbar** — buttons as icons only, icons with labels or labels only; separators between the buttons.
- **At launch** — the window as it was last time, a normal window or maximized (as a window, not macOS full screen).
- **Editor** — an external application for F4; with the field empty, the built-in editor works.
- **Mouse** — double-click interval; selecting with a drag rectangle, as in Explorer; force click on the trackpad: nothing, open or view.
- **Confirmation dialogs** — whether to ask before copying and moving (drag and drop too), deleting, creating an archive, unpacking.
- **Operation queue ▸ Simultaneous operations** — how many operations the queue runs at once, network and disk alike. On different disks operations run together; on one external or network disk, one at a time: together they only get in each other's way there. On the internal disk they run together. At most as many connections to one server; if it refuses one, the program switches to one at a time by itself.
- **Folder rules work in the background** — automatic rules sort new files even when Totum is closed (section 9.7). Off — rules run only on command.
- **Breadcrumbs** — select all text when editing the path.

### Keys
- **Space key** — quick view (the default) or selecting the file, like Insert in Total Commander. **Quick view** — native Apple Quick Look or the built-in one, with modes.
- **View and edit** — F3 and F4 open in the opposite panel or in a window of their own.
- **Backspace** — go to the parent folder (the default) or delete, like Delete.
- **Selection** — the file under the cursor takes part in operations together with the selected ones. Off — as in Total Commander: if anything is selected, operations take only the selection.
- **Keyboard shortcuts** — a set (Totum Commander, Total Commander, Midnight Commander) and the "Edit shortcuts…" window: click a command's shortcut and press a new one, ⎋ keeps it, ⌫ removes it. A shortcut taken by another command moves to the chosen one and is removed there. A command's shortcut is its menu bar item's shortcut, also shown by the palette (⌘P) and the tunnel; the old key of a moved command no longer works in the panel. "Restore all defaults" puts everything back. Total Commander set: ⌥F7 search, ⇧F6 rename, ⌥F5/⌥F9 pack/unpack, ⌃R refresh, ⌃U swap panels, ⌃D favourite folders, ⌥↩ properties, ⌃T/⌃W tabs. Midnight Commander set: ⇧F6 rename, ⌃R refresh, ⌃U swap panels, ⌃O terminal, ⌃\ favourite folders, ⌃⌥S search.
- **Sound keys** — tells whether macOS holds one of F10–F12 with its own shortcut, and frees it with one button (section 15).
- **Cmd+Q** — whether ⌘Q quits the program; switch it off so as not to quit by accident.

### Drawer
- **Drawer on a keyboard shortcut** — a one-panel Totum at the edge of the screen. The shortcut (⌃⌥T by default) slides it in from any app, and the same shortcut hides it. Until then it stays above other apps: drag a file from it into a browser, mail or a messenger, open, view or run it. It has tabs and folders of its own, while keys, menus, clouds and servers are the same as in the main window. The red button hides the drawer rather than closing it.
- **A program of its own.** The drawer is a small program, "Totum Drawer", inside Totum, with its own menu bar icon: show the drawer, open Totum, drawer settings, quit the drawer. It works even when Totum itself is closed; turn it on and off in Settings ▸ Drawer.
- **Its own settings.** The drawer has its own shortcut, edge, tunnel, list view, colours and font — in its own settings window (the drawer's icon ▸ "Drawer Settings…", or the same button in Totum's settings). On first launch it takes them from Totum, then they live separately. Bookmarks, servers, clouds and passwords are shared between the drawer and Totum.
- **Launch at login** — the drawer is ready right after the Mac starts, even if you never open Totum. The program asks once; the entry is visible in System Settings ▸ General ▸ Login Items. Turning the drawer off removes the entry.
- **Shortcut** — click and press a new one; it needs ⌘, ⌃ or ⌥ (or an F key on its own), ⎋ keeps the current one. A shortcut that another app or macOS already holds will not be taken — settings say so.
- **Screen edge** — left, right, top or bottom. The drawer slides in on the screen under the pointer.
- **Remember the size after resizing** — a drawer you drag wider keeps that size until it hides. With this on, it also slides out at that size next time, with its own size for each edge; with it off (the default), it always slides out at the usual size.
- **Two panels** — the button in the drawer's title bar does the same.
- **To the other side** — the arrows button in the drawer's title bar moves it to the opposite edge: left to right and back, top to bottom. Only for this showing: hide it, and next time it slides in at the edge from settings again. A second press brings it straight back; a tunnel "facing the middle of the screen" moves over with the drawer.
- **Viewing** (F3 with "viewer in panel") opens a small window next to the drawer, on the side facing the middle of the screen: the list and the tunnel stay in place. The arrows move the cursor and the window shows the file under it; Esc, F3 or a click on the list close it. Editing (F4) with one panel opens in its own window.
- **Tunnel** — the strip of folders and operations, as between the main window's panels (section 13), but with a set of its own: what you add or remove with a right-click in the drawer's tunnel does not touch the main window's tunnel, and the other way round. With one panel the tunnel sits on the chosen side ("Tunnel with one panel": facing the middle of the screen, left or right), without swapping or proportions; with two it is between them. The palette's "to the tunnel" plus (⌘P) puts a command into the tunnel of the window the palette was opened from. Two buttons always stand at the bottom of this tunnel: **F-keys** — the Fn mode, the same one as the **Fn** button of the main window: turned on in one place, it is on in the other (section 15) — and **Terminal** (section 10). **Width** — drag the border between the tunnel and the list with the mouse, as in the main window (section 13); the drawer keeps a width of its own. The width slider in the drawer’s settings does the same.
- **Esc** hides the drawer when nothing else takes it: it first closes the quick filter, a rename, the preview window or the monitor; in the terminal Esc goes to the shell. The selection stays until next time.
- **F-key buttons at the bottom** — the F2–F9 and Terminal strip under the list. It is off by default: the operations are in the tunnel, and the F keys work without it.
- **Hide when clicking outside the drawer** — a click in another app or in the main Totum window slides the drawer away. Dragging files into it from Finder still works: a drag is not a click. Dialogs opened from the drawer do not hide it.
- **Stay when switching desktops** — off: the drawer hides when you move to another desktop. On: it comes with you to any desktop.
- **Trackpad gesture: two fingers from the left edge** — slide two fingers from the case onto the trackpad, left to right, and the drawer slides in (or hides, or Totum opens — whatever is chosen under Trackpad gestures; by default the gesture does nothing). It works from any app, even when Totum is closed. Ordinary swipes inside the trackpad are unchanged: Back in the browser works as before. To keep the browser from going back on the gesture itself, the drawer needs “Totum Drawer” allowed in System Settings ▸ Privacy & Security ▸ Accessibility (the Allow… button in the drawer settings). After a Totum update you may have to turn that permission off and on again. If there is no trackpad, the settings say so.
- **Reverse gesture: two fingers off the left edge** — with “Two fingers off the left edge hide the drawer” on (it is off by default), slide two fingers from right to left and on past the edge of the trackpad, and the drawer slides away. It fires once the fingers leave the trackpad; an ordinary left swipe that ends on the trackpad leaves the drawer alone. This gesture needs no permission. If the browser page has somewhere to go forward to, the same movement may turn that page too.

### Terminal
- **Reverse scrolling** — the terminal scrolls the same way as everything else on the system; the switch is for a mouse or trackpad that still makes it go the other way.
- **Open terminal in** — ask, the bottom of the window, the active, left or right panel.
- **⌘` and terminal button** — hide the terminal (what runs in it keeps running) or close and stop it.
- **External terminal** — what opens "Open in Terminal"; only installed terminals are listed.
- **Programs in the terminal may copy to the clipboard** — tmux, vim and other programs (also on a server over ssh) copy to you with OSC 52; uncheck it so the clipboard changes only with your own ⌘C.
- **Terminal look** — colours of the background, text, cursor, selection, the strip with the search field, and tabs (tabs default to the accent colour; selection is picked from the background and text by default, so letters stay readable on it); "Default" in the colour window brings the original back. Sliders — tab height and largest tab width. Everything changes at once, shells are not restarted; on a light strip the search field and icons turn dark.
- **Keys** — ⌘D and ⇧⌘D split the terminal, ⌥⌘ with the arrows moves to the neighbouring part, ⌘T opens a tab in the part, ⌘W closes a tab (the last one with its part), ⌥1…⌥9 and ⇧⌘] ⇧⌘[ pick a tab of the part, ⌘] and ⌘[ go to another terminal of the window (section 10).

### List view
- **Sorting** — the default field and direction; "Remember sorting in every folder" (section 2.2).
- **Git state** — show Git marks in the list (section 2.6).
- **List rows** — brief-mode column width, row height, icon scale, gap between name and icon, icon inset from the edge (in detailed and brief modes), gap between columns (between brief-mode columns and between thumbnails).
- **Thumbnails mode** — tile size.
- **The ".." icon** — kind (chevrons, arrow, to the top level…), scale and weight.

### Design
- **Theme** — system, light or dark.
- **App accent** — the accent colour and the colour under the cursor; colours of folder icons, folder and file names, selected files; alternating rows and their colour; grid lines — vertical, horizontal, their colour and opacity; panel background, interface colour, window title. Every colour has its own picker: hue, saturation, brightness, eyedropper, saved colours.
- **About this Mac** — processor, memory, graphics and whether beauty mode is available: it needs Apple Silicon with a GPU of 14 cores or more.
- **Beauty mode** — blur, glow and other interface effects.
- **Smooth animation** — the icon and font under the cursor do not jump to the new size but grow into it; at launch the rows slide into place like a staircase.
- **Cursor effects** — height, width, corner rounding, blur, offset and anchor on X and Y.
- **Custom cursor (mask)** — the "Draw…" button: white is the body of the cursor, black is transparency. Brush, pen, eraser, "Invert", "Clear"; presets — horizontal and vertical gradients, edges, bar, capsule, ellipse, slant, arrow; a picture of your own — "Load…" or dragged straight onto the canvas.

### File colours
- **Rules** — names are coloured by masks (`*.dmg;*.pkg`): a colour for the light and for the dark theme, "Recent files only" with gradual fading. The order of the rules — by dragging. Recent means it appeared in the folder or was overwritten within the rule's period. In system folders (/System, /Library, /usr and the other system roots), in ~/Library, in cache folders and in hidden ones nothing is marked new at all — neither by colour nor by the counter: programs rewrite their files there all the time.
- **Mark folders with something new inside** — after the name of a folder where files appeared or were overwritten within the period of the "any name" rule, at any depth, stands a counter, "+12": that many new files inside. It takes the colour of the folder's name — under the cursor, of the name under the cursor — and fades towards the end of the period. In thumbnails the counter is a plaque in the corner of the picture. A dropped file shows up at once, even one brought in through Finder while the app was in the background: what is new comes from the disk's change log, older things from Spotlight; the disk is not walked. Network and hidden folders get no counter.

### Cursor
- **Custom cursor color** — the cursor background and the colour of the text under it. Off — the cursor takes the app accent, and the name under it is picked to contrast.
- **Outline the cursor** — colour and width: a crisp rim around the blurred body.

The shape, blur and mask of the cursor live in "Design", in the "Effects" group.

### Folders & icons
- **Icon style** — Catalog V3…V9, Totum or your own. It is chosen for the theme on screen right now (the title names it) and remembered separately for light and dark.
- **File icon style** — macOS or Totum. Totum draws its own icons: colour and symbol by kind of file (about fifty kinds — scripts, databases, keys and certificates, settings, logs, 3D models, subtitles, virtual machine images and more), with the extension at the bottom. Over a hundred programs and formats get an icon of their own: Blender, Maya, 3ds Max, Cinema 4D, Houdini, ZBrush, Substance, USD, AutoCAD, SolidWorks, Fusion, SketchUp, Revit, KiCad, 3D printing, After Effects, Premiere, Final Cut, DaVinci Resolve, Ableton, FL Studio, plug-in presets, Photoshop, Illustrator, Figma, camera RAW, Word, Excel and programming languages. Fifteen hundred extensions in all. Files without an extension are recognised by name and place: HEAD, index and everything else inside `.git`, Makefile, Dockerfile, README, LICENSE, id_rsa, .zshrc, .gitignore; a file you may run is a program (EXEC). macOS icons follow the extension, as in Finder. Light and dark themes each keep their own choice.
- **Outline icons that blend into the panel** — macOS style only: the thinnest line in the accent colour around icons that nearly vanish against the panel; icons that already stand out are left alone. Remembered separately for light and dark.
- **Show custom folder pictures** — pictures assigned to folders in Finder or in "Properties" (⌘I).
- **Icon under cursor** — enlarge it, the amount, the neighbour reach.

**Your own folder style.** The "Custom…" tile takes an SVG or a PNG and checks it strictly: what breaks the rules is not taken, and the refusal says what to fix. An SVG recolours to the folder colour like the built-in styles: a square canvas (viewBox), filled shapes only, colour roles — `#FF00FF` folder colour, `#B000B0` darker, `#FFFFFF` white, `#000000` shadow (may be translucent); no text (convert it to outlines), images, links, scripts, hidden layers, gradients, masks or filters; styles only as plain classes (`.st0 { fill: #FF00FF; }`), the way Illustrator writes them; up to 200 KB. "Sample SVG…" saves a ready folder drawn to these rules — redraw it as you like. A PNG is a square of 512 to 2048 px on a transparent background, up to 2 MB: it is recoloured by lightness (its main tone becomes the folder colour) or, with "Recolour to the folder colour" off, kept as it is. The picture is copied to the app — the original can be deleted. To remove a style of yours — the cross on hover or a right-click.

### Font
- **List font** — family, bold, size, letter spacing, preview.
- **Font under cursor** — whether to enlarge it and by how much. Neighbouring rows grow part of the way; how far it carries is set by "Neighbour reach" in "Folders & icons".

### Tabs
- **Where disks and network open** — each kind of place has its own choice, "In its own tab" or "In the current tab": network shares, the network browser, external disks and flash drives, disk images and vaults, clouds. Its own tab means one tab per disk: clicking the disk returns to that tab even after you walked off to another folder in it, and when the disk is ejected (a cloud — removed from the volume bar) the tab closes and the panel returns to the tab the disk was opened from. A disk opened in the current tab sends that tab back to its previous folder when ejected. **From a pinned tab — always in its own tab**: a pinned tab never forgets its folder, so a disk opened in it would have to be opened again. Servers (FTP, SFTP) always open in a tab of their own.
- Tab font, rounding, tab height, width and minimum width, tab bar height, spacing between tabs.
- **Active tab lift** — how many points the active tab stands above the others (0 keeps them level). If the raised tab does not fit, the tab bar grows.
- **Active tab** — fill opacity and title colour. The fill is the app accent from "Design".

### Center Divider
- Divider width (20 to 240; or drag the tunnel’s edge with the mouse), gap between links and operations, spacing between icons (up to 20 px), vertical offset.
- Show the folder links; labels under the icons and their font size. Labels fit once the divider is wide enough.

### Context Menu
**Your own menu** — the context menu for files and folders is built by hand. On the left, every program command (the same ones the menu bar and the ⌘P palette hold) with a search field: **＋** puts a command into the menu, the **down arrow** puts it under the "More" button. On the right, two lists: **Menu** — what is seen at once, and **Under the "More" button** — what appears after pressing it. In every row the arrows change the order, the sideways arrow moves an item between the parts, **✕** takes it out of the menu for good. Everything can be taken out, down to the last item. **Separator** is one more entry in the left-hand list and can be placed as many times as wanted. **Defaults** brings back the menu the program came with.

An item still shows only when it applies to the file: "Unpack" for an archive, "Follow Symlink" for a link. A program command that is unavailable at that moment does not disappear — it goes grey. Pressing "More" adds the rest straight into the open menu: it neither closes nor is built again, and the rows already read stay where they were. The menu on empty space is short and is not built here. Below — font size, icon size, padding, highlight rounding, minimum width, with a live preview of the real menu.

### Network & NTFS
- **Speed limit** — a ceiling for network transfers so a big upload does not take the whole line; it applies from the next file.
- **Send remote operations directly to queue** — transfers with servers go straight into the operation queue (section 4.5) and run in the background.
- **NTFS writing** — the administrator password can be saved in the Keychain, after which the program stops asking for it on every write; "Remove password" deletes it.

### Updates
The installed version and build, when the last check was, "Check", "You have the latest version" or a red **"Update to …"** button — the image is downloaded from GitHub, the release signature is checked (with the author's key built into the program) along with the published checksum — a tampered image will not install, put in place of the previous version, and the program relaunches; a program running straight from the image or from a temporary copy is first asked to be moved to Applications. **Check for updates** — at launch and every three days: one request to GitHub with nothing about you. When a new version is out, the Settings button gets a red dot, the section a red circle with the number of versions that came out, and below, under "What's new", the notes of each of them, newest first. Totum also reminds you itself: a window shows the version number and what is new. "Install" puts it in place right there, with the progress in the same window; "Cancel" brings the window back in a day, or at once if yet another version comes out. While the check is off, there is no window.

### About
Version and build, developer, company, licence, repository, contact, an "All releases on GitHub" button. Below — a word on supporting the project through PayPal; nothing in the program depends on it.

---

## 15. Key Summary

| Key | Action |
|---|---|
| F1 | Help (where F1 is taken by brightness — fn+F1 or ⇧⌘?) |
| F2 / F3 / F4 | Rename / View / Edit |
| F5 / F6 / F7 / F8 | Copy / Move / Folder / Delete |
| ⇧F8, ⇧⌦ | Delete, bypassing the Trash |
| F9, ⌘F | Search |
| F10 / F11 / F12 | Sound: mute / quieter / louder |
| ⌘F5 / ⌘F9 | Pack / Unpack |
| ↩ / ⇧↩ | Open / open a disk image the other way (a real ISO — mount it) |
| ⇧⌘↩ | Calculate folder sizes |
| ⌫ | Enclosing folder (or delete, by setting) |
| ⌘↑ / ⌘[ / ⌘] | Enclosing folder / Back / Forward |
| ⇧ + two-finger swipe | Left — enclosing folder; right — back down the same trail, one folder per swipe, to where the climb began; with no trail, forward in the history or into the folder under the cursor |
| ⇥ | Other panel |
| Space | Quick view or select (by setting) |
| ⌘A, Num +, Num −, Num * | Select all, by mask, deselect by mask, invert |
| ⌘C / ⌘X / ⌘V | File clipboard |
| ⌘Z / ⇧⌘Z | Undo / redo an operation |
| ⌘R | Refresh |
| ⇧⌘. | Hidden files |
| ⌃B | Branch view |
| ⌘1 / ⌘2 / ⌘3 | Detailed / Brief / Thumbnails |
| ⌘T / ⌘W / ⌃⇥ / ⌃⇧⇥ | Tabs: new, close, next, previous |
| ⌘D | Favorite folders |
| ⌘I | Properties |
| ⌘P | Command palette (there ⌘↩ — to the tunnel) |
| ⌘` | Terminal |
| ⌘D / ⇧⌘D / ⌥⌘←↑↓→ | In the terminal: split side by side, one above the other, to the neighbouring part |
| ⌘T / ⌘W / ⌥1…⌥9 / ⇧⌘] ⇧⌘[ | In the terminal: new tab in the part, close the tab, tab by number, neighbouring tab |
| ⌘] / ⌘[ | From a terminal — the next and previous terminal of the window |
| ⌃U | Swap panels |
| ⇧⌘N | Connect to server |
| ⌘, | Settings |
| ⇧⌘? | Help |
| ⎋ | Clear selection, close the filter, view, monitor, palette; interrupt the branch read |
| Any letter or digit | Quick filter |

The **Fn** button in the footer (in the drawer, "F-keys" at the bottom of the tunnel) toggles the F-key mode: with it F1–F12 reach the program without the fn key. The mode is one for the main window and the drawer, and works while either of them is in front. If some F-keys are captured by another program (often Parallels — F6), you are told.

**When another program holds an F-key** — a Launchpad replacement for macOS 27 on F4, say, or Parallels on F6 — the system hands the press to it, and it never reaches Totum Commander. The setting "Take F-keys from other programs" (Settings ▸ Keys ▸ F-keys, on by default) brings them back: while Totum Commander is in front, its F-keys are its own; in other programs they work as before. Only keys assigned to commands are taken, and only without ⌘ and ⌃ — system shortcuts such as ⌘F5 stay with the system. It needs the Accessibility permission; when keys are taken, the program offers to grant it. Launchpad replacements that know the `UsesFunctionKeys` Info.plist convention let go of F4 themselves while Totum Commander is in front — then no permission is needed.

**⌘1, ⌘2 and ⌘3 switch desktops instead of the list view?** Then macOS has "Switch to Desktop" on them. Turn **Fn** on: while Totum Commander is in front, these shortcuts are its own — the detailed, brief and thumbnail views. The setting and the permission are the same as for the F-keys; the drawer has a permission of its own, "Totum Drawer". They still switch desktops from other programs, or with **Fn** off.

The mode switches the whole keyboard at once — it cannot be set per key — and F10–F12 stop being sound keys. The program does their work itself: **F10** mutes, **F11** turns it down, **F12** turns it up, in the same steps macOS uses. No system volume badge appears. It does not matter who put the keyboard in that mode — the **Fn** button or your own macOS setting: once the key reaches the program, it no longer controls the sound, so the program does it instead.

If F11 shuffles windows off the screen instead of changing the volume, and F10 shows the program's windows, macOS has taken those keys for Mission Control and they never reach any program. The easiest way to see and fix this is in the program itself: **Settings ▸ Keys ▸ “Sound keys”** — the section says whether macOS is holding one of the keys and frees it with a single button. The same by hand: **System Settings ▸ Keyboard ▸ Keyboard Shortcuts ▸ Mission Control**, uncheck “Show Desktop” (F11); the shortcut can be switched back on there. In a new user account it is on by default.

**F1** opens this manual. On some keyboards plain F1 is taken by the system for screen brightness and never reaches any program — then **fn+F1** and **⇧⌘?** do it.

---

## 16. Where to Find Help Inside the Program

- **⇧⌘?** — the help window with topics and text search.
- The **"How it works"** buttons in the folder comparison, checksums, splitting, multi-rename, rules and PDF windows.
- The **"?"** sign at the quick filter — how to write a mask.
- Tooltips on the toolbar, footer and tunnel buttons.

If you did not find an answer, caught a bug, or want something the program does not do yet, write: **pixmap1981@gmail.com**. The address is also in Settings ▸ About.

---

## Appendix. Menu Bar

Every command of the program by menu, with its keys. The same commands can be found in the ⌘P palette and placed as buttons in the tunnel.

### Totum Commander
About Totum Commander · Settings… ⌘, · Hide Totum Commander ⌘H · Hide Others ⌥⌘H · Show All · Quit Totum Commander ⌘Q (in "Settings ▸ Keys" ⌘Q can be switched off so the program is not closed by accident)

### File
New Tab ⌘T · Close tab ⌘W · Tabs ▸ (next ⌃⇥, previous ⌃⇧⇥, rename, pin, close others, close all but pinned, colour) · Open · Open With… · Show in Finder · Open in Terminal · Create folder F7 · Create text file ⇧F4 · View F3 · Edit F4 · Rename F2 · Copy to the Other Panel… F5 · Move to the Other Panel… F6 · Delete F8 · Delete, Bypassing the Trash ⇧F8 · Pack to archive… ⌘F5 · Unpack… ⌘F9 · Archive Here ▸ · Create Link ▸ · Copy file path · Copy path · Change Attributes… · Properties ⌘I · Connect to Server… ⇧⌘N · Close Window ⇧⌘W

### Edit
Undo ⌘Z · Redo ⇧⌘Z · Cut ⌘X · Copy ⌘C · Paste ⌘V · Select All ⌘A · Select by Mask… · Unselect by Mask… · Invert Selection · Select Files of the Same Type · Clear Selection

### View
Detailed ⌘1 · Brief ⌘2 · Thumbnails ⌘3 · Sort By ▸ · Columns ▸ · Hidden Files ⇧⌘. · Branch View: Files of All Subfolders ⌃B · Refresh ⌘R · Calculate Folder Sizes ⇧⌘↩ · Terminal ⌘` · System monitor · Disk information · Trash · Shelf · Operation Queue · Toggle light / dark theme

### Go
Enclosing Folder ⌘↑ · Back ⌘[ · Forward ⌘] · Home ⇧⌘H · Desktop ⇧⌘D · Documents ⇧⌘O · Downloads ⌥⌘L · Applications ⇧⌘A · Pictures · Music · Movies · Root of the Disk ⇧⌘C · Favorite Folders ⌘D · Browse .app as a folder · Follow Symlink · Other Panel · Swap Panels ⌃U · Open Left Folder in Right Panel · Open Right Folder in Left Panel · Panel Proportions ▸

### Tools
Command palette… ⌘P · F9 Search ⌘F · New Encrypted Vault… · Lock / Unlock Vault · Encrypt with a password (age)… · Decrypt… · Make a PDF… · Merge into one PDF… · Split the PDF… · Rotate the pages… · Convert the images… · Read the text… · Remove metadata… · Apply Rules to This Folder · Rules… · Multi-Rename… · Checksums… · Compare folders… · Compare Files… · Split file… · Join parts… · Tags ▸ · Send to ▸ · Open Disk Image the Other Way · Mount / Unmount Disk Image · Uninstall the program…

### Window, Help
Minimize ⌘M · Zoom · Totum Commander Help ⇧⌘? (a window with topics: folder comparison, checksums, tags, PDF, rules, Git, file splitting, multi-rename, monitor; with text search).

Keys without ⌘ (the F-keys, ⌃B, ⌃U) act while the keyboard belongs to the file list; in the terminal and in the rename field they are not intercepted.

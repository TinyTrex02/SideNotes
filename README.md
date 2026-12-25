# SideNotes

A small notes panel that lives at the side of your Mac's screen. Press **⌥⌘N**, write the thing down, and get back to what you were doing.

![SideNotes floating beside a document on a Mac](docs/images/hero.png)

## Why not just use Apple Notes?

Apple Notes is a good place to keep notes. SideNotes is for the moment you need to take one.

| | SideNotes | Apple Notes |
|---|---|---|
| **Where it lives** | Floats above your other windows, full-screen apps included | In its own window, or a Quick Note |
| **When you're not using it** | Shrinks to a dot you can put on any screen edge | Minimize or close it |
| **Voice** | One shortcut from anywhere, and the words appear in your note | Open a note, then start dictation or a recording |
| **Your files** | Plain files on your Mac, with a daily backup you can open in a browser | Stored in your Apple account or on your Mac |

You don't have to choose. SideNotes can copy your notes to Apple Notes, so they also reach your iPhone.

It suits note-taking alongside something else: a podcast, a lecture, a call, or code you're reading.

## Features

### A dot that stays out of the way

Click the dotted circle to shrink the panel to a dot. Click the dot to open your notes, or hold and drag it somewhere else. It snaps to the nearest edge and stays there, even after a restart.

![The SideNotes dot being moved across the screen](docs/images/dot.jpg)

### Easy to move

Drag the panel by the top bar or any empty space around the buttons. It stays where you leave it, even partly off the screen.

### Talk instead of typing

Press **⇧⌥⌘N** in any app and start speaking. Words appear in the note as you say them. Press Return to keep the text or Esc to discard it.

Speech is recognized on your Mac when it supports that. Otherwise the audio is sent to Apple.

![Dictating into a note, with a live waveform](docs/images/voice.jpg)

### Grey or matte black

Grey mode has an opacity slider, so you can see what's behind your notes.

![The same note in grey mode and dark mode](docs/images/themes.jpg)

### And the basics

- Bold, italic, underline, strikethrough and three text sizes
- Checklists you can click, and dividers
- Links on any text, with web addresses linked for you
- Images you can paste, drag in and resize
- Search across every note
- Recently Deleted, so a wrong click isn't the end of a note

## Install

You need macOS 13 or later and Apple's command line tools. If you don't have the tools yet, run `xcode-select --install` first.

```bash
git clone https://github.com/TinyTrex02/SideNotes.git
cd SideNotes
./install.sh
```

This builds the app, puts it in Applications, sets it to open at login and starts it. To update, run `git pull` and then `./install.sh` again. macOS may ask for permissions again after an update.

## Shortcuts

| Shortcut | What it does |
|---|---|
| ⌥⌘N | Show or hide SideNotes, from any app |
| ⇧⌥⌘N | Start or stop dictation, from any app |
| ⌘F | Search all notes |
| ⌘B / ⌘I / ⌘U | Bold, italic, underline |
| ⇧⌘X | Strikethrough |
| ⌘K | Add, change or remove a link |
| Return / Esc | Keep or discard while dictating |

## Syncing with Apple Notes

Right-click the menu bar icon and choose **Sync to Apple Notes Now**. After the first successful sync, changes are sent automatically. You can turn that off in the same menu.

- Sync goes one way, from SideNotes to a "SideNotes" folder in Apple Notes. Changes made in Apple Notes don't come back.
- If you edit a copy in Apple Notes, SideNotes leaves it alone and adds its newer version as a separate note.
- Nothing outside that folder is touched.

## Your data

Notes are stored in `~/Library/Application Support/SideNotes`. A backup is made about once a day while you use the app, and the newest 30 are kept. There is no SideNotes account and no analytics.

SideNotes asks for the microphone and speech recognition when you first dictate, and for access to Notes when you first sync.

## Development

SideNotes is written in Swift with AppKit and SwiftUI, and has no dependencies. To run a build without touching your real notes:

```bash
SIDENOTES_DATA_DIR=/tmp/sidenotes-dev swift run
```

Dictation needs the installed app, because macOS reads the permission text from the app bundle.

*The screenshots show the real app window with sample notes, placed on an illustrated desktop.*

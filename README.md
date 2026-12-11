# Sseuksak

**English** | [한국어](README.ko.md)

A macOS menu bar app that cleans up your Mac on a schedule. *Sseuksak* (쓱싹) is the Korean sound of a quick sweep.

<img src="docs/clean.png" width="720" alt="Sseuksak clean window: sidebar of categories and a summary with a ring of reclaimable space">

## Features

- **Scheduled scans:** pick a day and time; Sseuksak scans quietly in the background (it waits when the battery is low).
- **Menu bar dot:** an amber dot appears when cleaning is due: junk over a size you set, free space under 10%, or a long time since the last clean.
- **Cleanup (pre-checked when safe):** app caches, old logs, the Trash size, Xcode DerivedData and unavailable simulators, npm and Homebrew caches, installers in Downloads, old iPhone backups and Messages attachments.
- **You pick (never pre-checked):**
  - Old big files you haven't opened in a year
  - App uninstaller that also finds leftover settings, caches and support files
  - Duplicate files, always keeping at least one copy
- **Disk map:** see what fills your home folder and click into folders.

Everything goes to the **Trash**. Sseuksak never deletes anything permanently and never touches system folders. There is no RAM cleaner and no virus scan.

## Install

You need an Apple Silicon Mac with macOS 14 or later.

1. Download the DMG file from [Releases](https://github.com/taeStyle/Sseuksak/releases/latest), open it, and drag `Sseuksak.app` to the Applications folder. From then on the app tells you when a new version is out and can update itself.
2. Open the app. It isn't signed with an Apple certificate, so macOS may block it. If it does, go to **System Settings → Privacy & Security** and click **Open Anyway**.
3. To see the Trash, iPhone backups and app containers, give it **Full Disk Access** in **System Settings → Privacy & Security**.

**Website:** [itchworks.net/en/sseuksak](https://itchworks.net/en/sseuksak)

## Build it yourself

You need the Xcode command line tools.

```bash
./build.sh
```

`./test.sh` runs the tests.

## License

[MIT](LICENSE)

---

Built with [Claude Code](https://claude.com/claude-code).

<div align="center">

<img src="docs/icon.png" width="128" alt="Catapult icon: a file flying through a hoop">

# Catapult

**Stop looking for your Mac in AirDrop.**

Press ⌥⌘S, drop a file, and it is on your other Mac.

### [Download for Mac](https://github.com/arkonelizarov/catapult/releases/latest/download/Catapult.dmg)

<img src="docs/screenshot.png" width="370" alt="The Catapult window: two Macs, with photos on their way to one of them">

</div>

Catapult is a free, open-source Mac app that sends files and folders between your own Macs over the local network. One shortcut opens it in any app, and your other Mac is always in the same place. Pair two Macs once, and files arrive without questions, encrypted, straight from Mac to Mac.

## What it does

- **Finds your Macs.** Every Mac on your network with Catapult open is in the window, ready for your files.
- **Sends anything.** Files and whole folders, as large as the other Mac has room for.
- **Keeps it safe.** Every file is encrypted and goes straight from one Mac to the other, with no cloud in between. Only Macs you paired with a PIN can send you files.
- **Leaves no mess.** A file appears only when all of it has arrived, and never replaces another.

## Get started

1. [Download Catapult](https://github.com/arkonelizarov/catapult/releases/latest/download/Catapult.dmg) on both Macs, open it and drag Catapult to Applications. Then open Catapult from there.
2. When macOS asks, allow Catapult to find devices on your local network.
3. Press **⌥⌘S** or click the Catapult icon in the menu bar. The window stays open until you close it, so drag files onto the other Mac whenever you like.
4. The first time, click **Show PIN** on the other Mac and type that PIN on this one.

To choose other keys, click the keyboard icon. Files arrive in the Catapult folder in your home folder. Right-click the folder icon to choose another one. Catapult needs a Mac with Apple silicon and macOS 14 or later.

To unpair a Mac, right-click it. If it is not around, right-click the title of the window and choose it under **Unpair**.

To remove Catapult, turn off Auto-launch, quit, and move it to the Trash. Your received files stay, and so do the list of paired Macs in `~/Library/Application Support/co.superdone.catapult`, your settings in `~/Library/Preferences/co.superdone.catapult.plist` and the key, which is called `co.superdone.catapult` in Keychain Access. Time Machine backs all of these up, like other files.

## Questions

**What do I need?**
Two Macs on the same network, both with Catapult open. It does not work with iPhone, Windows or Linux.

**Does it work without internet?**
Yes. The Macs only need the same local network, by Wi-Fi or cable.

**What does it cost?**
Nothing. There is no trial, no subscription and no account.

**Is it safe?**
Yes. Every transfer is encrypted, and both Macs check each other. A new Mac can send you files only after you click **Show PIN** and the PIN is typed there. See [how Catapult protects your files](docs/SECURITY-STANDARD-SUMMARY.md).

**What does it send?**
Your files, only to the Mac you choose. Catapult also asks GitHub for new versions, unless you turn auto-update off. It has no ads and no tracking.

**Does anything get lost on the way?**
Contents, names, dates and permissions arrive as they are. Finder tags and other extra data that macOS keeps next to a file do not. A few very old files, such as fonts from the 1990s, keep everything there and arrive empty: send those as a ZIP.

**I moved to a new Mac. What now?**
Pair it once with your other Macs, also with the old one. Each Mac has its own key, so the new one gets a new key.

**Why does macOS ask before opening an app I sent?**
Everything that arrives is marked as coming from another Mac, as with AirDrop, so macOS checks apps before their first start.

**Why does it ask for the local network?**
That is how your Macs find each other. It is the only permission Catapult needs.

---

<sub>Icons by [Lucide](https://lucide.dev) · [For developers](docs/DEVELOPMENT.md) · [Security](SECURITY.md) · [MIT License](LICENSE)</sub>

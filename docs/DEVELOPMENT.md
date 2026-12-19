# Development

You need Xcode and `brew install xcodegen`.

| Command | What it does |
| --- | --- |
| `scripts/build.sh --local` | Builds Catapult without a developer account. |
| `scripts/build.sh --test` | Runs the tests: two complete Macs on localhost, also with random data. `TEST_RUNNER_CATAPULT_SEED=123` in front repeats a run. |
| `scripts/build.sh --screenshots` | Draws the window and the logo into `docs`, without opening the app. |
| `scripts/build.sh --install` | Builds a signed copy and puts it in Applications. |
| `scripts/build.sh --release` | Makes a signed and notarized app for any Mac, in two files: `build/Catapult.dmg` to download, and `build/Catapult.zip`, from which installed copies update. Both belong to every release under these names. Everything must be committed first. |

The last two need `Config/Local.xcconfig`:

```
DEVELOPMENT_TEAM = ABCDE12345
CATAPULT_UPDATE_REPOSITORY = your-name/your-repo
```

## Architecture

```mermaid
flowchart LR
    subgraph app["Catapult, one process"]
        Window["Window and menu bar icon<br>PanelView, CatapultApp"] --> Model["AppModel"]
        Model --> Node["Node<br>finds, sends, receives"]
        Model --> Updater["Updater"]
        Node --> Store["DeviceStore, MacKey"]
        Node --> Inbox["Inbox"]
        Node --> Outbox["Outbox"]
    end
    Other["Another Mac"] <-->|"encrypted, local network"| Node
    GitHub["GitHub releases"] -->|HTTPS| Updater
    Store --- Disk[("Keychain, paired.json")]
    Inbox --> Folder[("Folder for received files")]
```

**Parts.** `Sources/Catapult` is the app: the window, the menu bar icon, the shortcut and the login item. `Sources/CatapultCore` is everything that can be tested without it: the protocol, pairing, transfers, stored data, updates, and when Auto-launch is turned on. The app knows the core; the core knows nothing of the app.

**Processes.** One, with the rights of the user who opened it: no helper, no administrator rights, no App Sandbox. macOS starts it at login if Auto-launch is on. During an update `ditto` unpacks the download, and a short `/bin/sh` script opens the new copy after the old one has ended. If Catapult crashes, nothing restarts it; what was half received is removed at the next start.

**From start to end.** Quit any copy that was opened earlier, or this one if another was opened later → take over its data → read the key and the paired Macs → listen and look for other Macs → a minute later, look for an update. Quitting ends all transfers.

**Data.** Each has one owner. Only `FormerName` also writes the list and the choices, once, before their owners read them.

| What | Where | Owner |
| --- | --- | --- |
| This Mac's private key | Login keychain, `co.superdone.catapult` | `MacKey` |
| Names and public keys of paired Macs, JSON | `~/Library/Application Support/co.superdone.catapult/paired.json`, mode 600 in a folder with mode 700 | `DeviceStore` |
| A list that could not be read, set aside | `paired.json.damaged` next to it, replaced by the next one | `DeviceStore` |
| Choices: Auto-update, shortcut, folder | `UserDefaults` | `Choices` |
| What has been done once: `started`, `tookOver`, `closedFolder`. What the window still has to say: `notice`. Which Mac the key was made for: `mac`, `mayHaveTwin` | `UserDefaults` | `AutoLaunch`, `FormerName`, `ReceivedFolder`, `AppModel`, `MacKey` |
| Received files | `~/Catapult` or the chosen folder, at first in a hidden `.catapult-…` folder there | `Inbox` |
| A downloaded update | The temporary folder, until it is installed | `Updater` |

The key, the list and the choices stay until the user removes them, also when Catapult is removed. A Mac leaves the list when it is unpaired.

**Network.** Other Macs on the local network (TCP, found with Bonjour). Macs that are close can also connect directly over Wi-Fi, without a common network. And over HTTPS `github.com`, and the server it sends the download from. Nothing else. `api.github.com` is not used: it answers only 60 questions an hour for everyone behind the same address.

**Trust.** What comes from outside, and the file that checks it:

| From | Checked by |
| --- | --- |
| Anyone on the network, before they show who they are | `Handshake`, `Wire`; `Node` limits how many connections wait |
| Someone who wants to pair | The person at this Mac, then `PINExchange`; `Node` limits the tries |
| A paired Mac: sizes, paths, links, names, reasons | `Inbox`, `Entry`, `Handshake.shown` |
| GitHub's answer | `Release`: the version, and how large the download may be; `Redirects`: only HTTPS. The address of the download is not taken from it |
| The downloaded archive, before its signature can be checked | `Unpack`: size, time, and nothing but the app in it |
| The downloaded app | `Signature`: team, notarization and identifier; `Updater`: version |

**Decisions that are hard to undo.**

- *Own protocol, version 1, instead of TLS.* Macs know each other by key, without certificates or a server. The version is the fifth byte of every connection; a sending Mac that gets another one asks to update Catapult on both Macs.
- *CPace with a short PIN instead of comparing long codes.* Four digits are quick to type, and the PIN cannot be worked out from what was sent.
- *The login keychain instead of the data protection keychain.* The latter needs a build signed with a developer account, and `--local` builds have none.
- *No App Sandbox.* Catapult replaces itself when it updates, which a sandboxed app may not do.
- *No libraries:* only what comes with macOS.

**Not covered by tests.** `AppModel`, the window, the menu bar icon and the shortcut need a running app; what they decide is in the core where possible. `MacKey` is tested up to the Keychain, because a test must not touch the user's. Finding Macs needs a real network, so the tests connect directly on localhost.

**The updater** does the same as in the other Superdone apps and shares `Unpack` with them. `Updater` and `Release` are put together differently: here the updater gets its network, temporary folder and ways to open and quit from outside, so that tests can run all of it.

## How it works

- **Finding.** Macs announce themselves over Bonjour as `_catapult._tcp`, with the fingerprint of their key.
- **Encryption.** Each connection has new X25519 keys and AES-256-GCM with numbered messages. Each Mac signs the connection with its permanent Ed25519 key, which is kept in the Keychain.
- **One key, one Mac.** Migration Assistant copies the key to a new Mac, and two Macs with one key could not see each other. So a key that was made for other hardware is replaced at the start. Versions before 1.0.0 did not write down the hardware; if two such Macs find each other, one of them takes a new key. That happens only once, because anyone on the network could claim to have the same key.
- **Pairing.** Unless both Macs know each other's key, the receiving Mac first asks its user, and then shows a four-digit PIN made for that connection. CPace proves that both sides have the same PIN without giving it away: an impostor gets one guess per try, three tries per PIN. Every attempt that does not end in pairing counts, however it ends. After three in a row pairing pauses for a minute, then for twice as long each time, up to an hour.
- **Receiving.** Files are written to a hidden folder next to their destination and moved into place when everything has arrived. Links are made last, so nothing can be written through them, and only if they stay inside the folder that was sent. Everything gets the quarantine mark, so Gatekeeper checks apps.
- **Waiting.** A question about pairing ends after three minutes, or when the other Mac leaves. A transfer in which nothing has moved for ten minutes is given up. A very large file that is still in iCloud may take longer than that to arrive on the Mac that sends it; then it has to be downloaded first.
- **The shortcut.** Catapult asks macOS for the keys for itself alone, and looks through the shortcuts of macOS. An app that took the same keys without asking for them alone is not noticed: macOS does not tell.
- **The portal.** `PortalMotion` in `CatapultCore` knows where everything is at each moment, `PortalView` draws it, and a small Metal shader in `Portal` draws the light. The shader is part of the source and is compiled on the Mac when the window first opens, so building needs no Metal toolchain. Nothing is drawn while nothing moves, in a closed window, or with Reduce Motion, which shows each state as a still picture.
- **Updating.** Catapult asks GitHub for the latest release a minute after it starts and then every hour. A download replaces the app only if it is signed with the same team's Developer ID, notarized and newer. This is checked when it arrives and again right before the swap, which waits until no files are moving and the window is closed or has not been used for five minutes. The new copy opens without a window, and is opened again if macOS did not start it the first time.
- **The disk image.** `scripts/dmg` makes it, the same for every Superdone app. Opened from there or from another read-only place, Catapult works, asks to be moved to Applications, and neither turns on Auto-launch nor updates itself. Its first start is the first one from an ordinary place. If the user turns on Auto-launch in the image, that start makes a new login item, because the first one may lead to the image; turned off there, it stays off.
- **The former name.** Until 0.3.0 the bundle identifier was `com.arkonelizarov.catapult`. At the first start `FormerName` takes over the settings and the list of paired Macs, and removes the old ones once the new can be read. Versions 0.2.3 to 0.3.0 leave the key of the Mac where this version may read it, and remove their own login item. After an older version the key is new, so the Macs must be paired again, and Auto-launch stays off until it is turned on.

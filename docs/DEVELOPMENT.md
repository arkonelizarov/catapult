# Development

You need Xcode and `brew install xcodegen`.

| Command | What it does |
| --- | --- |
| `scripts/build.sh --local` | Builds Catapult without a developer account. |
| `scripts/build.sh --test` | Runs the tests: two complete Macs on localhost. |
| `scripts/build.sh --screenshots` | Draws the window and the logo into `docs`, without opening the app. |
| `scripts/build.sh --install` | Builds a signed copy and puts it in Applications. |
| `scripts/build.sh --release` | Makes `build/Catapult.zip`, signed and notarized, for any Mac. Everything must be committed first. |

The last two need `Config/Local.xcconfig`:

```
DEVELOPMENT_TEAM = ABCDE12345
CATAPULT_UPDATE_REPOSITORY = your-name/your-repo
```

## How it works

- **Finding.** Macs announce themselves over Bonjour as `_catapult._tcp`.
- **Encryption.** Each connection has new X25519 keys and AES-256-GCM with numbered messages. Each Mac signs the connection with its permanent Ed25519 key, which is kept in the Keychain.
- **Pairing.** Unless both Macs know each other's key, the receiving Mac first asks its user, and then shows a four-digit PIN made for that connection. CPace proves that both sides have the same PIN without giving it away: an impostor gets one guess per try, three tries per PIN. Every attempt that does not end in pairing counts, however it ends. After three in a row pairing pauses for a minute, then for twice as long each time, up to an hour.
- **Receiving.** Files are written to a hidden folder next to their destination and moved into place when everything has arrived. Links are made last, so nothing can be written through them, and only if they stay inside the folder that was sent. Everything gets the quarantine mark, so Gatekeeper checks apps.
- **The portal.** `PortalMotion` in `CatapultCore` knows where everything is at each moment, `PortalView` draws it, and a small Metal shader in `Portal` draws the light. The shader is part of the source and is compiled on the Mac when the window first opens, so building needs no Metal toolchain. Nothing is drawn while nothing moves, in a closed window, or with Reduce Motion, which shows each state as a still picture.
- **Updating.** Catapult asks GitHub for the latest release a minute after it starts and then every hour. A download replaces the app only if it is signed with the same team's Developer ID, notarized and newer. This is checked when it arrives and again right before the swap, which waits until no files are moving and the window is closed or has not been used for five minutes. The new copy opens without a window, and is opened again if macOS did not start it the first time.
- **The former name.** Until 0.3.0 the bundle identifier was `com.arkonelizarov.catapult`. At the first start `FormerName` takes over the settings and the list of paired Macs, and removes the old ones once the new can be read. Versions 0.2.3 to 0.3.0 leave the key of the Mac where this version may read it, and remove their own login item. After an older version the key is new, so the Macs must be paired again, and Auto-launch stays off until it is turned on.

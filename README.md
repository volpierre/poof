<img src="Resources/icon.png" width="96" alt="">

# Poof

Uninstall a Mac app and the data it leaves behind, with one click.

Open Poof, find the app, click **Uninstall**. Poof quits the app and moves it to the Trash, together with its settings,
caches, logs, background jobs and saved data. Changed your mind? Click **Undo**.

<img src="Resources/screenshot.png" width="420" alt="The Poof window: a list of apps, each with an Uninstall button">

## Install

Paste this into Terminal:

```bash
curl -fsSL https://raw.githubusercontent.com/volpierre/poof/main/install.sh | bash
```

Needs macOS 13 or later, on Apple silicon or Intel. To remove Poof, drag it to the Trash.

<details>
<summary>Other ways to install</summary>

**Build it yourself.** Download this repository and run `./install.sh`. You need Apple's command line tools
(`xcode-select --install`), not Xcode.

**Download `Poof.zip`** from [Releases](https://github.com/volpierre/poof/releases). macOS will warn that it can't check
the app, because Poof is not notarized by Apple (that needs a paid developer account). To open it anyway, go to
System Settings → Privacy & Security and click Open Anyway.

</details>

## Permissions

**For most apps, none.** Poof never asks for Full Disk Access, and it never sees your password.

One question can come up: apps installed for all users of your Mac, which includes most App Store apps, can only be moved
by Finder. The first time you uninstall one, macOS asks whether Poof may control Finder, and Finder may ask for your
password. If you say no, nothing is removed, and you can still drag that app to the Trash yourself.

macOS also locks the data folders of some apps. Poof can't remove those, so it offers to show them to you in Finder.

## Is it safe?

- **Nothing is deleted for good.** Everything goes to the Trash until you empty it. Undo works until you close Poof or
  uninstall something else.
- **You can look first.** Click an app to see exactly what will be removed.
- **It leaves what it isn't sure about,** such as folders shared by all Microsoft Office apps, or data still used by a
  second copy of the app. It never looks in Documents, Desktop or Downloads.
- **It won't take you offline.** Quitting some VPNs and website blockers while they are active cuts your internet. Poof
  notices and asks you to turn them off first.
- **It has no account, no analytics and no updater,** and it never connects to the internet.
- **You can check the download.** Releases are built by GitHub from this source:
  `gh attestation verify Poof.zip -R volpierre/poof`

Found a security problem? See [SECURITY.md](SECURITY.md).

## What stays behind

Passwords in Keychain, locked data folders (see above), data of iPhone and iPad apps, and anything an app keeps in an
unusual place. If you find a leftover, please open an issue with the app's name and the path.

## For developers

```bash
swift run poof-check                                  # safety checks in a throwaway folder
swift run poof-check --list /Applications/Some.app    # show what would be removed, remove nothing
swift run poof-check --live                           # uninstall and restore a dummy app for real
./scripts/build.sh                                    # build/Poof.app
```

What gets matched is decided in [LeftoverFinder.swift](Sources/PoofCore/LeftoverFinder.swift). To publish a release, push
a tag such as `v1.0.0`.

Poof was written with the help of AI (Claude). [MIT License](LICENSE)

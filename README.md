# Unipane

**One window for your whole workday.** Unipane gathers the handful of apps you live in, web services and Mac apps alike, into a single window and switches between them instantly. It is built for 4–6 apps you use all day, not forty tabs.

![Unipane with Wikipedia open and the Today panel on the right](docs/images/main.png)

- **Web services inside, Mac apps beside.** Gmail, YouTube, Jira or any site opens in Unipane with WebKit. Teams, Outlook, Claude or any Mac app keeps running natively, and Unipane places its window in the middle of its own.
- **Things that play in the background are not apps.** Music sits in a bar at the bottom, video floats in Picture in Picture, your day lives in a side panel.
- **Fast to switch.** Click the sidebar, press ⌘1…9, or hold ⌥ and tap Tab, from anywhere on the Mac.

## Install

```bash
brew install --cask busune-studio/tap/unipane
```

Updates come with the rest of your Homebrew apps:

```bash
brew upgrade --cask unipane
```

Requires macOS 15 Sequoia or later, on Apple silicon or Intel. On first launch, allow Unipane under **System Settings → Privacy & Security → Accessibility** so it can place Mac apps (the section is called *Device Control and Data Access* on newer macOS).

No licence key or account. Unipane is not notarized by Apple; the cask clears the download quarantine so it opens normally. After an update macOS may ask again for Accessibility and for keychain access (choose **Always Allow**).

## What's inside

| | |
|---|---|
| **Sidebar and switching** | Sidebar with unread badges, ⌘1…9, ⌥Tab switcher, ⌥⌘1…9 from any app, drag to reorder, slide animation |
| **Web services** | Catalog of popular services, any address, one shared sign-in, notifications, downloads, sleeping when idle |
| **Mac apps** | Any installed app placed in Unipane's middle, following the window as you move it |
| **Picture in Picture** | Leave a playing video and it keeps playing in a floating window |
| **Music bar** | Spotify and Apple Music, app or web player: play, skip, seek, volume, shuffle, like |
| **Today panel** | Tasks with timed reminders, a note and a file shelf, opened with ⌥N from anywhere |
| **Focus** | Pomodoro timer that holds notifications until the break |
| **iPhone Mirroring** | Your iPhone in a slot next to your apps, with ⌥I |
| **Live TV** | Live channels, movies and series from an Xtream Codes account you already have |
| **Links** | Make Unipane the default browser and links to your services open in them |
| **Desktop pet** | Five pets that walk, climb windows, eat your finished tasks, make sounds and take Turkish voice commands (⌥V) |
| **Around the Mac** | Menu bar panel, clock, keep-awake, fill-the-screen, themes |

**[Read the full guide →](docs/GUIDE.md)**

<p>
  <img src="docs/images/theme-focus.png" alt="Catppuccin theme with a focus session running" width="49%">
  <img src="docs/images/pip.png" alt="A video continuing in Picture in Picture" width="49%">
</p>

## Privacy

Unipane has no account, no server and no analytics. Everything stays on your Mac: your app list and Today panel in `~/Library/Application Support/Hub`, settings in its preferences, website sign-ins in WebKit's own store, the TV password in the macOS keychain. It talks only to the sites and apps you add. Voice commands are recognized on your Mac; asking the pet about the weather sends only the city name to Open-Meteo.

## Build from source

Command Line Tools are enough (`xcode-select --install`); no Xcode project.

```bash
./scripts/build-app.sh
open /Applications/Unipane.app
```

If your keychain holds an **Apple Development** certificate (a free Apple ID works: Xcode → Settings → Accounts → Manage Certificates), local builds are signed with it so permissions survive rebuilds. Otherwise they are signed ad-hoc.

`scripts/release.sh <version>` makes a universal release zip and the Homebrew cask for it.

## License

[MIT](LICENSE)

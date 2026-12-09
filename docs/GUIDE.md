# Unipane guide

Everything Unipane does, and how to use it.

- [The idea](#the-idea)
- [Getting started](#getting-started)
- [The window](#the-window)
- [Web services](#web-services)
- [Mac apps](#mac-apps)
- [Switching](#switching)
- [Picture in Picture](#picture-in-picture)
- [Music bar](#music-bar)
- [Today panel](#today-panel)
- [Focus](#focus)
- [Notifications and badges](#notifications-and-badges)
- [Downloads and the shelf](#downloads-and-the-shelf)
- [Links: Unipane as your browser](#links-unipane-as-your-browser)
- [iPhone Mirroring](#iphone-mirroring)
- [Live TV](#live-tv)
- [Keep awake](#keep-awake)
- [Menu bar and clock](#menu-bar-and-clock)
- [Themes and appearance](#themes-and-appearance)
- [Desktop pet](#desktop-pet)
- [Keyboard shortcuts](#keyboard-shortcuts)
- [Settings at a glance](#settings-at-a-glance)
- [Your data](#your-data)
- [Known limits](#known-limits)

## The idea

A workday runs on a few apps: mail, chat, a ticket tracker, a calendar, maybe an AI assistant. Unipane keeps exactly those in one window, so moving between them is one click or one key. Two rules shape it:

- **Few apps, fast switching.** Add the four to six apps you really use. A sidebar of thirty is just another Dock.
- **What runs in the background is a surface, not an app.** Music does not need a full screen; it gets a bar. A video you leave keeps playing in Picture in Picture. Your plan for the day is a side panel, not another app to switch to.

## Getting started

1. Install with Homebrew:
   ```bash
   brew install --cask busune-studio/tap/unipane
   ```
2. Open Unipane and click **+** at the bottom of the sidebar to add your first apps.
3. If you add a Mac app, Unipane asks for **Accessibility** access. Turn Unipane on in **System Settings → Privacy & Security → Accessibility** (*Device Control and Data Access* on newer macOS). Web services need no permission.
4. If you use the music bar, approve macOS's prompt to let Unipane control Spotify or Music.

No licence key, account or sign-up is needed.

Unipane from Homebrew is signed ad-hoc rather than with an Apple Developer ID, so macOS treats each update as a slightly different app. After an update it may ask once more for Accessibility access, and once for keychain access to "Unipane WebCrypto Master Key" (a key WebKit creates itself, as Safari does, for sites that store encrypted data). Allow both; choose **Always Allow** for the keychain.

Update with `brew upgrade --cask unipane`. Remove with `brew uninstall --cask unipane`; add `--zap` to delete your settings and website data too.

## The window

![The main window](images/main.png)

- **Sidebar** (left): your apps in order, with unread badges. At the bottom: TV, iPhone, Today, Settings and **+**.
- **Top bar**: back, forward and reload for web services, the page title and address, buttons for Picture in Picture and opening the page in your browser, and the clock.
- **Content**: the selected web service, or the space where a Mac app's window sits.
- **Bottom bar**: the focus timer, the keep-awake cup, downloads in progress and the music bar.
- **Today panel** (right, ⌥N): your tasks, shelf and note.

The green window button and ⌃⌘F fill the screen on the current desktop instead of using macOS full screen, so Mac apps can still sit inside Unipane.

## Web services

![Adding an app](images/add.png)

Click **+** and pick from the catalog (video, music, communication, productivity, AI and more), or switch to **Custom address** and enter any URL with a name.

- **One sign-in for everything.** All web services share one session, so signing in to Google once signs in Gmail, Calendar, Drive and YouTube.
- **Behaves like Safari.** Unipane identifies itself as Safari, so sites that refuse embedded browsers (Google sign-in among them) work. Netflix and other protected video play with FairPlay.
- **Sleeping.** Services you have not used for a while are put to sleep to save memory, and wake up when you open them. A page playing music or in Picture in Picture never sleeps. Right-click a service and choose **Keep always on** for ones that must stay live, such as chat; they load when Unipane starts.
- **Right-click a service** to turn **Keep always on** or its **Notifications** on and off, **Reload icon**, **Clear website data…** (signs out of that site and clears its storage, useful when a site misbehaves), move it up or down, add a **Separator below** it, or **Remove** it.
- **Developer tools.** Right-click a page → **Inspect Element** opens the Web Inspector.
- **Dark mode.** Pages follow the light or dark look of your Unipane theme.

Passkeys are not available inside embedded WebKit; choose "Try another way" and sign in with a password.

## Mac apps

![A Mac app placed inside Unipane](images/mac-app.png)

Click **+ → Mac apps** to pick any installed app, or **Other…** to choose one from disk.

macOS does not let one app embed another's window, so Unipane does the next best thing: it opens the app and places its main window exactly over Unipane's content area. Switch to another app and the window hides; come back and it returns. Move or resize Unipane and the window follows, even while you drag. Badges from the app's Dock icon appear in the sidebar too.

This needs Accessibility access (see [Getting started](#getting-started)). If the permission is missing, the content area shows a **Grant access** button.

## Switching

- **Click** a service in the sidebar.
- **⌘1…9** while Unipane is in front.
- **⌥⌘1…9** from any app, even when Unipane is in the background.
- **⌥Tab** works like ⌘Tab, for Unipane's apps: hold ⌥, tap Tab (⇧Tab goes back), release to switch. ⌥Esc cancels.
- **Reorder** by pressing and holding an icon, then dragging it up or down. The ⌘ numbers follow the new order.
- **Group** apps with separators: right-click an icon and turn on **Separator below**. The line moves with that icon; right-click the line to remove it.

When you switch, the new app slides in from the direction of its place in the sidebar. You can turn this off under **Settings → Appearance**; with Reduce Motion on, pages simply fade in.

## Picture in Picture

![A video in Picture in Picture while another service is open](images/pip.png)

Start a video in a web service (YouTube, Netflix and others) and switch to another app: the video moves to a floating Picture in Picture window and keeps playing. Press ⌃⌘P or the PiP button in the top bar to do it by hand. Videos hidden inside a page's shadow DOM, as on Netflix, are found too.

Turn automatic PiP off under **Settings → Web Services**.

## Music bar

The bottom bar shows what is playing and controls it, from:

- the **Spotify** and **Apple Music** apps (Unipane only talks to them while they are open; it never launches them), and
- the **Spotify** and **Apple Music** web players inside Unipane.

You get the cover, title and artist, play/pause, previous and next, a seek bar, volume, and shuffle, repeat and like buttons when the player supports them. The bar takes a soft glow from the cover's colours. Video sites do not appear here; they use Picture in Picture.

Choose the music source or hide the bar under **Settings → Music**.

## Today panel

![Today and Focus settings](images/settings-today.png)

Press **⌥N** from anywhere, or the checklist button in the sidebar, to open Today on the right. The content area narrows to make room, and Mac app windows shrink with it.

- **Tasks.** Type and press Return. Click the circle to finish one; finished tasks drop off when the day ends. Unfinished tasks carry over to the next day, marked with the day they came from.
- **Timed reminders.** Put a time at the start or end of a task, as in *14:00 Report* or *Report 14.30*, and it becomes a reminder for today. The time shows as a tag and turns red once it passes. The notification offers **Mark as done** and **Remind me in 10 minutes**.
- **Morning greeting.** The first time you use Unipane each day, the panel opens with a greeting so you can plan. Turn it off in **Settings → Today & Focus**.
- **Shelf.** Drop files here to keep them at hand. Files stay where they are; the shelf only remembers them. Images dragged from a web page are saved. Drag items back out to a web service or the Finder.
- **Note.** A free text area for the day.
- **Start a focus** from a task; its title shows in the focus timer.

⌥N opens the panel from any app and, when Unipane or the app in its middle is in front, closes it. Esc and × close it too. Typing in the panel never pulls Unipane in front of the Mac app you are working in.

## Focus

![Focus timer running in the bottom bar](images/theme-focus.png)

The focus timer sits at the left of the bottom bar. Press **Focus** to start a session (25 minutes by default), then a short break (5 minutes), and after every fourth session a long break three times as long. Pause, skip or stop from the bar or the menu bar.

While you focus, Unipane holds the web notifications from its services and hides badges, then delivers one summary when the break starts. Mac apps' own notifications are outside Unipane's reach; use macOS Focus for those. The number of sessions finished today is kept.

Lengths and the notification hold are under **Settings → Today & Focus**.

## Notifications and badges

Embedded WebKit cannot show web notifications by itself, so Unipane bridges them: when Gmail, WhatsApp, Slack or any service sends a notification, it appears as a normal macOS notification with the service's icon. Click it and Unipane brings that service forward and opens the right conversation.

- A notification is not shown while that service is already in front.
- Mute one service from its right-click menu, or all of them in **Settings → Notifications**.
- **Badges.** A number at the start of a page's title, as in *(3) WhatsApp*, becomes a badge on the sidebar icon. Mac apps show their Dock badge.
- A service only notifies while it is loaded; mark the ones that matter as **Keep always on** so they never sleep. Notifications a site sends while it is closed (from its service worker) cannot be caught.

## Downloads and the shelf

Downloads from web services go to `~/Downloads` (a number is added if the name is taken). Progress shows in the bottom bar, a notification arrives when the file is ready, and the file is added to the Today panel's shelf.

## Links: Unipane as your browser

Under **Settings → Web Services → Links**, click **Make Unipane the default browser**. From then on:

- a link to one of your services opens **in that service**, wherever you click it: Teams, Outlook, Slack, or another page in Unipane. A Jira link opens in your Jira, a Google Docs link does not open in Gmail;
- every other link goes to the browser you choose there (Chrome by default).

**Undo** restores your previous browser.

## iPhone Mirroring

Press **⌥I** or the phone button in the sidebar to bring macOS's iPhone Mirroring into a slot on the right of Unipane, next to your apps. The phone stays visible even when Unipane is in front, and scrolling or clicking on it works straight away. Close it with the same key; the content area returns to full width.

Requires a Mac and iPhone that support iPhone Mirroring, and Accessibility access for Unipane.

## Live TV

![TV settings](images/settings-tv.png)

If you already have an IPTV subscription that uses an **Xtream Codes** login, enter its server, username and password under **Settings → TV**. The password is stored in the macOS keychain.

Press **⌥T** or the TV button to open it over the content area:

- **Live**: channels by category, with stream statistics so you can tell whether a stall is your connection or the provider. A stalled stream restarts by itself.
- **Movies** and **Series**: poster grids; series show seasons and episodes. Playback resumes where you left off.
- Leaving TV while something plays continues it in Picture in Picture.

Files macOS cannot play (MKV, AVI) are marked and handed to VLC or IINA if one is installed.

Unipane is only a player. It ships with no channels or content, and what you watch through your provider is your responsibility.

## Keep awake

The cup in the bottom bar keeps the display and the Mac awake while it is on. Right-click it for 30 minutes, 1 hour, 2 hours or indefinitely. **Settings → Keep Awake** can turn it on whenever Unipane is open, like Caffeine. Closing the lid still puts the Mac to sleep.

## Menu bar and clock

- **Menu bar panel.** Unipane's icon in the menu bar opens a small panel from any app: the date and your next reminder, focus controls, what is playing, your first tasks (click to finish), buttons for Today, Awake, iPhone and TV, and your apps. During focus the icon shows the time left.
- **Clock.** A digital clock in the top bar or the sidebar, with an optional date and seconds, 12- or 24-hour, and your next timed task. Click it to open Today.

Both are under **Settings → Appearance**.

## Themes and appearance

![Appearance settings](images/settings-appearance.png)

Themes colour Unipane's own frame: the sidebar, bars and panels. Web pages and Mac apps keep their own look, and web pages follow the theme's light or dark mode.

- **Themes:** System (macOS's translucent sidebar), Dim, Midnight, Catppuccin, Nordic, Mist, Sand, and Custom with your own base and accent colours.
- **Accent colour**, or the theme's own.
- **Sidebar icons:** Color, Monochrome (coloured on hover and when selected) or Tinted.
- Light, dark or system appearance, when the theme leaves it open.
- The menu bar icon, the clock, opening at login and the slide animation can each be turned off.

## Desktop pet

![The five pets](images/pets.png)

A small companion lives on your desktop: Cat, Dog, Panda, Chick or Hayko. It walks along the bottom of the screen, climbs onto windows and jumps down, and falls if the window under it moves or closes. While standing it breathes, and now and then it waves, yawns, thinks or shrugs. It never takes focus, and clicks on it never bring Unipane forward.

### Talking to the pet

Press **⌥V**, or right-click the pet and choose **Talk to me**, and speak in Turkish. The pet perks up and listens, shows what it hears, thinks for a moment, then does it and answers in its bubble. Stop talking for a second, or click the pet, to finish.

| Say | It does |
|---|---|
| "Teams'e geç", "YouTube'u aç" | Switches to that app in the sidebar |
| "25 dakika odak başlat", "yarım saat odaklanmam lazım", "odağı durdur" | Starts or stops a focus session |
| "Yarın 10'da rapor görevini ekle", "akşam 6'da annemi ara diye hatırlat" | Adds a task, with its time, to Today |
| "Bugün neler var?" | Reads your open tasks |
| "Müzik çal", "şarkıyı geç", "önceki şarkı", "müziği durdur" | Controls the player that is open |
| "Mac bir saat uyumasın", "uyanık tutmayı kapat" | Keep-awake |
| "Hava nasıl?", "yarın Ankara'da yağmur var mı?" | Weather for today or tomorrow |
| "Bugün panelini aç", "TV aç" | Opens Today or TV |

Anything else is small talk: ask it a question, a word's meaning, a sum or a joke. Small talk needs macOS 26 with Apple Intelligence turned on (the Mac's language and Siri's language must match); the commands above work without it. The pet can't look things up on the internet, so it can't tell you live scores or news.

Speech is turned into text on your Mac, and answers come from Apple's on-device model; no account or key is needed. Only weather questions go out: the city name, to Open-Meteo. The first time, macOS asks for the microphone and speech recognition.

### Sounds

Each pet has its own short sound. It plays when the pet starts listening, when it gets hungry, when it's fed, and once in a while on its own (at most every 20 minutes, never at night). Turn sounds off under Settings → Pet.

It also follows your day:

- finishing tasks and focus sessions **feeds** it; it gets hungry over the hours and says so;
- during focus it sits down with a laptop;
- it dances when a new song starts;
- it looks up when a notification arrives;
- it naps when you step away.

Click it for a summary of your day, drag it anywhere, or right-click to give a treat, take a nap, change figure or hide it for an hour.

![Pet settings](images/settings-pet.png)

Under **Settings → Pet**: name, figure, size, how lively it is, whether it climbs windows, works during focus, naps, talks, makes sounds, and listens to voice commands.

## Keyboard shortcuts

![Shortcut settings](images/settings-shortcuts.png)

| Keys | Where | Does |
|---|---|---|
| ⌥Tab | anywhere | Switch between Unipane's apps (hold ⌥, tap Tab or ⇧Tab, release) |
| ⌥⌘1…9 | anywhere | Jump to an app by its place in the sidebar |
| ⌥N | anywhere | Today panel |
| ⌥I | anywhere | iPhone Mirroring |
| ⌥T | anywhere | TV |
| ⌥V | anywhere | Talk to the pet (voice command) |
| ⌘1…9 | Unipane in front | Jump to an app |
| ⌃⌘F | Unipane in front | Fill the screen |
| ⌃⌘P | Unipane in front | Picture in Picture |
| ⌘, | Unipane in front | Settings |

The system-wide shortcuts need no extra permission and can be turned off in **Settings → Shortcuts**.

## Settings at a glance

| Section | What you set |
|---|---|
| Appearance | Theme, accent, icon style, appearance, menu bar icon, clock, open at login, slide animation |
| Shortcuts | Whether shortcuts work from other apps |
| Today & Focus | Morning greeting, focus and break length, holding notifications |
| Notifications | Web notifications on or off |
| Web Services | When unused services sleep, automatic Picture in Picture, links and default browser |
| Mac Apps | Accessibility status, margin around placed windows |
| Keep Awake | Stay awake whenever Unipane is open |
| Apps | Order (sets ⌘1…9), keep always on, remove |
| Music | Source and the music bar |
| TV | Xtream Codes login |
| Pet | Figure, name, size, behaviour, sounds, voice commands |

## Your data

Unipane has no account, no server and no analytics. It only connects to the sites you add and, for TV, your provider.

| What | Where |
|---|---|
| App list, icons, Today tasks, note, shelf | `~/Library/Application Support/Hub/` |
| Settings | `~/Library/Preferences/studio.busune.hub.plist` |
| Website sign-ins, cookies, storage | WebKit's store for `studio.busune.hub` in `~/Library` |
| TV password | macOS keychain |

(The data folder and identifier keep the project's original "Hub" name, so earlier installs carry over.)

`brew uninstall --zap --cask unipane` removes all of it.

## Known limits

- For apps with several windows, only the main window is placed.
- macOS full screen is replaced by filling the screen on the same desktop, because full screen moves Unipane to its own Space where Mac app windows cannot follow. A placed window cannot move between desktops.
- Passkeys are not available in embedded WebKit.
- Notifications that a site's service worker sends while the page is closed are not caught.
- Picture in Picture starts automatically when you switch inside Unipane, not when you leave Unipane with ⌘Tab.
- Live TV plays HLS and what AVPlayer supports; providers that only offer raw MPEG-TS need VLC or IINA.

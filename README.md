<div align="center">

<img src="assets/readme/hero.png" alt="Overture: the popover and main window showing every dev server, workspace and port on a Mac" width="100%">

<br>

**Your entire development environment, one click away.**

A native macOS menu bar app that shows every dev server, port, workspace, container and
Homebrew service on your Mac, which project each one belongs to, and what it is costing you,
with one click to open, start or stop it.

![macOS](https://img.shields.io/badge/macOS-14%2B-000?logo=apple&logoColor=white)
![Swift](https://img.shields.io/badge/Swift-6-f05138?logo=swift&logoColor=white)
![SwiftUI](https://img.shields.io/badge/SwiftUI-native-0a84ff)
![License](https://img.shields.io/badge/license-MIT-3ddc84)
![Tests](https://img.shields.io/badge/tests-341-3ddc84)
![Dependencies](https://img.shields.io/badge/dependencies-0-b06cff)

**[Download the latest release](https://github.com/dylan-ernst/Overture/releases/latest)** · macOS 14 or later · Apple Silicon and Intel

</div>

---

## The problem

You have a Next.js app on 3000, its API on 4000, a Vite design system on 5173, a Django
service someone asked you to look at, Postgres and Redis from Homebrew, and two Compose
projects in Docker. Half of them were started in terminal tabs you have since closed.
Then `npm run dev` says:

```
Error: listen EADDRINUSE: address already in use :::3000
```

So you run `lsof -i :3000`, read a pid, wonder whose it is, and `kill` it. Then you open
Activity Monitor to find out why the fans are on, and Docker Desktop to see what is still
running there.

Overture puts all of that in the menu bar, named after the projects you actually work on.

## The popover

<img src="assets/readme/popover.png" alt="The Overture popover" width="340" align="right">

Click the menu bar icon and everything listening on your Mac is there, grouped by
workspace and project instead of by pid.

- **Named after the project**, not the binary. A row says *Storefront*, not `node`. The
  project comes from the process's working directory, climbed to the nearest
  `package.json`, `.git`, `manage.py` and friends.
- **Open, copy, reveal or stop** any service from its row.
- **Start a workspace's services** right from the list.
- **This Mac's CPU and memory**, as two bars in the style of the storage bar in System
  Settings. Hover a segment to see what it is.
- **Search** across projects, services and ports, with Running and Stopped filters.
- **Port conflicts** turn the menu bar icon into a warning.

<br clear="right">

## Workspaces

<img src="assets/readme/window-workspaces.png" alt="Workspaces screen" width="100%">

A workspace is a project and the services that make it up. Give each service a command, a
port, environment variables and what it starts after, then start the whole thing with one
click.

- **Dependency order, with cycle detection.** The API waits for the database's port; the web
  app waits for the API. A loop is refused in the editor, naming it: *Database → API → Database*.
- **Health checks.** A local URL or the service's port, checked every five seconds. A
  dependency with a health URL only counts as ready once it answers.
- **Secrets stay in the Keychain.** The database holds variable names only; values never touch
  disk in plain text and are never read back into the editor.
- **Every service runs in its own process group**, so Stop reaches everything it started,
  `npm run dev` and the node server it spawned included, and nothing else.
- **Filled in for you.** A new workspace is named after its folder, and its first service is
  read from `package.json` scripts (with the right package manager) or `manage.py`.

## CPU & Memory

<img src="assets/readme/window-resources.png" alt="CPU and Memory screen" width="100%">

The popover's bars, opened up. Every process on the Mac, tagged with the part of the bar it
fills: **Your projects** or **Other processes**.

CPU is shown as a share of the whole Mac rather than of one core, so the rows add up to the
bar. Sort by CPU or memory, filter, search, or right-click to copy a command line or reveal
the binary in Finder.

Memory is split the way Activity Monitor splits it (app, wired, compressed, cached, free),
read straight from the Mach host statistics: no `top`, no root, and no extra process.

## Docker, Compose and Homebrew

<img src="assets/readme/window-docker.png" alt="Docker screen" width="100%">

- **Containers** running and stopped, with image, status, published ports, live CPU and
  memory, and logs. Start, stop and restart each one.
- **Compose projects** grouped from the labels Compose leaves on its containers, so no
  Compose file is parsed. Up, down, and per service control.
- **Homebrew services** from both `/opt/homebrew` and `/usr/local`, side by side, with start,
  stop, restart, pid, ports and log. A service started with `sudo` is shown with its
  controls off, because Overture never uses root.

## Logs and notifications

<img src="assets/readme/window-logs.png" alt="Logs screen" width="100%">

Everything Overture does or notices, tagged by service, port or workspace: what started,
what stopped listening, what crashed and the last line it printed. Filter, search, pause and
export to a plain `.log`.

The things worth interrupting you for also arrive as **macOS notifications**:

| Notification | When |
| --- | --- |
| Service crashed | A service Overture started exits with an error or a signal |
| Health check failed | A service that was answering stops answering |
| Port conflict | Two processes claim a port, and one of them is yours |
| Workspace started | Every service in a workspace is up |
| Memory is running low | The kernel reports memory pressure |

Each has its own switch in Settings. The same alert is shown at most once a minute, so a
service crashing in a loop is one banner, not sixty.

---

## Why the list is short

Run `lsof -iTCP -sTCP:LISTEN` on a normal Mac and you get forty rows: Control Center on 5000
and 7000, OneDrive, Spotify, VS Code helpers, `rapportd`. None of them are yours to manage.

Overture shows **your work**: recognized frameworks, anything running from inside one of your
projects, and anything in your own toolchain (`/opt/homebrew`, `.nvm`, `.cargo`,
`node_modules`). macOS daemons, menu bar agents and GUI apps holding a port are hidden.

It never hides silently. The count of what was held back is always shown, with a one click
reveal, and a conflict is still reported when Control Center sits on port 5000 in front of
your Flask server.

## Safety

Stopping processes is destructive, so the guards are the most tested part of the code.

- **Never root.** Every feature works with ordinary user privileges or it does not ship.
- **A guard stands in front of every signal.** It refuses pid 1, Overture itself, other
  users' processes, protected daemons, and anything under `/System`, `/usr/libexec`,
  `/usr/sbin` or `/Library/Apple`.
- **SIGTERM first**, a three second grace, then SIGKILL only if you allowed it.
- **Honest stops.** After a stop the port is checked again, so a service that launchd puts
  straight back is reported as restarted, not as stopped.
- **No shell interpolation.** Every command is an absolute path and an argument array. The one
  exception is the command you type for a workspace service, run as `zsh -l -i -c`, exactly
  as Terminal would run it.
- **Only what it started.** Stopping a workspace signals only process groups Overture launched
  and is still tracking.

## Local and private

No account, no backend, no telemetry, no network call. Health checks only accept
`localhost`, `127.x` and `::1` URLs, checked when you save and again before every request.
Nothing leaves your Mac.

## Install

1. Download `Overture-<version>.dmg` from the [latest release](https://github.com/dylan-ernst/Overture/releases/latest).
2. Open it and drag **Overture** into **Applications**.
3. Open it once from Applications. Overture is not notarized by Apple yet, so macOS stops the
   first launch:
   - **macOS 15 and later:** open **System Settings > Privacy & Security**, scroll down and click
     **Open Anyway**.
   - **macOS 14:** right-click Overture, choose **Open**, then **Open** again.
   - Or, from Terminal: `xattr -dr com.apple.quarantine /Applications/Overture.app`

That warning is about the missing Apple notarization, not about what Overture does. It is
open source, so you can read every line or build it yourself.

Overture lives in the menu bar, with no Dock icon. To have it there every time, turn on
**Settings > Startup > Open Overture at login**.

## Build from source

```sh
make run      # build and launch
make test     # unit tests, plus live tests against lsof, ps and kill
make build    # build only
make dmg      # a universal Release build, packaged as build/Overture-<version>.dmg
```

Or open `Overture.xcodeproj` in Xcode and press Run. Requires macOS 14 or later and Xcode 16.

`make screenshots` re-renders the images in this README from the real views, fed a made-up
machine, so they never show the Mac that rendered them.

## Architecture

```
Overture/
  App/            app delegate, composition root, settings, activity log, launch at login
  Models/         plain values: ports, processes, services, workspaces, usage
  Services/       the only code that talks to the system: lsof, ps, kill, docker,
                  brew, Mach host statistics, the Keychain, notifications
  ViewModels/     scan loop, service runner, workspace lifecycle, health, usage
  Views/          SwiftUI, with AppKit for the status item and popover
  DesignSystem/   every spacing, radius, colour and type size in one file
OvertureTests/    parsers, detection, safety, persistence, and live system tests
```

MVVM over protocol based system integrations, chosen in one composition root, so every
layer can be driven by a fake in tests. One scan loop owns one snapshot of the machine, so
the popover and the window can never disagree. Hand written Xcode project, no third party
dependencies.

The full roadmap, data models and design decisions are in [PLAN.md](PLAN.md).

## License

[MIT](LICENSE) © Dylan Ernst

<div align="center">
<br>
<sub>One click to open. One click to stop. No more <code>lsof -i :3000</code>.</sub>
</div>

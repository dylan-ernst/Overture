# Overture Plan

> Your entire development environment, one click away.

A native macOS menu bar control center for local development. This file is the roadmap:
architecture, data models, system integrations, and what each phase ships. Phase 1 is built;
everything below it is the plan, not a promise about today.

## Status

| Phase | Theme | State |
|---|---|---|
| 1 | Foundation: architecture, menu bar, window, ports, processes, framework detection | Built |
| 2 | Workspaces, persistence, service lifecycle | Built |
| 3 | Docker, Compose, Homebrew services, resource monitoring, health checks | Built |
| 4 | Notifications, shortcuts, import and export, tests, packaging, release | In progress |

## Principles

1. **Local and offline.** No backend, no account, no telemetry, no required API. Nothing leaves the machine.
2. **Never root.** Every integration works with ordinary user privileges or it does not ship.
3. **Real data only.** No placeholder rows in a production feature. A section that is not built says so.
4. **Never fail silently.** Anything that gives up says so where the user is looking.
5. **Cheap at rest.** One scan is two short lived child processes. Idle cost stays near zero.
6. **Premium native feel.** System materials, SF Symbols, one motion curve, one spacing scale, light and dark.

## Architecture

MVVM with protocol based system integrations, so every layer can be driven by a fake in tests.

```
View (SwiftUI)
  -> ViewModel (@MainActor @Observable, pure presentation state)
    -> Service protocol (PortScanning, ProcessInspecting, ProcessControlling, FrameworkDetecting)
      -> Concrete integration (lsof, ps, kill, docker, brew)
        -> CommandRunner (one place that starts a child process)
```

- **One snapshot.** `ScanCoordinator` owns the refresh loop and the single `SystemSnapshot` every screen reads, so the dropdown and the window can never disagree.
- **No shell anywhere, with one stated exception.** `Command` takes an absolute executable path and an argument array. Nothing is interpolated into a shell string. The exception is a workspace service's own command (phase 2), which runs as `/bin/zsh -l -i -c <command>` so it gets the `PATH` nvm and Homebrew set up. That text is typed by the user, exactly as in Terminal, and is never built from scanned data.
- **Composition root.** `AppEnvironment.live()` is the only place concrete integrations are chosen.
- **Main thread stays free.** Scanning happens in an actor, views only read the published snapshot.

### Directory structure

```
Overture/
  App/            OvertureApp, AppDelegate, AppEnvironment, AppSettings, ActivityLog, AppActivationController
  Models/         ListeningPort, SystemProcess, DevService, DetectedFramework, PortConflict,
                  SystemSnapshot, Workspace, WorkspaceService, ResourceUsage, HealthCheck
  Services/
    Shell/        Command, CommandRunning, SystemCommandRunner
    Launching/    ServiceLaunching, LaunchSpec, LaunchedProcess, SpawnServiceLauncher
    Ports/        PortScanning, LsofPortScanner, LsofFieldParser
    Processes/    ProcessInspecting, PSProcessInspector, PSOutputParser,
                  ProcessControlling, SignalProcessController, CriticalProcessGuard
    Detection/    FrameworkDetecting, FrameworkDetector, FrameworkSignature
    Health/       HealthProbing, HealthProber
    SystemScanner (joins ports, processes and detection into one snapshot)
  ViewModels/     ScanCoordinator, ServiceActions, ServiceFilter, ServiceRunner, WorkspaceStore,
                  WorkspaceLifecycle, HealthMonitor, Ports/MenuBar models
  DesignSystem/   Theme, Formatters, Components/
  Views/
    MenuBar/      StatusItemController, MenuBarContentView
    Main/         MainWindowView, MainSection, Overview, Ports, Settings, PlannedSection
    Shared/       ServiceRow, TerminationConfirmation
OvertureTests/     parsing, detection, safety, scanner, persistence, live system integration
```

### Data models

| Model | Purpose | Storage |
|---|---|---|
| `ListeningPort` | One listening socket as the scanner found it | In memory |
| `SystemProcess` | pid, ppid, user, CPU, memory, uptime, executable, command line | In memory |
| `DevService` | A port joined to its process and detected framework. The unit the interface shows | In memory |
| `PortConflict` | One port number held by more than one process | In memory |
| `SystemSnapshot` | One complete reading of the machine | In memory |
| `Workspace` | Project name, directory, icon, tone, services | SwiftData |
| `WorkspaceService` | Stable id, command, working directory, env keys, expected port, startup order, dependencies by id, health check | SwiftData |

Secret environment values never go in SwiftData. The database holds the variable names, the
Keychain holds the values.

### System integrations

| Integration | Mechanism | Privileges | Fallback |
|---|---|---|---|
| Port discovery | `lsof -nP -w +c 0 -iTCP -sTCP:LISTEN -F pcPn` | None | Partial output is kept, since lsof exits non zero when it cannot read another user's process |
| Process info | Two `ps -axww` passes per scan, one ending in `comm` and one in `args`, merged by pid | None | A port with no matching process still shows the name lsof reported |
| Executable path | `proc_pidpath`, only for the rows `ps` reported by bare name | None | Falls back to what `ps` printed |
| Project lookup | `lsof -a -w -p <listener pids> -d cwd -F pfn`, one call per scan, then a bounded climb to the nearest project marker | None | The row keeps its framework or process name and shows no path |
| Termination | `kill(2)`, SIGTERM then optional SIGKILL | None | Guard refuses system processes and other users' processes before any signal |
| Framework detection | Signature table over executable name, command line and default port | None | Shows the real process name when uncertain |
| Docker (phase 3) | `docker` CLI, detected at the usual install paths | None | Section states Docker is not installed or not running |
| Health checks | `URLSession` GET to a loopback URL, or an `NWConnection` to `localhost:<port>` | None | An unhealthy status with the reason, never a thrown error |
| Homebrew | `brew services`, both `/opt/homebrew` and `/usr/local` | None | Section states Homebrew was not found, or which install did not answer |

### Design system

One file of tokens, `DesignSystem/Theme.swift`, drives spacing, radii, type and motion.
`AccentTone` keeps semantic color out of the models. Components: `StatusDot`,
`ServiceIconTile`, `MetricLabel`, `SearchField`, `EmptyStateView`, `Card`, `StatTile`,
`ServiceRow`, `RowIconButton`.

## Phase 1: Foundation (built)

- [x] Hand written Xcode project, no project generator and no third party dependency
- [x] MVVM layering with protocol based integrations and a single composition root
- [x] Menu bar app with no Dock icon, becoming a regular app while the window is open
- [x] Compact dropdown: search, running services, per row actions, refresh, quit
- [x] Main window with sidebar: Overview, Workspaces, Ports, Processes, Docker, Homebrew, Logs, Settings
- [x] Port discovery, deduplicated so IPv4 and IPv6 on one port are one row
- [x] Process inspection with CPU, memory, uptime, pid, command line
- [x] Framework detection for 15 frameworks and datastores, with an honest fallback
- [x] Project identification: each service is named after the project folder it was started from, with the path on the row, resolved from the process working directory and a bounded climb to the nearest project marker
- [x] Relevance filter: macOS daemons, menu bar agents and GUI apps such as OneDrive and Control Center are hidden, the user's own toolchain and recognized frameworks always show, and the count of what was hidden is stated with a one click reveal
- [x] Port conflict detection, reported only when it involves something the user can see
- [x] Terminate with confirmation, SIGTERM first, guard against system processes
- [x] Honest stop reporting: the port is re-checked afterwards, so a service a supervisor puts straight back is reported as restarted rather than stopped, and a likely managed service is flagged in the confirmation first
- [x] Open localhost in the browser, copy URL, copy process details, reveal in Finder
- [x] Overview: four totals, port conflicts, the services worth the space ranked by project
      then framework, recent activity, the count of what the filter held back, and an honest
      state both before the first scan and after one that failed
- [x] Settings: a refresh interval that takes effect straight away, what Overture shows with
      the live hidden count beside it, stop behaviour, browser scheme, menu bar count,
      appearance, version, and reset to defaults
- [x] Activity log of what Overture did and noticed this session
- [x] SwiftData container and the workspace schema, proven by a round trip through a real store
- [x] Unit tests for parsers, detection, safety and the join, plus live tests against real lsof, ps and kill

## Phase 2: Workspaces

The differentiating feature. A workspace is a project and the services that make it up.

### Decisions

- **Commands run through the login shell, interactive.** See the exception under Architecture.
  Splitting into an argument array was rejected: `cd x && npm run dev`, pipes and `.zshrc`
  aliases would all break. `-l` alone was the first plan, but it reads `.zprofile` and not
  `.zshrc`, which is where nvm installs itself: measured, it ran the system node (v20.11.1)
  instead of the nvm one Terminal uses (v20.19.0). `-l -i` reads both, as a Terminal tab
  and VS Code's environment lookup do. With no terminal attached, zsh turns job control
  off, so a `&` inside a command stays in the service's process group.
- **Every service leads its own process group.** `posix_spawn` with `POSIX_SPAWN_SETPGROUP`
  (which `Foundation.Process` cannot do), signals reset to their defaults, every inherited
  descriptor closed, stdin from `/dev/null`. Stop is SIGTERM to the group, then SIGKILL
  after three seconds when force quitting is on. Only a group the runner launched and still
  tracks is ever signalled, and Overture's own group, 0 and 1 are refused outright.
- **A service runs until its group is empty, not until the shell exits.** A shell that
  exits leaving a backgrounded process behind still has a live group, and that process is
  still Overture's to stop.
- **Quitting with services running asks**, with "Stop them" as the default. Leaving them
  running is not offered, since Overture would lose track of what it owns.
- **Ready, for a dependency, means its expected port is listening**, with a timeout. A
  service with no expected port is ready once it has launched. Phase 3 added the health URL:
  a service that has one is ready only once it answers, even when its port was already held.
- **A failure skips what needs it and leaves the rest alone.** When a service fails to start,
  exits, or does not open its port within 60 seconds, everything that depends on it is
  marked "Not started" with the reason, services that do not depend on it carry on, and
  nothing already running is rolled back. A timed out service is left running, since it may
  only be slow. Services that do not depend on each other start at the same time.
- **A port already listening satisfies a dependency.** A Homebrew database that is already
  up counts as ready rather than failing as "port in use". The service the user clicked
  still goes through the normal checks, so a port someone else holds is reported.
- **Readiness reads a fresh `lsof`, not the last scan**, which can be seconds behind a
  dependency that has just opened its port. The order logic is a plain value
  (`ServiceGraph`), and `WorkspaceLifecycle` runs it on top of `ServiceRunner`, which still
  owns every process.
- **Dependencies point at a service's `serviceID`, not its name**, so a rename cannot break them.
  The `serviceID` is also the Keychain account for that service's secret values.
- **Deleting a workspace deletes its services explicitly.** The SwiftData `.cascade` rule,
  measured on macOS 14 by reopening the store, only nullified the link and left orphans.
- **Secrets are written before the database and undone if its save fails.** The two cannot
  share a transaction, so the order is chosen to leave nothing behind: a failed save puts the
  previous Keychain values back, and secrets a save made unused are removed only after it.
- **Removing a service's secrets loops.** The login keychain deletes one matching item per
  `SecItemDelete`, measured with a service holding two secrets.
- **One folder, one workspace.** A second workspace on the same folder, however the path is
  typed, is refused with the name of the one that has it.

### Checklist

- [x] Workspace list, create, edit, delete, with icon and color. A new workspace is named
      after its folder and starts on a color no other workspace uses, and any project that
      is running but not yet in a workspace is offered with a one click Add
- [x] Service editor: name, command, working directory, environment variables, expected port.
      A workspace's first service is filled in from its `package.json` scripts (with the
      package manager taken from the lockfile) or `manage.py`, and the editor says so
- [x] Secret environment values in the Keychain, names only in SwiftData. A saved secret is
      never read back into the editor; it is kept or replaced. Proven by scanning the
      database files for the value, and by a round trip through the real login keychain
- [x] Launch services Overture owns, tracking pid and process group so stopping a workspace
      never touches an unrelated process. Each service row has Start and Stop and says
      what happened: running and for how long, stopped, or the exit code with the last line
      it printed. A port already taken, a missing folder or a missing Keychain secret stops
      the launch with the reason. Quitting with services running asks, and stops them
- [x] Startup order and dependency graph, with cycle detection. Each service picks what it
      starts after in its editor; a loop is refused there, naming it ("Database → API →
      Database"), and a loop that reaches the database another way refuses to start
- [x] Start, stop and restart a whole workspace, and each service independently. Starting
      one service starts what it needs first; stopping a workspace stops each service after
      everything that needs it
- [x] Remove the Processes screen. The Overview covers the services that matter, and the screen had no Stop or CPU sort. Ports stays. Update the sidebar and the routing

## Phase 3: Integrations

- [x] Detect Docker and whether the daemon is running, with a clear state when it is not.
      The CLI is found at a fixed list of install paths (Docker Desktop, Homebrew, OrbStack,
      Rancher Desktop), never through `PATH`; a stopped daemon offers to open Docker Desktop
- [x] Container list: running and stopped, image, status, mapped ports. Polled only while
      the Docker screen is open
- [x] Start, stop, restart a container, and follow its logs. Following is a bounded
      `docker logs --timestamps --tail 500` every two seconds, both streams merged by time
- [x] Compose projects: up, down, per service control. Projects are grouped from the labels
      Compose leaves on its containers (folder and files included), so nothing parses a
      Compose file; Up runs with the recorded files, Down asks first and keeps volumes, and
      each service keeps its own container controls
- [x] Container CPU and memory, from `docker stats --no-stream`, only while the Docker screen
      is showing, with a 30 reading CPU sparkline per container
- [x] Homebrew services on both install paths, start, stop, restart. Each install's
      `brew services info --all --json` is read side by side, one failing never hides the
      other, and each action goes to the brew of the service's own install. A running
      service shows its pid and the ports the scan sees it holding. A service started with
      sudo is shown but its controls are off, since Overture never uses root. Polled every
      ten seconds, only while the main window is showing
- [x] Per workspace resource roll up. `ps` now reports each process's group, and a service
      leads its own, so a service's CPU and memory are everything in its group: `npm run dev`
      counts the node server it started, not just the idle shell. Each running service row and
      each workspace header shows the sum, refreshed with every scan. A service not yet in a
      scan shows nothing rather than zero
- [x] Health checks: URL or TCP probe, with a per service state. A service's optional health
      URL must be http or https on this machine (`localhost`, `127.x`, `::1`), checked in the
      editor and again before every request, so nothing leaves the machine. Without a URL, a TCP
      connection to its expected port is the check. Running services are checked every five
      seconds, together, with a two second timeout; any answer below 400 is healthy and
      redirects are not followed. Each running row shows Healthy or Unhealthy with the last
      answer on hover, the workspace header counts the unhealthy ones, and only changes are
      logged (it stopped answering after passing, and it answers again). With nothing running,
      a tick reads one counter. A dependency with a URL is ready only once it answers

## Phase 4: Polish and release

- [x] Native notifications: crash, port conflict, workspace started, health check failed, resource threshold.
      The code that records an activity event marks it as an alert (`AlertKind`), so nothing is
      guessed from wording; `AlertNotifier` shows it through `UNUserNotificationCenter`, banners
      included while Overture is in front. Each kind has its own switch in Settings (stored as
      the ones turned off, so a new kind starts on). The permission prompt waits for the first
      real alert; a refusal or a failed delivery is said once on the Logs page. The same alert
      is shown at most once a minute. A port conflict alerts only when it touches something
      visible. The resource threshold is the kernel's memory pressure level
      (`kern.memorystatus_vm_pressure_level`), alerting once per spell of pressure
- [x] Whole-machine CPU and memory bars in the popover, in the style of the storage bar in
      System Settings: one colour in shades, flat, a label on hover. CPU from
      `host_statistics` load ticks (32-bit, wrapping), memory from `host_statistics64` split
      the way Activity Monitor splits it. "Your projects" is drawn out of each bar. Sampled
      every 2s while the popover or the CPU & Memory page is showing, every 30s otherwise
- [x] CPU & Memory page: the same bars with a legend, then every process on the Mac tagged
      with the segment it fills, CPU as a share of the whole Mac so rows add up to the bar,
      sort by CPU or memory, filter, search, copy, reveal. States plainly that kernel CPU time
      and wired, compressed and cached memory have no process row
- [ ] Global keyboard shortcuts
- [ ] Workspace import and export as JSON, validated on import, with explicit approval before
      any imported command is ever run
- [x] Launch at login, through `SMAppService.mainApp`, read back from macOS rather than stored,
      so a change in System Settings > Login Items is never contradicted. Waiting for approval
      and a failure are both shown under the switch
- [ ] Performance pass: scan cost, idle cost, memory ceiling
- [ ] App icon and visual polish pass
- [ ] README with screenshots and a demo recording, CONTRIBUTING, issue templates
- [ ] Hardened runtime, signing, notarization, GitHub Releases, Homebrew cask

## Security rules

- Never require root.
- No shell interpolation. Absolute executable paths and argument arrays only.
- Validate every imported workspace file, and require explicit approval before running an
  imported command.
- Secrets live in the Keychain, never in the database or in exported JSON.
- Track process ownership so stopping a workspace cannot kill something Overture did not start.
- Refuse to signal system processes, processes owned by another user, and Overture itself.

## How relevance is decided

In order, first match wins:

1. A recognized framework is always shown.
2. A port below 1024 is hidden, since binding there needs root.
3. A process Overture cannot read, or one owned by another user, is hidden.
4. An executable under `/System`, `/usr/libexec`, `/usr/sbin`, `/sbin` or `/Library/Apple` is hidden.
5. A known background agent by name is hidden.
6. A service whose working directory resolves to one of the user's own projects is shown.
7. An executable inside the user's own toolchain (`/opt/homebrew`, `/usr/local/bin`, `.nvm`, `.cargo`, `node_modules` and so on) is shown.
8. An executable inside a `.app` bundle is hidden, because a GUI app is not a service to manage.
9. Anything else is shown.

Rule 6 sits above rule 8 on purpose. macOS's own `python3` really lives at
`/Library/Developer/CommandLineTools/.../Python.app/Contents/MacOS/Python`, so rule 8 alone
hid every `python -m http.server`, Flask and Django server started with it. Where a server
is running is stronger evidence than where its binary was installed.

"Show every listening port" in Settings, or the toggle on the Ports screen, turns the whole
filter off.

## Known limits today

- An interactive zsh ignores SIGTERM for itself while it reads `.zshrc` (about 0.9s on the build machine, against 0.02s for a login shell). A Stop in that window only lands through force quitting, after the three second grace. With force quitting off, Overture says the service is still running.
- Overture's record of what it started lives in memory. If Overture crashes or is force quit, its services keep running in their own groups and a relaunch does not adopt them. They still show on the Ports screen and can be stopped there.
- Quitting stops every running service at once, not in dependency order. Stopping a
  workspace from its card does use the order.
- Until log capture lands, only the last 8 KB of a service's combined output is kept, enough to show why it failed.

- `lsof` without root cannot see other users' sockets. Developer servers are the user's own, so this is not a practical limit.
- UDP is scanned only when asked for, because an unfiltered UDP list is mostly system noise.
- Resource figures come from `ps`, which reports CPU as a percentage of one core. A workspace total adds its services' figures, so it can read above 100%.
- A process that leaves its service's group on purpose (`setsid`, a daemon that detaches) is no longer counted toward that service, and Stop does not reach it either.
- Stopping a supervised service does not stick. A launchd job with `KeepAlive`, which is what `brew services` installs, is back on the same port in about 0.1s under a new pid. Overture now watches the port after a stop and says so instead of reporting success, but actually stopping one means going through its manager. For a Homebrew service, use Stop on the Homebrew screen, which goes through `brew services stop`.
- A project is only found when the server's working directory is inside one. A process that changed directory to `/`, a server in a Docker container (whose working directory belongs to the container), and a loose script run from the home directory all correctly show no project rather than a guessed one.
- A developer tool that ships as a GUI app and is not a recognized framework is hidden until its signature is added, for example an unrecognized server bundled inside an `.app`. The toggle reveals it, and the fix is a row in the signature table.

# LogiHide in OmniWM (Preview)

This integration puts LogiHide's native Duo indicator and menu-bar status icons
inside an OmniShell bar. It requires OmniWM 0.9's component/provider support.
Menu-bar item activation and concealment currently require macOS 27.

LogiHide owns the items and their saved layout. OmniWM draws exported PNGs using
a separate, explicitly approved provider process. The ring uses the same
`NativeStatusImage` renderer as LogiHide, including the user's size, colors,
battery percentage and adaptive-ring settings. The Duo status panel opens next
to the bar's ring. Other applications' own menus open at their native menu-bar
position, then LogiHide conceals the icon again when the menu closes.

## Install

Build and install LogiHide using `Scripts/build-logihide.sh` and
`Scripts/install-logihide.sh`, with a full Xcode installation selected. Then run:

```sh
Scripts/install-omniwm-integration.sh "$HOME/.config/omniwm-dev"
```

Add `"logihide"` to `profiles.default.trailing` (or another bar lane) in
`shell/shell.luau`. Keep OmniWM's own Hidden Bar disabled so two applications do
not try to conceal the same icons. OmniWM asks before running the provider;
review it in Settings > Network & Permissions > Programs. Installation never
writes a trust decision. The provider launches `/Applications/LogiHide.app` if
needed. macOS Accessibility and Screen Recording permissions remain controlled
by the user in System Settings.

- Click a status icon to open its native interface; right-click is forwarded.
- Click the ring for battery, network and audio controls.
- Shift-click the ring to toggle LogiHide's hidden section.
- Right-click the ring for LogiHide settings.

Remove `"logihide"` from the lane to stop the provider and restore LogiHide's
native icon and normal concealment policy. Provider termination, including an
OmniWM exit, releases the transient presentation lease. Multiple provider
instances retain presentation until the last ready process exits. No saved
layout or per-application hide rule is changed.

## Local protocol

The provider implements OmniShell JSON Lines protocol 1 with a `snapshot` state
topic and `ring`, `activate`, `settings`, `toggle`, and `status` actions. Results
acknowledge dispatch, not completion of a third-party menu interaction. stdin
frames are bounded at 64 KiB; exported state is bounded to 128 items. No runtime
network connection is used.

LogiHide publishes a session token, process ID and icon snapshots in
`~/Library/Application Support/LogiHide/OmniWMBridge/` (directory mode 0700, files
0600). Commands and change notifications use the per-user distributed
notification center. This is a same-user integration, not a sandbox against
other processes running as the same user. Images are copied only from bounded
PNG basenames into the component's own `assets` folder. A process-exit event
releases each presentation lease; no heartbeat polling is used.

This code remains part of GPL-3.0 LogiHide. It does not link LogiHide or Duo code
into OmniWM. See `Vendor/DuoStatusKit/UPSTREAM.md` for DuoBar's MIT provenance.

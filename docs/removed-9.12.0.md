# What leaves AOM in 9.12.0

Scope agreed for the removal branch, based on 9.11.0. The six optional background helpers below default to off. None had an enabled switch on the target Mac. This is a check of switches only. It says nothing about past use. The three automation actions were chosen by purpose, without inspecting saved automations.

| Feature | Why remove it | Source removed, including shared files edited in place | What stays on disk |
| --- | --- | --- | --- |
| Touch Bar controls | The target Mac has no Touch Bar. The adapter watches floating menus throughout the session. | AOMTouchBar.swift and its AppDelegate startup call | macOS customization and all floating menus |
| Dock window previews | The window switcher already provides previews. This second path watches the Dock and requests pictures on hover. | DockPreviews.swift, DockPreviewPanel.swift and preview geometry | AOMExtra.dockPreviews and AOMDockPreviews.* |
| Click the active Dock icon to hide, minimize or cycle | Duplicates existing hide, minimize and switch commands while watching clicks outside AOM. | DockHide.swift, retaining the edge check used by App Rest | AOMExtra.dockHide and AOMDockHide.* |
| Quit with the last window | Closing a document is an unreliable signal to end an app. This also watches clicks and close keys. | LastWindowQuit.swift and callers | AOMExtra.lastWindowQuit and AOMLastWindowQuit.* |
| Hold or double-press Command-Q to quit | Intercepts standard quit and optionally close keys for a small set of apps. | HoldToQuit.swift and its settings | AOMExtra.holdToQuit and AOMHoldToQuit.* |
| Block Music opening by itself | Guesses intent from launch timing, device events and media keys and can quit an app the person opened. | MusicGuard.swift and the related QuietSections.swift rows | AOMExtra.musicGuard and AOMMusicGuard.* |
| Server watch | Polling Linux health and systemd services over SSH is specialized. File transfers and sync do not need it. | ServerWatch.swift, ServerHealth.swift, FilesServersSection.swift, AOM94ServerWatchTests.swift | AOMExtra.serverWatch, AOMServerWatch.*, remote connections and credentials |
| Launchpad automation | Opens the system app list already covered by the launcher and the system app picker. | Launchpad in ActionExtended.swift, metadata and picker entries | Original Launchpad step |
| Send OSC Message | A network sender for specialist control software, useful only with a compatible receiver. | OSCMessage in ParityActions.swift and OSC fields in ParityActionForms.swift | Original Send OSC Message step including its arguments |
| Post Distributed Notification | Requires another program listening for a custom event. Named triggers and Shortcuts cover ordinary workflows. | Distributed posting in ParityActions.swift and its form | Original Post Distributed Notification step including its object |

## Upgrade and rollback

Keep old preferences inert, outside current controls, search, reset and restore. Remove dedicated observers, taps, tasks, menu registrations and tests. The services hold process-local resources only. They install no login job, persistent key mapping or power override. Normal exit or process teardown releases them. No system cleanup command or data migration is needed.

A retired automation step keeps its original JSON, including its identifier, enabled flag and parameters. Show “No longer in AOM” in saved lists, skip execution and preserve the surrounding order. No new palette command, dashboard tile, shortcut identifier or permission belongs solely to these steps. Keep all shared menu, recipe, switcher, input, audio, notification, backup and SSH infrastructure.

Review spacing in Settings → Windows and Automation, Audio and Files after removing sections. The design, release notes and version are handled separately.

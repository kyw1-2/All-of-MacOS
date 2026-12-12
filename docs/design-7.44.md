# AOM 7.44: Make the next action visible

This pass keeps the page structures and visual tokens in [DESIGN.md](../DESIGN.md). It starts from 7.43.2, including the named Clipboard filters, Focus time preview, and CPU range. Those are not changes introduced by 7.44.

| Screen | Pattern | AOM application |
| --- | --- | --- |
| Workspace | Things and Linear put the work to do ahead of the catalog; One Switch keeps routine actions near the top. | Keep the launcher and everyday destinations in reach, separate active sessions and real repairs from optional suggestions, and leave room for tool names. |
| Menu Bar | Bartender and Ice distinguish visible, hidden and always-hidden lanes; Control Center separates a panel from its editor. | Say how each hidden group comes back, distinguish a read in progress from a partial result, and send Arrange Icons and Customize Panel to their own destinations. Keep the keyboard selection in view. |
| Display | BetterDisplay and MonitorControl make the display, readout and adjustment method explicit. | Label logical size, rendered size and refresh rate separately. Expose the brightness path, show a reversible draft before Apply, and name the display used for Picture in Picture. Do not add new display APIs or hardware behavior. |
| Launcher | Raycast puts secondary actions behind its action panel; Alfred and Spotlight keep general search results in one column; LaunchBar exposes navigation after a result is selected. | Give search results the full width by default. Ask AI and the preview are explicit actions, not permanent side panels or a side effect of moving focus. |
| Launcher Uninstall | An app cleaner shows its proposed selection before acting. | Never queue a move before scanning and review finish. Confirm the frozen selection and default to Cancel. |
| Capture | A capture library distinguishes an unsaved item from its saved file. | Warn before removing the only copy, put the item and its status in the confirmation, and keep saved files intact. |

## Release checks

- Launcher: check the empty root and a selected result with both appearances. Confirm there is a one-column default, preview does not change what Return runs, plain Tab does not ask AI, and while Korean text is composing Return commits that text without running a result.

- Compare Workspace and Menu Bar at the minimum and wide window sizes, in light and dark. Check that long names leave a readable label, keyboard selection remains visible and settings links open the intended pane.
- Confirm a scan in progress does not repeat the earlier partial-result warning. Check 6 hidden and 3 always-hidden with sample icons; the two groups must not be described as if they use the same reveal action.
- Check the display controls with no external display and with only a disposable draft. Do not change a real display mode to verify the wording.
- Use mock items for trash and capture-removal tests. A held Return, a changed selection and a new capture arriving while confirmation is open must never remove an unreviewed item.

## Keep fast feedback separate from release proof

- Default to the existing full snapshot matrix for broad changes. Use `scope=changed` with a trusted base SHA for a narrower product diff, or `scope=smoke` for one early visual check. Choose the actual auxiliary preview when a change lives in the floating launcher or menu bar, rather than treating a nearby main-window tab as proof.
- The official release still runs the complete suite and verifies the newly signed application, minimum OS and DMG. Only SwiftPM compiler intermediates may be reused on trusted main. Compare cold and warm total times on comparable runners before claiming a speedup; restore, validation and save are part of that cost.

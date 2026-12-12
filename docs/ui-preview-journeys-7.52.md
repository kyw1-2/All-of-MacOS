# Focused UI review: Settings, Welcome and sample workspaces

Use the existing **AOM UI snapshots** workflow once on the integrated branch.
Choose `scope=full`, `tabs=none`, leave sizes blank and paste the following in
**extras** for a first pass (11 launches per theme; light and dark in parallel):

```text
settings-shortcuts-800 settings-search-quick settings-access-ready welcome-access welcome-ready capture-selection clipboard-selection files-missing tiling-profile audio-outputs display-draft
```

Use additional names only for the checks needed. For a complete pass in a
single dispatch, append the following (16 launches per theme total):

```text
settings-shortcuts-920 settings-shortcuts-1100 settings-search-launcher settings-access-partial welcome-complete
```

No named journey changes full, all, smoke or change-based defaults. Each
specified extra has one fixed frame, independent of the main tab size list.
The registry and actual launch arguments are in `scripts/ui-snapshot-plan.py`.
A result needs the intended PNG, actual frame, and the requested view's state.
Settings widths are for the second window, not Workspace. Its height follows
the native scene. Only isolated previews include these synthetic markers.

## Review the images, not only their receipts

- **Shortcuts at 800, 920 and 1100 pt.** Launcher and Quick Entry share a
  section, saved choices do not imply registration, and a live conflict
  must not clear the old working shortcut. Both registrations are absent
  by design in isolated previews. Check narrow controls, badges, help and
  overflow, then the wide column alignment in both appearances.
- **Search.** “런처 단축키” and “빠른 입력” must visibly select the matching
  control, not a generic parent. No duplicate Show link for that row.
- **Access.** Pending input monitoring must remain visible before granted
  entries. Ready and partial are distinct. The optional group can expand
  without covering Back, Next or Get Started. In the final Welcome page,
  check the named remaining work and a way back to review it, not a
  misleading completion message.
- **Samples.** Look for the unsaved capture action strip, clipboard actions,
  unavailable file and Relink, the inactive two-display tiling profile,
  current and alternative audio outputs, and a draft on the selected
  display. Receipts do not prove text fit, contrast or keyboard use.

## Keyboard / accessibility acceptance (separate, in an isolated session)

Use keyboard-only navigation and repeat with VoiceOver. Enter the Korean
queries using an IME. During composition, Return and Escape belong to the
IME. After confirmation, arrows move among hits, Return opens the selected
control, Escape returns to the same hit, and another Escape clears results.
Repeat using the visible row and contextual Open action. Tab onward from
the destination. Do not change a real shortcut, grant access, send a draft
or apply a hardware setting. A sheet takes precedence over a Back action.
Confirm a pending Welcome can be skipped and revisited in Permissions.
These steps are not implied by a passing screenshot, nor are real Carbon
hotkeys, external device read-back or window manipulation.

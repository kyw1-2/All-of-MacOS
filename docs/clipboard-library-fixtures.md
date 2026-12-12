# Clipboard library acceptance fixtures

Baseline: Actions run 48975046161, Tab 05 (7.50). All four default PNGs
were byte-identical to those in 48971288783 (7.49). The old 980 × 652
board showed three full cards and a clipped second row, the 1320 × 860
board eight full cards. Neither run proves interactive behaviour.

Design inputs: Oracle UI/UX F7 (explicit queue, no implicit paste), F12
(content first, keyboard, contrast and motion), Paste/Maccy references
(scannable source cards and literal emphasis), paid-app review H2
(HoudahSpot: removing a filter is not erasing a query). These are
interaction criteria, not claims about third-party runtime behaviour.

Render **each** C1–C5 at 980 × 652 and 1320 × 860, light and dark,
with the isolated 15-item preview history. No real clipboard or Keychain.
These are acceptance targets, not recorded passes.

1. **C1 Gallery at rest.** Four columns and at least eight fully visible
   cards at minimum size; five columns and all fifteen at wide size.
   No cut-off footer or age. List and Gallery are directly visible; the
   previous layout preference wins. No new default written on launch.
2. **C2 Selection.** Select a middle card. Exactly one bottom strip
   replaces the keyboard hints. Check one title, Copy (⌘↩), Preview,
   Add to Paste Stack and More (including Copy as Plain Text). List
   places Plain Text directly and does not add another Preview button. Arrow
   pitch follows a resize; Esc deselects. Space, Return, keyboard-only Tab
   and VoiceOver lead to the same selected item. Queuing cannot enable
   collection, global ⌘V or paste.
3. **C3 List.** One click opens list and preview. Keep the selected ID.
   Test a Korean multiword query, a long link and a concealed token. Only
   positive literal words are emphasised. No secret value in title, help,
   spoken label or count. A passive preview is not a keyboard selection.
4. **C4 Recovery.** In a pinboard combine a typed board term, a quoted
   phrase and an incompatible type/app/date. In both the library and shelf,
   Clear Filters keeps the query verbatim, and only Clear Search empties it.
   The separate field clear retains menu filters. Rapidly repeat and switch
   back: no stale selection, command routing or revealed item. A locked,
   unreadable or loading empty store must not masquerade as no matches.
5. **C5 Accessibility and stress.** Repeat with Increase Contrast, Reduce
   Motion, enlarged text and VoiceOver; controls name their action and
   selection independent of colour. Separately measure a 10,000-item
   fixture (target: 50 ms query response, smooth 60 Hz scroll). Record
   hardware, test set, timings and omissions rather than infer performance
   from screenshots.

### Narrow opt-in matrix probe

Use the isolated preview harness, both themes, with
`--aom-preview-sample-data --aom-preview-tab 5 --aom-preview-activate`
and `--aom-preview-size 980x652 --aom-preview-clipboard-selection`.
The window receipt must include `layout.Clipboard.selectedActionBar == true`.
This requires nonzero layout of the Add to Paste Stack button for a synthetic Korean text item.
It does not prove legibility, unclipped content, keyboard access or execution.
The default matrix remains unselected. Never trigger real actions in this probe.

# Capture gallery acceptance fixtures

Baseline: Actions run 48975046161, Tab 04 (7.50). The minimum-size
first card clipped the age in “Window · 1280×800 · Just n…”. Scope counts
and query-preserving recovery were already present. The default previews
showed twelve screenshots, no videos and two kept items. They did not
exercise selection or real file availability.

Design inputs: Oracle F12 (content-first, keyboard and accessible contrast),
CleanShot X/Shottr (actions on the selected media), paid-app review
H1 (HoudahSpot: scoped counts over the current query) and S1 (ScreenFloat:
know the output target). Reuse existing actions and the save panel, not a
new exporter or automatic save. “Kept” affects retention, not the file.

Render **each** K1–K5 at 980 × 652 and 1320 × 860, light and dark.
Use isolated data only. This is a fixture contract, not a result.

1. **K1 Idle.** Default 12-image set: Unsaved 12, Kept 2, Recordings 0.
   Larger thumbnails at the same column count. Preserve the full age at
   minimum width. Never duplicate “Area” as title and kind. Complete kind,
   size and age remain available through help and VoiceOver. Merely tabbing
   to the first image cannot reveal the selection strip or arm Delete.
2. **K2 One.** Choose a long Korean window title. A stationary strip names
   the image and offers Preview, Copy, Annotate, Save As and Keep in History.
   Density and filters remain reachable. Kept cannot toggle off here.
   Preview/Space returns via Esc. Check List, keyboard and VoiceOver parity.
   Hold a synthetic single Copy in the encoder. Change the fake clipboard,
   edit or replace the capture, switch page, scope it away, or change the
   selection: no clear or write may happen. Repeat unchanged: the prepared
   image (not a file URL) is committed once, even for a saved screenshot.
3. **K3 File states.** A mock attached PNG uses the filename and Show in
   Finder, not Save As. Replacing or editing the selection expires the old
   action. A missing-file MP4 or a poster must not be exported as an image.
   With a nil URL, no poster Copy or Edit in the strip. With a stale URL,
   report unavailable on invocation. Do not open real files for this test.
4. **K4 Batch.** ⌘-select two and ⇧-select a range. Verify selected,
   unsaved and kept counts; keep, copy, deselect and review removal with
   no lost filters. Cancel review. Repeat with inspector open and enlarged
   text: labels wrap into extra rows rather than clipping.
5. **K5 Recovery.** Combine a query and Unsaved. Simulate an attachment
   on its last result: the scope empties, selection clears and See All
   preserves the query without arming the first result. Check Increase
   Contrast, Reduce Motion and spoken names. A save completing after an
   edit must not associate the older file with the current pixels.

### Narrow opt-in matrix probe

Use the isolated preview harness, both themes, with
`--aom-preview-sample-data --aom-preview-tab 4 --aom-preview-activate`
and `--aom-preview-size 980x652 --aom-preview-capture-selection`.
The window receipt must include `layout.Capture.singleUnsavedSelection == true`.
This requires nonzero layout of the Save As button for a synthetic unsaved Korean-titled image.
It does not prove legibility, unclipped content, keyboard access or execution.
The default matrix remains unselected. Never trigger real actions in this probe.

# Files workflow acceptance fixtures

Baseline: Actions 48971288783 Tab 11 (7.49). The 7.50 run 48975046161
did not include Tab 11. Its Files sources were unchanged from 7.49;
the older screenshots are a reference, not new 7.50 renders.
At 980 × 652 the direct Two-Pane row fell below the first screen.

Design inputs: Oracle F12 (content-first density, keyboard and accessibility),
independent paid-app review ForkLift F1 (open an opposite pane without a
transfer) and F2 (find and inspect failed transfers). This is navigation
and filtering. Copy, Move, collision review and the queue remain separate.

Capture F1–F5 at 980 × 652 and 1320 × 860, light and dark; also check
the Two-Pane window minimum 640 × 420. Use injected example listings and
simulated transfer jobs only. Do **not** open real Downloads/Desktop on
a machine just to get an image. These are targets, not recorded passes.

1. **F1 Files page.** Header: Show Drop Shelf, Two-Pane and Tools.
   Keep the missing favorite and Relink visible. On a wide window the
   tools are beside Favorites and Recent; on a narrow one the locations
   remain first. Opening/closing the inspector must reflow, not clip.
2. **F2 Navigate.** Select one folder. Open in Right/Left Pane is separate
   from Move/Copy and reachable with keyboard, pointer and VoiceOver. Only
   the destination listing changes. Source folder, selected row and scroll
   anchor stay put. No transfer and no persisted folder change.
3. **F3 Stale/empty.** A file, multi-selection, stale source or changed
   destination cannot open the wrong folder. Confirm that only the latest
   simulated read reaches the opposite pane. Empty, loading and unavailable
   folders retain their distinct states and existing Retry action.
4. **F4 Failures.** Include two identical leaf names under different parents
   plus waiting, running and completed jobs. Review Failed opens the exact
   failed subset without running it. Both paths and reasons can be read
   visually and via VoiceOver. Clear Finished is absent in this subset;
   All Transfers restores order. The last retry returns to the full list.
5. **F5 Review.** Use only synthetic fixtures. Verify changed/stale failure
   rows cannot retry another job. A real conflict would go through normal
   review, never automatic replacement. Cancel any confirmation and repeat
   the navigation with large type, Increase Contrast and Reduce Motion.

### Narrow opt-in matrix probe

Use the isolated preview harness, both themes, with
`--aom-preview-sample-data --aom-preview-tab 11 --aom-preview-activate`
and `--aom-preview-size 1320x860 --aom-preview-files-missing`.
The window receipt must include `layout.Files.missingInspector == true`.
This requires nonzero layout of the unavailable-path warning in the missing sample favorite’s inspector.
It does not prove legibility, unclipped content, keyboard access or execution.
The default matrix remains unselected. Never trigger real actions in this probe.

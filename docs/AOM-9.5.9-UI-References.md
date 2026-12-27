# 9.5.9 · References

133 pages found with an Exa research run on 2026-12-27, one line each on what they say. The lines are the run's own summaries; the pages were not each read in full. What was changed is in [design-9.5.9.md](design-9.5.9.md).

## Stale, unknown, loading, error states and data freshness (15)

- [Data refresh indicator](https://summit.calgary.ca/components/text-and-data-overview/data-refresh-indicator.html): Show when page contents were updated and indicate when the next update is expected.
- [FreshnessIndicator · Monarch](https://monarchui.dev/components/freshness-indicator/): Provide an updated timestamp and identify the data source when available.
- [Stale and Partial Data Indicators — Accessible Data Interfaces](https://www.accessible-data-interfaces.com/accessible-data-tables-grid-systems/empty-error-and-no-results-states/stale-and-partial-data-indicators/): Keep last-known data visible after refresh failure, but clearly tell users it is stale.
- [DataFreshness](https://design.punji.app/components/data-freshness/index.md): Label data as live, delayed, stale, or offline using words and an updated age.
- [Loading, empty and error states pattern · Agriculture Design System](https://design-system.agriculture.gov.au/patterns/loading-error-empty-states): Design loading, empty, and error states to set expectations and prevent assumptions.
- [Messaging pattern · Agriculture Design System](https://design-system.agriculture.gov.au/patterns/messaging): Provide a Retry action when content fails to load.
- [Empty and loading states - Bellhop Design System](https://design.actabl.com/docs/empty-and-loading-states): Distinguish first load, refresh, progress, no data, and failure states.
- [Error States · Patterns · Design System · eBay Playbook](https://playbook.ebay.com/design-system/patterns/error-states): Consolidate multiple errors into one message or grouped notice.
- [Error handling - Invoca](https://docs.invoca.com/invoca-design-system/patterns/error-handling): Name failures consistently and provide retry guidance for retryable requests.
- [Loading and refreshing](https://cloudscape.design/patterns/general/loading-and-refreshing/index.html.md): Treat initial loading and refreshing as distinct experiences with appropriate feedback.
- [oneslash-design-system](https://designsystem.oneslash.io/cases/refresh-failure): Keep readable older rows on screen when a refresh fails, and explain their age.
- [States ⬩ Pluma Design System](https://pluma.customer.io/patterns/states): Use skeletons for loading, inline spinners for actions, and page loaders for full-page transitions.
- [Data states and testing · Data visualisation style guide](https://rendata.nl/style-guide/docs/dashboards/data-states/): Design explicitly for empty, missing, partial, and stale data before publishing visualisations.
- [Data states · Aurum Design System](https://mine.proto.aurum.solutions/patterns/data-states): Keep table dimensions stable during loading and avoid placing spinners inside table bodies.
- [Loading, Empty, Error and Optimistic Experiences · Agily](https://agily.app/frontend-engineering/ux-engineering/async-experiences/): Differentiate initial loading, cached refreshing, empty results, and later-page failures.

## Undo versus confirmation dialogs and preventing accidental repeats (15)

- [Dialogs - GNOME Human Interface Guidelines](https://developer.gnome.org/hig/patterns/feedback/dialogs.html): Use dialogs when users must respond before continuing, distinguishing alerts from action choices.
- [Always Provide an Undo · Human Interface Guidelines](https://docs.elementary.io/hig/user-workflow/always-provide-an-undo): Prefer an undo option for potentially destructive actions rather than slowing every user with confirmation.
- [Confirmation & acknowledgement - Material Design](https://m2.material.io/design/communication/confirmation-acknowledgement.html): Use confirmation before dangerous actions and acknowledgement after successful actions.
- [Destructive actions · Parch Developer Portal](https://developer.parchlinux.com/hig/destructive-actions/): Keep the initial trigger calm, then explain consequences clearly in the confirmation dialog.
- [Destructive actions · Pajamas Design System](https://design.gitlab.com/patterns/destructive-actions/): Add friction when destructive consequences are uncertain or difficult to reverse.
- [Confirmation Dialogs Can Prevent User Errors - NN/G](https://www.nngroup.com/articles/confirmation-dialog/): Treat confirmation as a second chance only when users can meaningfully review the action.
- [User Control and Freedom (Usability Heuristic #3) - NN/G](https://www.nngroup.com/articles/user-control-and-freedom/): Provide a clearly marked exit so users can recover from mistaken choices.
- [Preventing User Errors: Avoiding Conscious Mistakes - NN/G](https://www.nngroup.com/articles/user-mistakes/): Make destructive actions straightforward while confirming when deletion has serious consequences.
- [oneslash-design-system](https://designsystem.oneslash.io/cases/undo-action): Apply reversible changes immediately and offer Undo for small recoverable actions.
- [React Undoable Action Component - Honest UI](https://www.honestui.com/docs/product/undoable-action): Show the change immediately, then offer Undo during a countdown before finalising it.
- [Undo an Action from a Toast · Helix docs · Fusion](https://fusion.dev/design/docs/undo): Use a toast with Undo instead of confirmation when the action can be safely reversed.
- [Destructive confirmation - Invoca](https://docs.invoca.com/invoca-design-system/patterns/destructive-confirmation): Choose undo over confirmation whenever reversal is practical, because confirmation taxes every user.
- [Confirm, do and undo · Moodle Design System · Didactika](https://moodle-design.didactika.org/en/patterns/confirm-flow/): Pair destructive actions with a question, immediate action, and clear way back.
- [Common actions · Carbon Design System](https://www.carbondesignsystem.com/building-blocks/core/patterns/common-actions): Use undo for trivial deletion and confirmation when deletion cannot be reversed easily.
- [Never Use a Warning When you Mean Undo – A List Apart](https://alistapart.com/article/neveruseawarning/): Use undo to recover mistakes instead of warning users before ordinary reversible actions.

## Naming scope and count of bulk action on its button before it runs (14)

- [react-datatable](https://react-datatable.com/docs/guides/add-bulk-actions): Name actions so their outcome is predictable, such as “Archive selected rows.”
- [Bulk Actions UX Pattern — Statecraft](https://statecraftux.com/patterns/bulk-actions): Show a contextual toolbar with the selected count and applicable actions.
- [Bulk selection - Invoca](https://docs.invoca.com/invoca-design-system/patterns/bulk-selection): Qualify Select all as page-wide or matching-record-wide to remove ambiguity.
- [Bulk Actions](https://www.marigold-ui.io/patterns/user-input/bulk-actions): Make the selected scope explicit because one press affects many records.
- [Selection and bulk actions · Bridge handbook](https://handbook.brdg.app/patterns/selection-and-bulk-actions): Show the number selected and provide a clear way to clear the selection.
- [Table multi-select · Helios Design System](https://helios.hashicorp.design/patterns/table-multi-select): Use table multi-select guidance to support actions on one or more selected rows.
- [Bulk action bar · Glaze design system](https://design.how/systems/glaze/components/bulk-action-bar): Put the selection count beside bulk actions such as Retry, Export, and Delete.
- [Table Selection on basic tables · Elastic UI Framework](https://eui.elastic.co/docs/patterns/tables/table-selection/): Give users consistent selection and bulk-action behaviour in tables.
- [Batch action bar — UI Patterns](https://antjanus.com/patterns/batch-action-bar): Show the batch-action bar only when a selection exists and expose applicable actions.
- [Selection and bulk actions · Moodle Design System · Didactika](https://moodle-design.didactika.org/en/patterns/bulk-actions/): Keep the bulk-action bar stable while selection changes and show its selected scope.
- [Bulk Edit: Design · Patterns · Design System · eBay Playbook](https://playbook.ebay.com/design-system/patterns/bulk-edit): Display bulk actions in a bar after users select at least one item.
- [Action bar - Spectrum](https://spectrum.adobe.com/page/action-bar/): Include an item counter so users can see how many objects an action affects.
- [Action Bar — Lily Design System](https://lilydesignsystem.com/components/action-bar/): Show the current selection count beside contextual bulk-action buttons.
- [Multi Select Header - Usage · Forge Design System](https://tylerforge.design/components/multi-select-header/usage/): Replace the regular header with a toolbar showing selected count and applicable actions.

## Keeping work and offering retry after failed export or upload (15)

- [Export screen · Fieldnote app UI kit · Motionmart](https://motionmart.store/p/fieldnote/fieldnote-export): Keep the draft after an upload failure and offer Retry or another sharing method.
- [c-file-upload — CSC Design System](https://design-system.csc.fi/components/c-file-upload/): Show progress for each file in the upload field.
- [Uploads and downloads - Master Design](https://design.master.co/patterns/files): Track each transfer separately and let users retry only failed files.
- [Retry Patterns · Frontend Foundations](https://frontend-foundations.crayonsandco.de/patterns/retry-patterns/): Use Retry to turn transient failures into a clear recovery path.
- [File Uploads · Frontend Foundations](https://frontend-foundations.crayonsandco.de/patterns/file-uploads/): Show progress, success, and failure, while disabling duplicate upload submissions.
- [Design a file uploader: Frontend System Design](https://completefrontend.com/system-design/problems/file-uploader): Model each uploaded file as a stateful job rather than unrelated boolean flags.
- [File Upload — UI Bible](https://ui.skylanex.com/file-upload): Give each file its own progress, failure reason, and Retry action.
- [Error handling · HASH Design](https://hash.design/patterns/error-handling): Explain what failed, preserve the person’s work, and provide a useful next action.
- [Error recovery component for React and Tailwind · UI Kit](https://ai-website.com/ui-kit/components/form-states/error-recovery/): Keep form entries when sending fails and show how to retry.
- [Design for mobile, edge cases and real-world use - File upload - Contribute - DWP Design System](https://design-system.dwp.gov.uk/contribute/file-upload/design-for-mobile): Support pausing or resuming uploads when users lose connection or switch apps.
- [File Upload UX Pattern — Statecraft](https://statecraftux.com/patterns/file-upload): Start uploads on selection, show per-file progress, and let failed files recover independently.
- [File Upload UX: Errors, Progress and Retry · Reinspro](https://reinspro.com/blog/design/upload-that-explains-failure): Keep each chosen filename visible and distinguish waiting, uploading, checking, and completion.
- [Retry UX Pattern · UX Patterns Guide](https://uxpatternsguide.com/patterns/retry/): Scope Retry to retryable failures while preserving the original request context.
- [Retry](https://uxpatternsguide.com/agent/patterns/retry.md): Let users repeat failed operations without losing context or causing duplicates.
- [Error Recovery UX Pattern — Statecraft](https://statecraftux.com/patterns/error-recovery): For failed requests and uploads, preserve work and provide a visible recovery path.

## Privacy choices when exporting to CSV and data minimisation in exports (15)

- [Right to data portability · ICO](https://ico.org.uk/for-organisations/uk-gdpr-guidance-and-resources/individual-rights/individual-rights/right-to-data-portability/?q=purpose): Offer personal data in a structured, commonly used, machine-readable format.
- [How to disclose information safely](https://ico.org.uk/media2/j2wpmnw2/ic-415122-c5k2-disclosure.pdf): Inspect CSV exports for hidden or unauthorised disclosures before sharing them.
- [ARTICLE 29 DATA PROTECTION WORKING PARTY](https://www.cnil.fr/sites/default/files/atoms/files/wp242_rev01_en-data-portability.pdf): Use commonly used open formats such as XML, JSON, or CSV for portability.
- [DATA PROTECTION BY DESIGN for ICT](https://www.ppc.go.jp/files/pdf/sankosiryogenbun.pdf): Build data-protection measures into systems that process personal data.
- [Accessible CSV and Excel Exports — Accessible Data Interfaces](https://www.accessible-data-interfaces.com/accessible-data-tables-grid-systems/data-export-and-print/accessible-csv-and-excel-exports/): Provide grid data in accessible CSV or Excel when browsing large tables is difficult.
- [Export · Vamos UI](https://ui.vamos.ist/docs/components/export/): Mask sensitive columns by default and require a reason before unmasking them.
- [How to Export Survey Data · Accessible Surveys](https://docs.accessiblesurveys.com/app/survey/how-to/exporting-survey-data): Remind users that exported survey datasets require privacy-compliant handling.
- [Data Portability Export UI in Figma](https://justfigma.com/designing-data-portability-and-machine-readable-export-ui-in-figma/): Let people choose data-portability scopes such as profile, account, and preferences.
- [Data export](https://uxpatternsguide.com/agent/patterns/data-export.md): Show categories, date range, workspace, format, destination, size, and preparation time before export.
- [Export UX Pattern — Statecraft](https://statecraftux.com/patterns/export): State export scope, such as filtered or all records, and let users choose columns.
- [Privacy by design and by default. A guide for developers](https://www.apdcat.cat/content/dam/aem-apdcat/03-documentacio/documents/guiadesenvolupadors/GUIA-PDDD_EN.pdf): Consider whether the purpose can be achieved by collecting or exporting less personal data.
- [Data Minimization in Web APIs](https://www.w3.org/2001/tag/doc/APIMinimization.html): Return only the minimum data needed for the intended API purpose.
- [Data export UI design (choose range, columns and format in export settings)](https://envydesign.jp/patterns/en/export-options/): Show record count, default filters, selectable rows, columns, and formats before export.
- [Right to data portability · ICO](https://ico.org.uk/for-organisations/uk-gdpr-guidance-and-resources/individual-rights/individual-rights/right-to-data-portability/): Provide portable personal data in structured, commonly used, machine-readable formats including CSV.
- [Principle (c): Data minimisation · ICO](https://ico.org.uk/for-organisations/uk-gdpr-guidance-and-resources/data-protection-principles/a-guide-to-the-data-protection-principles/data-minimisation): Limit personal data to what is adequate, relevant, and necessary for the purpose.

## Next/previous navigation through differences in diff viewers (15)

- [Appendix G: VS Code Accessibility Reference - GIT Going with GitHub](https://community-access.org/git-going-with-github/docs/appendix-g-vscode-reference.html): Present diffs as structured line-by-line content rather than relying on side-by-side visual comparison.
- [Accessible Diff Viewer acting quite differently from what I would expect ...](https://github.com/microsoft/vscode/issues/258015): Treat accessible diff navigation as a distinct interaction requiring explicit testing.
- [Test diff review panel accessibility](https://github.com/microsoft/vscode/issues/29496): Provide keyboard commands such as F7 to move through diff changes.
- [Diff View — croft docs](https://croft.sh/docs/13-diff-view/): Provide hunk navigation in the diff view so reviewers can move between changes.
- [Diff Viewer Changelog Block for React](https://www.shadcn.io/blocks/changelog-diff-viewer): Offer Previous change and Next change controls with a position such as Change 2 of 5.
- [Design a code review diff viewer: Frontend System Design](https://completefrontend.com/system-design/problems/code-review-diff): Support unified or split diffs and expose changed files and hidden context.
- [Diff Viewer — Codemux Docs](https://docs.codemux.org/diff-viewer): Include file and hunk navigation alongside split and unified diff views.
- [vscode/jump-between-changes-in-git-diff-view.md](https://github.com/jbranchaud/til/blob/master/vscode/jump-between-changes-in-git-diff-view.md): Use shortcuts to jump between changes in large diff files.
- [Build an Accessible Code Diff With One Reading Order and Navigable Hunks - DEV Community](https://dev.to/babycat/build-an-accessible-code-diff-with-one-reading-order-and-navigable-hunks-36hd): Use one reading order and navigable hunks so assistive technology can follow changes coherently.
- [Change review UX Pattern · UX Patterns Guide](https://uxpatternsguide.com/patterns/change-review/): Provide next and previous change navigation with accessible names describing affected scope.
- [feat(review): add previous/next difference navigation to diff views (#752)](https://github.com/Siomkin/GitLane/pull/753): Add Previous and Next difference navigation to diff views.
- [Add Previous/Next change navigation buttons to the Diff View](https://github.com/stablyai/orca/pull/6668): Use Previous and Next change buttons to move through differences.
- [React Diff Viewer Component for Tailwind CSS · Wingo UI](https://wingo-ui.com/components/diff-viewer): Support jumps between changes in split or unified diff presentations.
- [Git · Fresh](https://getfresh.dev/docs/features/git): Let reviewers collapse hunks while navigating changed files in one scrollable diff.
- [Keybinds · OpenCode](https://opencode.ai/docs/cli/keybinds/): Provide a diff-viewer command for switching comparison sources.

## Show more and overflow of lists, reaching hidden items (14)

- [OverflowList: React component - Alea](https://alea.alevasquez.dev/overflow-list): Show the number of hidden overflow items in a menu button such as “3 more.”
- [Overflow list · Monoline](https://monoline.prashantdasari.com/docs/components/overflow-list/): Use a +N menu to reveal items that do not fit in a row.
- [OverflowList · Protocore Design System](https://pds.protocore.io/components/data-display/overflow-list/): Collapse tags into a +N count chip and remeasure when the container changes size.
- [Overflow List · hamur](https://hamur.dev/docs/overflow-list): Place items that do not fit behind an accessible trigger.
- [Show more - NSW Digital Design System](https://designsystem.nsw.gov.au/components/show-more/): Use Show more for supplementary content already present on the page.
- [Show more - NYC Digital Design System](https://designsystem.nyc.gov/components/show-more.html): Show the number currently displayed when progressively browsing a large library.
- [Show more · Lampung Design System](https://lampung.kartadinata.app/docs/en/components/show-more): Reveal additional list items in place and allow the list to collapse again.
- [Navigate a long list - VA.gov Design System](https://design.va.gov/patterns/help-users-to/navigate-a-long-list): Use progressive display cautiously to help users navigate long lists.
- [GEL · Load more](https://bbc.github.io/gel/components/load-more/): Use Load more to incrementally load content items on one page.
- [Disclosure (Show/Hide) Pattern · APG · WAI · W3C](https://www.w3.org/WAI/ARIA/apg/patterns/disclosure/): Pair a disclosure button with the content section whose visibility it controls.
- [WebAIM: Disclosures and Accordions](https://webaim.org/techniques/disclosures/): Keep aria-expanded on the trigger synchronized with disclosure visibility.
- [Disclosures and accordions (show/hide) — Web Accessibility Guide — NZ Government](https://govtnz.github.io/web-a11y-guidance/wct/disclosures-and-accordions/): Recognize that hidden content is harder to find until users reveal it.
- [Overflow content · Carbon Design System](https://www.carbondesignsystem.com/building-blocks/core/patterns/overflow-content): Use Show more to present substantial overflow content in digestible chunks.
- [Pulldown List · eBay MIND Patterns](https://ebay.gitbook.io/mindpatterns/disclosure/pulldown-list): Use a toggle at the end of a list to reveal and hide additional items.

## Toggles/buttons whose label changes with state: start stop resume and pausing timers (15)

- [State-Switch Controls: The Case of the "Mute" Button - NN/G](https://www.nngroup.com/articles/state-switch-buttons/): Separate the control’s current state from the action users can take next.
- [Playing with state · Sarah Higley](https://sarahmhigley.com/writing/playing-with-state/): Change play/pause button names while preserving the underlying control state.
- [Interval workout timer: mobile app screen · Design Lounge](https://www.designlounge.live/p/phone-workout-timer): When paused, label the timer control Resume and visibly indicate PAUSED.
- [mohamed-elrokapy/timer](https://github.com/mohamed-elrokapy/timer): Use Start at zero, Pause while running, and Resume while paused while preserving elapsed time.
- [Dot timer · Components · Bruno Delorence](https://brunodelorence.com/components/dot-timer): Allow Space or Enter to start and pause the timer.
- [Timer · rind](https://rind.watermelon-studio.it/docs/timer/): Provide distinct start, pause, resume, reset, and restart timer controls.
- [Timer · Mantine](https://alpha.mantine.dev/core/timer/): Use timer controls whose actions are driven by the timer controller state.
- [Should a toggle button show its current state or the state to which it will change?](https://ux.stackexchange.com/questions/1318/should-a-toggle-button-show-its-current-state-or-the-state-to-which-it-will-chan/86746): Label play/pause controls with the action they perform rather than an ambiguous state.
- [UI Copy: UX Guidelines for Command Names and Keyboard Shortcuts - NN/G](https://www.nngroup.com/articles/ui-copy/): Name commands for the consequent state, such as Pause while playback is running.
- [Designing a timer widget: separate start/stop buttons or only one button with changing text "start" or "stop"](https://ux.stackexchange.com/questions/22218/designing-a-timer-widget-separate-start-stop-buttons-or-only-one-button-with-ch): Choose between separate timer controls or a changing action label based on the task.
- [Timer](https://contributors.home-assistant.io/design/more-info/timer/): Show paused status alongside the timer countdown.
- [Timer · hamur](https://hamur.dev/docs/timer): Derive timer trigger actions from whether the timer starts, pauses, resumes, or restarts.
- [Run Controls — Astralyx UI](https://ui.astralyx.dev/components/run-controls/): Derive available run controls from status so invalid combinations cannot occur.
- [Design a countdown timer: Frontend System Design](https://completefrontend.com/system-design/problems/countdown-timer): Use Start, Pause, or Resume labels according to the countdown timer’s state.
- [Toggle Buttons](https://inclusive-components.design/toggle-button/): Expose toggle state with an explicit aria-pressed value.

## Keyboard and VoiceOver access to same choices as pointer on macOS (15)

- [Control your Mac using keyboard commands with VoiceOver - Apple Support](https://support.apple.com/guide/voiceover/control-your-mac-with-keyboard-commands-vo2681/mac): Use VoiceOver keyboard commands to navigate controls and hear item descriptions.
- [skills/appkit-accessibility-auditor/checklist.md](https://github.com/rgmez/apple-accessibility-skills/blob/main/skills/appkit-accessibility-auditor/checklist.md): Manually verify AppKit accessibility after implementing changes.
- [How to Use VoiceOver for Accessibility Testing on macOS](https://www.netguru.com/blog/voiceover-accessibility-testing-macos): Test complete navigation using only the keyboard and keep focus visibly clear.
- [VoiceOver navigation commands on Mac - Apple Support](https://support.apple.com/guide/voiceover/navigation-commands-cpvokys04/mac): Use VoiceOver navigation commands to move through windows and webpages.
- [Keyboards](https://developer.apple.com/design/human-interface-guidelines/keyboards.md): Support Full Keyboard Access so users can navigate and activate controls without a pointer.
- [Make your Mac app more accessible to everyone - WWDC25 - Videos - Apple Developer](https://developer.apple.com/videos/play/wwdc2025/229/): Ensure VoiceOver can speak the interface and expose accessible text.
- [VoiceOver evaluation criteria - Manage App Accessibility - App Store Connect - Help - Apple Developer](https://developer.apple.com/help/app-store-connect/manage-app-accessibility/voiceover-evaluation-criteria/): Make mouse, click, and drag interactions work with VoiceOver where applicable.
- [Accessibility Programming Guide for OS X: Enhancing the Accessibility of Standard AppKit Controls](https://developer.apple.com/library/archive/documentation/Accessibility/Conceptual/AccessibilityMacOSX/EnhancingtheAccessibilityofStandardAppKitControls.html): Preserve standard AppKit accessibility behaviour when modifying controls.
- [Accessibility Programming Guide for OS X: Designing an Accessible OS X App](https://developer.apple.com/library/archive/documentation/Accessibility/Conceptual/AccessibilityMacOSX/OSXAXDeveloping.html): Avoid overriding reserved keyboard shortcuts in accessible macOS applications.
- [Accessibility design for Mac Catalyst - WWDC20 - Videos - Apple Developer](https://developer.apple.com/videos/play/wwdc2020/10117/): Treat keyboard interaction as a primary medium for macOS apps and expose app functionality through it.
- [Accessibility](https://developer.apple.com/design/human-interface-guidelines/accessibility.md): Let people navigate and interact with the app using only the keyboard.
- [Use VoiceOver cursor tracking and cursor wrapping on Mac - Apple Support](https://support.apple.com/guide/voiceover/cursor-tracking-and-wrapping-vo15534/mac): Synchronize VoiceOver cursor and keyboard focus when users navigate controls.
- [VoiceOver interaction commands on Mac - Apple Support](https://support.apple.com/guide/voiceover/interaction-commands-cpvokys07/mac): Use VoiceOver interaction commands to operate items on screen.
- [SCR20: Using both keyboard and other device-specific functions · WAI · W3C](https://www.w3.org/WAI/WCAG22/Techniques/client-side-script/SCR20): Provide keyboard-triggered event handlers for functionality implemented with scripts.
- [Understanding Success Criterion 2.1.1: Keyboard · WAI · W3C](https://www.w3.org/WAI/WCAG22/Understanding/keyboard): Make every function operable through a keyboard interface without pointer-specific timing.

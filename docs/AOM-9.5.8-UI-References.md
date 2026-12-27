# 9.5.8 · References

130 pages found with an Exa research run on 2026-12-27, one line each on what they say. The lines are the run's own summaries; the pages were not each read in full. What was taken from them is in [design-9.5.8.md](design-9.5.8.md).

## Text that fits its place (21)

- [ViewThatFits   Apple Developer Documentation](https://developer.apple.com/documentation/swiftui/viewthatfits): Use ViewThatFits to select the first preferred layout whose ideal size fits the available constrained space.
- [layoutPriority(_:)   Apple Developer Documentation](https://developer.apple.com/documentation/swiftui/view/layoutpriority%28_:%29): Raise layout priority for text that should shrink later and receive space before sibling views.
- [Layout modifiers](https://developer.apple.com/documentation/swiftui/view-layout.md): Use frame constraints, fixedSize, and layoutPriority to control view dimensions and how containers distribute available space.
- [A guide to layout in SwiftUI - Meet with Apple - Videos - Apple Developer](https://developer.apple.com/videos/play/meet-with-apple/271/): Use resizable images with fit or fill to prevent overflow while preserving their original aspect ratio.
- [Layout fundamentals   Apple Developer Documentation](https://developer.apple.com/documentation/swiftui/layout-fundamentals): Use adaptive layouts that reposition contained views and choose the first child fitting the available space.
- [Get started with Dynamic Type - WWDC24 - Videos - Apple Developer](https://developer.apple.com/videos/play/wwdc2024/10074/): Use built-in text styles and allow labels unlimited lines so Dynamic Type enlargements preserve hierarchy without truncation.
- [Using ViewThatFits to replace GeometryReader in SwiftUI](https://www.createwithswift.com/using-viewthatfits-to-replace-geometryreader-in-swiftui/): Use lineLimit(1) with fixedSize(horizontal:true, vertical:false) so ViewThatFits rejects truncated text and selects a fallback.
- [How to create an adaptive layout with ViewThatFits - a free SwiftUI by Example tutorial](https://www.hackingwithswift.com/quick-start/swiftui/how-to-create-an-adaptive-layout-with-viewthatfits): Use ViewThatFits for ordered layouts; restrict measurement to the relevant axis when wrapped text should remain eligible.
- [Font Variant Numeric - Nan Xiao   肖楠](https://nanx.me/blog/post/font-variant-numeric/): Use tabular numerals for quantitative tables so numbers align vertically across rows without using monospaced type.
- [minimumScaleFactor(_:) — Apple Developer Docs](https://apple-docs.everest.mt/docs/swiftui/view/minimumscalefactor%28_:%29/): Use minimumScaleFactor between 0 and 1 to shrink single-line labels when available space is insufficient.
- [Text — Apple Developer Docs](https://apple-docs.everest.mt/docs/swiftui/text/): Configure line limits, tightening, scaling, and truncation explicitly when constrained text must fit a fixed width.
- [New way to control number of lines of SwiftUI Text in iOS 16   Sarunw](https://sarunw.com/posts/swiftui-text-linelimit/): Use a maximum line limit to truncate long text, while fixed or minimum limits control reserved vertical space.
- [SwiftUI Text Line Limits, Scaling, and Truncation — Example & Reference - SwiftUI.cc](https://swiftui.cc/reference/text-linelimit-scaling-truncation): Use middle truncation when both text ends matter, such as file paths or wallet addresses.
- [Text fields](https://developer.apple.com/design/human-interface-guidelines/text-fields.md): Use secure text fields for sensitive data, and ensure tabbing through multiple fields follows a logical sequence.
- [Typography](https://developer.apple.com/design/human-interface-guidelines/typography.md): Use at least 10-point macOS text, test larger sizes, and adapt layouts to minimize truncation or overlap.
- [Fonts - Apple Developer](https://developer.apple.com/fonts/): Use SF Mono to align text in rows and columns use SF Pro for legible typography with optical
- [Monospace Digits](https://useyourloaf.com/blog/monospace-digits/): Use monospaced digits for timers so changing values stay vertically aligned without making separators fixed-width.
- [Fixing Text Truncation in SwiftUI: From fixedSize to ViewThatFits](https://fatbobman.com/en/snippet/ensuring-full-text-display-in-swiftui-techniques-and-solutions/): Use ViewThatFits to switch from full text to shorter alternatives when available width cannot accommodate the complete label.
- [Mastering ViewThatFits](https://fatbobman.com/en/posts/mastering-viewthatfits/): Order ViewThatFits children from preferred to fallback; it selects the first whose ideal size fits every constrained axis.
- [SwiftUI Text being truncated unexpectedly](https://stackoverflow.com/questions/71698303/swiftui-text-being-truncated-unexpectedly): In an HStack, assign higher layoutPriority to important text so it is not truncated before decorative elements.
- [SwiftUI - Text minimumScaleFactor not scaling only when needed](https://stackoverflow.com/questions/58563567/swiftui-text-minimumscalefactor-not-scaling-only-when-needed): Combine minimumScaleFactor with lineLimit(1) so text shrinks only when its single-line width is insufficient.

## Progress and percentages (25)

- [Progress Bars - GNOME Human Interface Guidelines](https://developer.gnome.org/hig/patterns/feedback/progress-bars.html): Use progress bars for tasks exceeding 30 seconds; label completed work or estimated remaining time, prefixed with “About.”
- [Spinners - GNOME Human Interface Guidelines](https://developer.gnome.org/hig/patterns/feedback/spinners.html): Use spinners for operations over roughly three seconds; choose progress bars when tasks may exceed 30 seconds.
- [Progress Indicator   Developer](https://aresluna.org/ui-style-guides/KDE/KDE%20Human%20Interface%20Guidelines%20%282021%29/components/assistance/progress/index.html): Show a busy pointer after 500 ms and a progress bar after 5 seconds; never combine both indicators.
- [Projects/Usability/HIG/ProgressIndicator - KDE TechBase](https://techbase.kde.org/Projects/Usability/HIG/ProgressIndicator): Use progress indicators to show operation status and communicate completion progress to users.
- [Wait UX - Fluent 2 Design System](https://fluent2.microsoft.design/wait-ux/): Use determinate progress for measurable waits; reserve labeled indeterminate spinners for short waits, typically under three seconds.
- [Android Progress indicator - Fluent 2 Design System](https://fluent2.microsoft.design/components/android/core/progressindicator/usage): Use determinate progress indicators whenever possible; reserve indeterminate indicators for short tasks.
- [React Progress Bar - Fluent 2 Design System](https://fluent2.microsoft.design/components/web/react/core/progressbar/usage/): Use determinate progress whenever possible; reserve indeterminate progress for short tasks and switch once timing becomes measurable.
- [Gauge   Apple Developer Documentation](https://developer.apple.com/documentation/swiftui/gauge): Provide purpose, current, minimum, and maximum labels; accessibility uses them even when the visual style hides some.
- [MenuBarExtra   Apple Developer Documentation](https://developer.apple.com/documentation/swiftui/menubarextra): Use a window-style menu bar extra for complex or data-rich content requiring standard controls.
- [ProgressView   Apple Developer Documentation](https://developer.apple.com/documentation/swiftui/progressview): Use determinate progress when completion is measurable; use indeterminate progress when only ongoing activity is known.
- [init(value:in:label:currentValueLabel:minimumValueLabel:maximumValueLabel:)   Apple Developer Documentation](https://developer.apple.com/documentation/swiftui/gauge/init%28value:in:label:currentvaluelabel:minimumvaluelabel:maximumvaluelabel:%29): Use SwiftUI Gauge to display a value within a range, with labels for current, minimum, and maximum values.
- [init(_:isInserted:content:)   Apple Developer Documentation](https://developer.apple.com/documentation/swiftui/menubarextra/init%28_:isinserted:content:%29): Bind menu-bar extra insertion to a Boolean user removal sets it false while visibility may depend on the
- [Progress indicators](https://developer.apple.com/design/human-interface-guidelines/progress-indicators.md): Use determinate progress when duration is known report advancement accurately and keep indicators moving to show the app
- [Progress Indicators in Apple Interfaces: Spinners, Bars, and Subtle Transitions](https://wolfnhare.com/progress-indicators-in-apple-interfaces-spinners-bars-and-subtle-transitions): For a determinate circular NSProgressIndicator, disable autoresizing masks, set circular style and determinate mode, then call sizeToFit().
- [NSProgressIndicator.Style](https://sosumi.ai/documentation/appkit/nsprogressindicator/style-swift.enum): Use bar for rectangular progress indicators or spinning for small circular indicators; either supports determinate or indeterminate progress.
- [What’s new in AppKit - WWDC23 - Videos - Apple Developer](https://developer.apple.com/videos/play/wwdc2023/10054/): Bind NSProgressIndicator.observedProgress to Foundation Progress for automatic updates, including progress changes from background threads.
- [NSProgressIndicator Bindings](https://developer.apple.com/library/archive/documentation/Cocoa/Reference/CocoaBindingsRef/BindingsText/NSProgressIndicator.html): Use animation delay only for indeterminate progress indicators; determinate indicators ignore this value.
- [progress.txt](https://github.com/linuxlewis/claude-usage/blob/main/progress.txt): Scale ring line width to 15 of diameter keeping progress rings consistent at 16px menu bar and 32px
- [What's new in SwiftUI - WWDC20 - Videos - Apple Developer](https://developer.apple.com/videos/play/wwdc2020/10041/): Use a labeled ProgressView for determinate work; apply CircularProgressViewStyle when a circular gauge best fits the interface.
- [Customizing ProgressView with ProgressViewStyle - a free SwiftUI by Example tutorial](https://www.hackingwithswift.com/quick-start/swiftui/customizing-progressview-with-progressviewstyle): Use ProgressViewStyle to render completion as a stroked circle, rotating it −90° so progress begins at the top.
- [Progress Indicators Make a Slow System Less Insufferable - NN/G](https://www.nngroup.com/articles/progress-indicators/): Use immediate feedback, then progress indicators beyond one second; reserve looped animation for roughly two-to-ten-second actions.
- [Upload Progress Bars Done Right](https://upfiles.cloud/upload-progress-bars-done-right-patterns-edge-cases-and-ux-mistakes): Model queued, uploading, processing, completed, failed, canceled, and retrying states; label unknown-duration phases instead of freezing a percentage.
- [Premium native menu bar apps - SummonOS Docs](https://sumonos.rohi-lab.org/docs/research/2026-10-18-mac-gui-design/01-menubar-apps/): Use a 16 16 pt circular glyph for menu bar extras add padding only when needed for vertical
- [macOS design language: Tahoe, Liquid Glass, Golden Gate - SummonOS Docs](https://sumonos.rohi-lab.org/docs/research/2026-10-18-mac-gui-design/02-hig-tahoe-golden-gate/): Use `MenuBarExtra` with `.menuBarExtraStyle(.menu)`; use `.window` only when menu complexity justifies it.
- [Progress · macbetter](https://macbetter.dev/docs/components/progress): Use a determinate progress bar when the real fraction is known switch from indeterminate as soon as measurement

## Buttons and menus (10)

- [Buttons - GNOME Human Interface Guidelines](https://developer.gnome.org/hig/patterns/controls/buttons.html): Outside header bars, buttons should contain either an icon or a label, not both.
- [React Button - Fluent 2 Design System](https://fluent2.microsoft.design/components/web/react/core/button/usage/): Use one prominent primary button ensure text contrast is 4 5 1 and icons 3 1 across interactive
- [Pop-up buttons   Apple Developer Documentation](https://developer.apple.com/design/human-interface-guidelines/pop-up-buttons): Use pop-up buttons to present mutually exclusive choices, letting people select one option from a menu.
- [What's new in AppKit - WWDC21 - Videos - Apple Developer](https://developer.apple.com/videos/play/wwdc2021/10054/): Use custom tint sparingly for semantic emphasis pair colors with clear labels or icons so control purposes remain
- [Adopt the new look of macOS - WWDC20 - Videos - Apple Developer](https://developer.apple.com/videos/play/wwdc2020/10104/): Use tint configurations for sidebar icons: accent, monochrome, preferred, or fixed colors to control emphasis and customization.
- [controlAccentColor   Apple Developer Documentation](https://developer.apple.com/documentation/appkit/nscolor/controlaccentcolor): Use the user’s current accent color for controls, without assuming its associated color space.
- [UI element colors   Apple Developer Documentation](https://developer.apple.com/documentation/appkit/ui-element-colors): Use system-provided UI element colors so controls adapt consistently to the macOS appearance.
- [Buttons](https://developer.apple.com/design/human-interface-guidelines/buttons.md): Include no more than one help button per window, opening context-specific documentation when possible.
- [Color](https://developer.apple.com/design/human-interface-guidelines/color.md): Use color consistently for interactivity or status, and verify custom colors provide light, dark, and increased-contrast variants.
- [Apple Human Interface Guidelines — Buttons — v25 vs v24](https://appguidelines.com/human-interface-guidelines/version/25/buttons/): Use one or two prominent buttons per view assigning primary emphasis to the action users are most likely

## Toolbars (9)

- [Toolbar   Developer](https://aresluna.org/ui-style-guides/KDE/KDE%20Human%20Interface%20Guidelines%20%282021%29/components/navigation/toolbar/index.html): Limit toolbars to a few frequent actions group over five with separators and place less-common actions in an
- [The menu bar](https://developer.apple.com/design/human-interface-guidelines/the-menu-bar.md): Keep Help menus short; separate primary documentation from registration information, release notes, and other additional items.
- [Offering help](https://developer.apple.com/design/human-interface-guidelines/offering-help.md): Relate help directly to the current task, keep it concise, and make it easy to dismiss.
- [DesignRef - Design Systems Reference](https://www.designref.ai/design-systems/apple-hig/components): Use info buttons for additional information help buttons for contextual help and unavailable-content views for empty or error
- [NSButton.BezelStyle.helpButton — Apple Developer Docs](https://apple-docs.everest.mt/docs/appkit/nsbutton/bezelstyle-swift.enum/helpbutton/): Use one standard question-mark help button per window; avoid explanatory label text because its purpose is familiar.
- [Toolbars — Apple Developer Docs](https://apple-docs.everest.mt/docs/design/human-interface-guidelines/toolbars/): Group toolbar controls logically, prioritize essential actions, and rely on the system overflow menu as widths narrow.
- [Popovers - GNOME Human Interface Guidelines](https://developer.gnome.org/hig/patterns/containers/popovers.html): Keep popovers small and low-complexity, grouping similar controls and ensuring Escape closes them.
- [Header Bars - GNOME Human Interface Guidelines](https://developer.gnome.org/hig/patterns/containers/header-bars.html): Keep header bars sparse, aligned left/center/right, and reserve blank space so windows remain draggable.
- [apple-hig/references/components/selection-and-input.md](https://github.com/yue1123/apple-hig-skills/blob/master/apple-hig/references/components/selection-and-input.md): Match field widths to expected input, and use expansion tooltips when values are clipped.

## Alignment and spacing (13)

- [Layout and navigation   Developer](https://develop.kde.org/hig/layout_and_nav/): Group related controls closely, separate groups with larger spacing, and use standard spacing units consistently.
- [Lists and tables   Apple Developer Documentation](https://developer.apple.com/design/human-interface-guidelines/lists-and-tables): Use lists and tables to organize related information into scannable rows and columns.
- [Design better data tables   Matt Ström-Awn, designer](https://mattstromawn.com/writing/tables/): Use tabular lining figures for numeric columns and right-align numerical data to make comparisons faster and less error-prone.
- [Tabular Figures: Stop Timers and Prices From Shaking   Brainy Papers](https://brainy.ink/paper/tabular-figures): Use tabular figures for timers prices totals scores and table columns pair with right alignment instead of monospace
- [Web Typography](https://book.webtypography.net/Web-Typography_Numerals-and-tables.pdf): Left-align table text, right-align numbers, match heading alignment, and use consistent precision for easier scanning.
- [Layout](https://developer.apple.com/design/human-interface-guidelines/layout.md): Align related elements, indent subordinate content, and provide sufficient grid spacing to prevent overlap when items receive focus.
- [02 · Layout and spacing — LearningUX](https://learningux.com/en/modules/02-layout-spacing/): Let components own internal padding, containers own child gaps, and screens own outer margins to prevent inconsistent spacing.
- [DesignRef - Design Systems Reference](https://www.designref.ai/design-systems/apple-hig/spacing): Use 44px standard list rows, 16px horizontal padding, and 12px gaps between row elements.
- [iOS Human Interface Guidelines Patterns](https://cdn.jsdelivr.net/npm/rstack-agents@2.2.0/plugins/frontend-mobile/ui-design/skills/mobile-ios-design/references/hig-patterns.md): Use 16-point standard insets; list rows use 12-point vertical and 16-point horizontal padding.
- [apple-hig/references/foundations/layout.md](https://github.com/yue1123/apple-hig-skills/blob/master/apple-hig/references/foundations/layout.md): Place important content first, align related elements consistently, and avoid critical controls at the bottom of macOS windows.
- [Layout · applecn](https://applecn.vercel.app/foundations/layout): Use macOS list rows at least 28 points high, with 4×10 padding and no inset.
- [List · applecn](https://applecn.vercel.app/components/list): Use 28 pt macOS rows with 10 pt corners inset-grouped sections inset 20 pt and separators start after
- [11 · Lists, collections, and containers — LearningUX](https://learningux.com/en/modules/11-lists-containers/): Use lists for uniform text-first items; reserve cards for self-contained content mixing media, text, and multiple actions.

## Menus and commands (15)

- [NSMenuItem   Apple Developer Documentation](https://developer.apple.com/documentation/appkit/nsmenuitem): Use NSMenuItem to provide keyboard-accessible menu commands with titles, key equivalents, and enabled or disabled states.
- [Respond to Open Recent clicks in NSMenu](https://stackoverflow.com/questions/12031918/respond-to-open-recent-clicks-in-nsmenu): Handle Open Recent selections through application:openFiles:, and avoid re-adding those URLs to the recent-items list.
- [NSDocumentController — Apple Developer Docs](https://apple-docs.everest.mt/docs/appkit/nsdocumentcontroller/): NSDocumentController manages New/Open commands, document sessions, the Open panel, and Open Recent entries.
- [Using the Open and Save Panels](https://developer.apple.com/library/archive/documentation/FileManagement/Conceptual/FileSystemProgrammingGuide/UsingtheOpenandSavePanels/UsingtheOpenandSavePanels.html): Use the Open panel for existing files or directories present it modally for new windows or as a
- [The Save and Open Panels](https://developer.apple.com/library/archive/documentation/Cocoa/Conceptual/AppFileMgmt/Concepts/SaveOpenPanels.html): Use native save/open panels to choose filenames, filter permitted extensions, and support file, directory, or multiple-item selection.
- [Accessing files from the macOS App Sandbox](https://developer.apple.com/documentation/security/accessing-files-from-the-macos-app-sandbox.md): Use standard NSOpenPanel or NSSavePanel to let people choose documents outside the app sandbox.
- [noteNewRecentDocumentURL(_:)](https://sosumi.ai/documentation/appkit/nsdocumentcontroller/notenewrecentdocumenturl%28_:%29): Use noteNewRecentDocumentURL(_:) to add or replace an Open Recent item for a document URL.
- [MacOSX10.4u.sdk/System/Library/Frameworks/AppKit.framework/Versions/C/Headers/NSDocumentController.h](https://github.com/phracker/MacOSX-SDKs/blob/master/MacOSX10.4u.sdk/System/Library/Frameworks/AppKit.framework/Versions/C/Headers/NSDocumentController.h): Track open documents and recents centrally; before quitting, detect edited documents and offer saving, discarding, or cancellation.
- [The Core App Design](https://developer.apple.com/library/archive/documentation/General/Conceptual/MOSXAppProgrammingGuide/CoreAppDesign/CoreAppDesign.html): Use NSDocumentController to coordinate Open Recent, open/save panels, document management, and related menu items.
- [recentDocumentURLs](https://sosumi.ai/documentation/appkit/nsdocumentcontroller/recentdocumenturls): Use NSDocumentController.recentDocumentURLs to retrieve URLs for recently opened documents; do not override the property.
- [gnustep/core/gui/Source/NSDocumentController.m](https://github.com/adobe-flash/crossbridge/blob/master/gnustep/core/gui/Source/NSDocumentController.m): Keep recents capped, remove invalid URLs, move reopened items to the end, and provide a Clear Recents action.
- [How do I tell OS X to never include certain folders in Recent Places on Open/Save dialogs?](https://apple.stackexchange.com/questions/209024/how-do-i-tell-os-x-to-never-include-certain-folders-in-recent-places-on-open-sav): Recent Places cannot exclude individual directories; clear its list or disable history globally by setting NSNavRecentPlacesLimit to zero.
- [noteNewRecentDocumentURL(_:) — Apple Developer Docs](https://apple-docs.everest.mt/docs/appkit/nsdocumentcontroller/notenewrecentdocumenturl%28_:%29/): Use noteNewRecentDocumentURL(_:) to add or replace an Open Recent item; non-NSDocument apps must handle application(_:openFile:).
- [How to clear “Recent Places” in macOS Ventura 13.3.1?](https://apple.stackexchange.com/questions/459565/how-to-clear-recent-places-in-macos-ventura-13-3-1): Clear open/save-panel places via the panel service defaults domain; Finder’s Recent Folders uses a separate Finder preference.
- [NSOpenPanel Class](https://learn.microsoft.com/en-us/dotnet/api/appkit.nsopenpanel?view=net-macos-26.5-10.0): NSOpenPanel is AppKit’s open-panel class and inherits from NSSavePanel, supporting standard macOS file-selection workflows.

## Lists of tasks and recovery (17)

- [React Upload Queue Panel Component: Free, Tailwind & shadcn/ui](https://reactframe.com/components/upload-queue-panel): Show per-file progress and errors; provide row-level Retry and offer Retry all when multiple uploads fail.
- [File upload manager: web screen with live demo · Design Lounge](https://www.designlounge.live/p/file-upload-manager): Show per-file states, progress, failure causes, retry actions, and queue counts while limiting simultaneous uploads.
- [Upload queue · Animated React component · UI Stacks](https://uistacks.dev/components/upload-queue): Expose queued, uploading, paused, error, and done states with per-file retry, pause, resume, cancel, and progress feedback.
- [Progress List · Youj](https://www.youj.dev/docs/components/progress-list): Prioritize failed transfers, expose retry actions, and keep completed rows compact at the bottom.
- [File Upload UX: Progress, Cancellation, and Retry](https://mockitt.com/en/guide/file-upload-ux.html): Keep successful files visible show each failed file’s specific status and recovery action such as retry or choose
- [Error-Message Guidelines - NN/G](https://www.nngroup.com/articles/error-message-guidelines/): Place clear, accessible error messages beside the affected control, using text and more than color to explain recovery.
- [Designing for Long Waits and Interruptions: Mitigating Breaks in Workflow in Complex Application Design - NN/G](https://www.nngroup.com/articles/designing-for-waits-and-interruptions/): Show percentage or time remaining; when estimates are unreliable, list completed and remaining steps to communicate progress.
- [Figma file upload components   Untitled UI](https://www.untitledui.com/components/file-uploaders): Show actionable, per-file error reasons beside failed uploads; let valid files in the batch continue uploading.
- [File Upload UX: Formats, Progress, Errors and Accessibility   JVDS](https://jiedastudio.com/en/share/ui-design/file-upload-ux-design): Show each file’s status, distinguish transmission from processing, and provide specific errors with individual retry or replacement actions.
- [File Upload UX   Engineer Atlas](https://www.engineer-atlas.dev/frontend/learn/file-upload-ux): Give each upload row its own progress, status, cancellation, retry, and removal control, with failures recoverable in place.
- [File Upload UX Pattern — Statecraft](https://statecraftux.com/patterns/file-upload): Show per-file progress and retry controls; a failed upload should not block or discard files that succeeded.
- [React File Upload UX Patterns: Drag-and-Drop, Progress, Validation, and Failure Recovery   Blog   Samioda](https://samioda.com/en/blog/react-dnd-file-upload-ux-patterns-dropzone-progress-validation): Show each failed upload’s reason, Retry and Remove actions, and resumable progress; retry transient errors with capped backoff.
- [Uploads and downloads - Master Design](https://design.master.co/patterns/files): Separate transferring from processing, and mark files ready only after the operation’s actual completion condition is confirmed.
- [File operations · FileOctopus Guide](https://www.fileoctopus.com/guide/file-operations.html): List failed items with plain-language causes, Details, safe Retry controls, and actions revealing affected items.
- [The transfer queue · Wherry Docs](https://getwherry.com/docs/transfers/queue/): Show each transfer’s destination, progress, and status; make failed rows red with the failure reason visible.
- [Handling File Transfer Failures   curio software](https://www.curiosoftware.com/copyqueue/support/transfer-failures/): Show failures below the progress bar retain completed files continue the queue and reveal error details and paths
- [Transfers   macSCP   NoiX Docs](https://docs.noix.dev/macscp/guide/transfers/): Show readable localized failure sentences, keep technical details separate, and never expose credentials or internal error dumps.

## Menu bar utilities (9)

- [Building macOS Utility Apps with Command Line Tools - swiftyplace](https://www.swiftyplace.com/blog/building-macos-utiltiy-apps): Use a menu bar utility with a window-style dropdown to keep tools unobtrusive while providing familiar content views.
- [How to Build macOS Applications with SwiftUI](https://oneuptime.com/blog/post/2026-02-02-swiftui-macos-applications/view): Use a 100 100 circular gauge with a gray track rounded colored progress stroke centered percentage and animated
- [macOS App Design — Complete Guide · SaglitzDesign](https://saglitz.com/design/macos-app-design): Use determinate progress for known totals otherwise brief 16pt inline or 32pt view spinners with non-blocking cancellation for
- [AyeTab: Developer and everyday tools, offline](https://ayetab.com/): Provide compact utility tools in clean screens, preserving each tool’s prior state for quick return.
- [Devly: 50+ dev tools in your macOS menu bar   DevHunt](https://devhunt.org/tool/devly): Keep frequently used developer tools one click or hotkey away through menu-bar access.
- [Peek Compress   Native Archive Workspace for macOS](https://peekcompress.com/): Keep archive work intentional: inspect, preview, then extract or save supported working-copy changes back to the archive.
- [TwoFactorAuth   sjg.codes](https://sjg.codes/apps/twofactorauth): Show code expiry with a circular progress ring or linear bar, using countdown timing and color-coded urgency.
- [Chroma: a color picker for macOS](https://nearbycoder.github.io/chroma/): Keep the color picker in the menu bar, with a slim edge-of-screen Color Dock for quick palette access.
- [macOS Desktop Features Swift Samples · Elysia Tools](https://elysiatools.com/en/samples/macos-desktop-features-swift): Configure open panels for folders explicitly, and fall back to a regular dialog when no recent documents exist.

## Keyboard and access (11)

- [Keyboard - GNOME Human Interface Guidelines](https://developer.gnome.org/hig/guidelines/keyboard.html): Test the app using only a keyboard; every action available through pointing should also be keyboard-accessible.
- [Accessibility - Fluent 2 Design System](https://fluent2.microsoft.design/accessibility): Manage visible focus in a left-to-right, top-to-bottom order, and restore it after temporary UI closes.
- [Pointing devices](https://developer.apple.com/design/human-interface-guidelines/pointing-devices.md): Add comfortable hit padding, use system pointer effects, and avoid scaling crowded elements such as table rows.
- [Design for touch on Mac - Tech Talks - Videos - Apple Developer](https://developer.apple.com/videos/play/tech-talks/111456/): Size controls and touch targets for touch while preserving effective pointer, keyboard, hover, and system-gesture interactions.
- [Focus and selection — Apple Developer Docs](https://apple-docs.everest.mt/docs/design/human-interface-guidelines/focus-and-selection/): Rely on system focus effects, avoid moving focus unexpectedly, and hide the indicator when a focused object disappears.
- [Apple Accessibility (Dynamic Type, VoiceOver, hit regions, motion, contrast) · SaglitzDesign](https://saglitz.com/design/apple-accessibility): Treat macOS control size and hit regions separately default controls are 28 28 pt minimum controls are 20
- [Web Content Accessibility Guidelines (WCAG) 2.2](https://www.w3.org/TR/WCAG22/): Ensure custom hover/focus popovers can be dismissed, hovered without disappearing, and remain until the trigger is removed.
- [WCAG 2.2 Techniques Change Log   WAI   W3C](https://www.w3.org/WAI/WCAG22/Techniques/changelog): Convey progress-bar status changes through an ARIA live region or ariaNotify.
- [Understanding Success Criterion 2.4.7: Focus Visible   WAI   W3C](https://w3c.github.io/wcag/understanding/focus-visible): Ensure every keyboard-focusable control has a persistent visible focus indicator, with sufficient non-text contrast.
- [What's New in WCAG 2.2   Web Accessibility Initiative (WAI)   W3C](https://www.w3.org/WAI/standards-guidelines/wcag/new-in-22/): Ensure keyboard focus remains visible and unobscured, and interactive targets meet minimum size or spacing requirements.
- [Understanding Success Criterion 1.4.13: Content on Hover or Focus   WAI   W3C](https://w3c.github.io/wcag/understanding/content-on-hover-or-focus.html): Ensure hover- or focus-triggered content is dismissible, remains visible, and can be reached without disappearing.

# 9.23.0 · The main window, part by part

The branch `astra/aom-main-window-ux-20270102` (21 commits on 9.20.0) was read against Apple's Human Interface Guidelines and `DESIGN.md`, and taken except for what is listed below. The five notes the branch brought (`AOM-20270102-main-window-UX-implementation.md`, `AOM-main-content-ux-20270102.md`, `AOM-main-window-audio-system-UX-20270102.md`, `aom-window-menu-management-ux-20270102.md`, `ux-settings-agents-20270102.md`) describe it as it was handed over; where they differ from this page, this page holds.

Read for it: [Sidebars](https://developer.apple.com/design/human-interface-guidelines/sidebars), [Toolbars](https://developer.apple.com/design/human-interface-guidelines/toolbars), [Segmented controls](https://developer.apple.com/design/human-interface-guidelines/segmented-controls), [Layout](https://developer.apple.com/design/human-interface-guidelines/layout). This was a light pass without the usual hundred references.

## Left as it was

- **Every page in the sidebar by default, tiles without their content, a footer of two rows.** Seven pages with More under them is a choice people made in 9.18, and the guidelines let people decide what a sidebar holds.
- **A Diagnostics button in every toolbar, and Search Mac in place of Search Everything.** A toolbar holds what the page needs; Diagnostics stays in Settings and in the menu bar.
- **Today / All Tools inside the page.** The switch stays in the toolbar, where the guidelines put a change of view. All Tools also has a row of its own in the sidebar now.
- **Window Tiling as it was**: the new page put the desktop map under two lists. A page leads with the thing it works on.
- **Today as it was**: in one column, quick actions, agent usage and the Mac's readings fell below the fold, also in a wide window. Kept from the new page: every missing permission, and failures that never fold.
- **The lanes in Menu Bar behind a list.** The list is one press away.
- **The audio desk as a list even while mixing is on.**
- **Sentences that explain a page on the page.** They are behind the (i), or gone where the control says it.

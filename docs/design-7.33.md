# AOM 7.33 — the design systems agents use for UI, applied

Request (2026-12-01): find the design system that AI agents use when they change a UI — "the most popular skill,
MCP or plugin" — install it, use it to plan AOM's design improvements, and ship them.

## 1. What agents use for UI work (checked 2026-12-01)

| System | What it is | Popularity | Used here |
|---|---|---|---|
| **UI UX Pro Max** (`nextlevelbuilder/ui-ux-pro-max-skill`) | Agent skill: searchable local database (styles, palettes, fonts, 141 UX guidelines, 23 stacks incl. SwiftUI) and a pre-delivery checklist | 156.7k GitHub stars, the most-starred dedicated UI skill | **Installed** as a Claude Code plugin (`ui-ux-pro-max@ui-ux-pro-max-skill` 2.15.0, user scope); its SwiftUI stack rules, UX domain and `references/pro-rules.md` checklist drove this pass |
| Impeccable (`pbakaus/impeccable`) | Design vocabulary and commands for frontend work | 119.9k stars | Read; web-specific, not installed |
| Anthropic `frontend-design` (`anthropics/skills`, 203k stars for the whole repo) | Official skill: deliberate choices, the "AI-generated" tells | — | Its tells list (middle-dot meta strings, "Word — fragment" labels, identical card kits) used in 7.32.3 |
| OpenAI `build-macos-apps` plugin (Codex) | `liquid-glass`, `swiftui-patterns`, `view-refactor` skills | 8.5k stars (`openai/plugins`) | Rules: system glass first, tint only for meaning, Mail-like sidebar rows |
| `hig42-design` | Measured macOS 26/27 HIG values for agents | new | Rules: macOS Headline is Bold 13, ≤2 prominent buttons, contrast of system colours as small text |
| Wiki `03-Skills/apple-design` | The user's own skill (WWDC fluid interfaces, eight principles) | — | Simplicity, craft, feedback rules |

UI UX Pro Max's `--design-system` mode suggested a web landing page (Inter, a teal palette, a product-demo hero).
The skill itself says to check fit before applying a result; a native Mac utility keeps the system font and
semantic colours (hig42-design and Apple's HIG say the same), so that part was not adopted. Its SwiftUI and UX
rules were.

## 2. Applied in 7.33 (each checked in code; `DesignSystemRulesTests` holds them)

| Rule (source) | Found in AOM | Change |
|---|---|---|
| One icon style per hierarchy level (UI UX Pro Max, *Filled vs outline discipline*) | The sidebar mixed filled and outline glyphs | Outline glyphs throughout, as Finder and Mail draw a sidebar (`AOMIdentity.outlineSymbol`) |
| No emoji as icons (UI UX Pro Max *Visual Quality*; hig42 *template menu bar images*) | "⏳ 3" in the menu bar title (a colour emoji on every background), "🔒" before hidden secrets, "✓" appended to menu titles | An hourglass symbol and the count drawn into the template icon; a lock symbol on the clipboard row; menus mark the current battery limit, sound device and menu bar preset with the system checkmark (`Toggle`) |
| No fixed font sizes, support text styles (UI UX Pro Max SwiftUI, severity High) | 114 `.system(size:)` literals that equal a macOS text style's size | Written as that style (`.body`, `.callout`, `.subheadline`, `.caption`, `.title3`, …): identical size today, follows the system's text-size settings |
| Text contrast ≥ 4.5:1 (UI UX Pro Max priority 1; hig42: system green is 2.2:1, blue 3.5:1 as small text) | The overdrive volume figure in amber (#F59E0B, about 2.1:1), "Saved", warning and error lines in raw system colours | The `*Text` tokens (`warningText`, `successText`, `dangerText`) |
| Say a state once (apple-design *Simplicity*; frontend-design "each written element does one job") | "On"/"Off" under Text Actions rows beside their switch; Workspace tiles reading "Off" twice; "today" under each figure of Focus's Today section | Removed |
| Tint only for meaning (OpenAI `liquid-glass`; AOM's own "controls never take a module hue") | Capture's mode buttons and Automation's selected scope icon in the module hue; sparkles on a non-AI button | Neutral icons (Record keeps red); a tray symbol for New Menu Bar Items |
| Template chrome (frontend-design, 7.32.3) | Page and status lines built as "A · B" or "Word — fragment" | Plain phrases; chips show "Name 12" |

## 3. Checked and already fine

- Reduced motion: only two animations bypass the motion tokens (a button's hover and press fade, colour only).
- Labels for icon buttons and decorative icons hidden from VoiceOver: `AOMIconButton` and `AOMAppIcon` already do it.
- Glass only on the functional layer: content cards are opaque; the launcher and menu bar panels are floating chrome.

## 4. Not done (next passes)

- About 500 more middle-dot strings, mostly launcher subtitles and list metadata (Apple uses "·" in metadata
  lines, so these need a case-by-case read, not a blind replace).
- 68 font sizes that match no text style (11.5, 12.5, 14, 9, …), mostly in the launcher and menu bar craft views.
- Settings' `HubRowShell` onto `AOMSettingRow`; one hover modifier; the launcher keycap (from 7.32.2 §7).

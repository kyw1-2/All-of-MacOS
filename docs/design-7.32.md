# AOM 7.32 — Character: less generated, less stiff

Request (2026-11-30): reflect every app design spec on Oracle and the specs of well-known commercial apps (Exa) so
AOM loses its "AI look" and the monotonous, stiff feel.

Sources:
- **Oracle**: about 60 AOM design/UI documents and 22 report files inventoried, about 40 read in full or by section
  (`/home/ubuntu/aom-7.21.0/docs/*`, `/data/work/aom-7.29.2/docs/*`, `/data/work/rea/aom-ux-20261117/report/*`,
  `/home/ubuntu/aom-killer-20261126/report/*`, bundle design notes under `/data/re/`). The extracts stay off this
  public repository (they quote third-party material).
- **Exa**: 157 URLs (6 fetched in full, the rest read as search extracts): AI-generated UI critiques, Linear,
  Raycast, Things 3, Rogue Amoeba (SoundSource 6, Audio Hijack 4), iStat Menus 7, CleanShot X, Bartender, Loop,
  Moom, Timing, Fantastical, Craft, Panic, settings-page teardowns, dashboard guides. Only the findings and the
  URLs that support a change are cited here.

## 1. Diagnosis (13 pages on one contact sheet, 7.30)

- Every page is the same skeleton: grey canvas, white cards, rows of icon + title + subtitle + switch.
- Headlines repeat one sentence shape ("Window Tiling is off", "App audio is off", "Text Actions is off", "Files is
  off").
- Almost no colour but the switches' blue; 7.30's neutral pass made the monotony more visible.
- Only Capture (thumbnails), Window Tiling (display), Activity (chart) and Focus (timer) show their subject.
- The AI-look tells the research lists, as they appear in AOM: middle-dot meta strings (370 literals, "15 items · 2
  pinboards · 10 pinned"), an icon on every row, one card style everywhere, a hairline between every row, no type
  opinion, no subject-specific visual.
- The 7.22 ledger planned page archetypes (Board, Studio, Instrument, Flow, Form); `AOMPageArchetype` only set a width.

The two source sets pull in different directions. Oracle's own specs ask for restraint (system chrome, colour only to
mark a tool, ≤ 8 coloured marks per view, no tinted cards, hierarchy by weight), and taken to the limit that produced
the grey sameness. The same specs name a signature per page that was never drawn (System Tools as an instrument,
Clipboard as a board). Exa's sources say the cure for the generated look is the subject itself: real data, a type
opinion, fewer template signs. 7.32 keeps the chrome quiet and puts the character in the content.

## 2. What changed

| Change | Sources |
|---|---|
| **A type opinion**: the page's focal line, Workspace's title and every figure (metrics, gauge values, focal numbers) are set in SF Pro Rounded (the system's own second design, as in Reminders' list titles and Fitness); body text stays SF Pro; weight, never bold. | Exa: "mean-of-corpus typography" as the first AI tell (mania.design, superdesign.dev, laithjunaidy.com); Craft's four system font designs; Notion Calendar's display-scale contrast. Oracle: one 22 pt focal title per page, hierarchy by weight (`design-4.0-slim.md`, `design-7.30.md`) |
| **Workspace tiles show their week**: Automation (runs), Capture (captures) and Clipboard (copies) draw the last 7 days as a line in the tool's hue with an end dot, from real history; a quiet week is a faint flat line. Figures in rounded numerals | Exa: a sparkline beside each KPI, endpoint dot, wide and short (intelligentgraphicandcode.com); Timing's day timeline; Fantastical's heat map. Oracle: hue marks which tool, at most a handful of coloured marks per view (`design-overhaul-plan-20261116.md` 4-D) |
| **System Tools reads as an instrument**: Processor, Memory and Startup Disk as rings with rounded values, and the processor's last minute as a line, before the figures strip. Memory takes macOS's pressure colour, not its fill. The page's archetype is Instrument | Oracle: killer report §5.4 (three gauges, a 60 s sparkline, then the list), killer §5.3 archetypes. Exa: iStat Menus 7 history graphs, Audio Hijack's on-face meters, bright colour only for live |
| **Phrases instead of middle-dot meta** on page headers and summaries: "15 items, 2 pinboards, and 10 pinned"; tile status lines read "3 on, last ran 2 min ago" (`AOMMeta.phrase`, `ListFormatter`) | Exa: Anthropic's frontend-design skill names middle-dot meta strings and template chrome as tells; Oracle writing rules (`design-3.4.0.md` b.13) |
| **Structure felt, not seen**: row dividers at half the system separator, full strength with Increase Contrast | Linear 2026 ("structure should be felt not seen", fewer and softer separators); Oracle `design-overhaul-20261024.md` |
| **Archetypes follow the reports**: Clipboard is a Board (Oracle `1.1.2-paste-cleanshot-uiux.md`), System Tools an Instrument (killer §5.4) | Oracle |

Kept from 7.30: the neutral chrome, the system-accent sidebar, the tool-window scaffold, colour only with meaning.

## 3. Not done in 7.32 (next passes, in order)

1. Audio as a SoundSource-style ControlBoard with on-face level meters (needs per-app levels from the taps).
2. Automation's three panes with numbered step badges (Oracle `design-7.17-workbench2.md` D12).
3. Fewer decorative row icons on settings pages (NN/g, Linear 2026): needs a per-page call, since some icons carry
   meaning (Text Actions' list shows the bar's own icons).
4. Live previews of choices in Settings (Appearance as small previews; Docktor, settings teardowns).
5. The remaining middle-dot strings in rows and the launcher (row details, where they are the platform's meta form).
6. Motion event table enforcement (`withAnimation` count) and density tiers (open since 7.30).

# AOM 9.5 — UI references

Nearly everything in 9.5 stands in places that were there before: rows in Settings, sections in System Tools, lines in a
menu, commands in the launcher. They follow DESIGN.md and the 9.0 and 9.3 references
([9.0](AOM-9.0-UI-References.md), [9.3](AOM-9.3-UI-References.md)), which count well over a hundred.

New to look at is one thing: the limits of the coding agents in the menu bar panel. These apps were looked at for it, for
layout and words only. No code was taken from any of them.

| Source | What it does | For AOM |
| --- | --- | --- |
| [QuotaBar](https://github.com/lucaisgrowing/QuotaBar) | Several agents, one below the other | One group for each agent, its limits side by side |
| [Mimir](https://github.com/erayendes/mimir/releases/tag/v2.0) | Percentages in the menu bar and a panel | The figure is read first, so it is as large as the ring allows |
| [TokenEater](https://github.com/AThevon/TokenEater) | Rings for the session and the week | A ring for each limit, with its period under it |
| [aitokenusage](https://github.com/jcoulaud/aitokenusage) | Used share and when it begins anew | The time it begins anew is said in words |
| [ai-usage-menu](https://github.com/navbuildz/ai-usage-menu) | A menu with one line for each limit | Not taken: a line needs reading, a ring is seen |
| [aiusagebar](https://github.com/laidick/aiusagebar) | Bars that change colour | Colour only near the limit, as `AOMRing` does everywhere |
| [limitbar](https://github.com/CoderAI-dev/limitbar) | What is left, not what is used | Not taken: all of AOM's rings show what is used |
| [llmactivity](https://github.com/Chocksy/llmactivity) | Activity over days | Not taken: Recap has it |

What they do with sign-ins was not taken either: some read tokens or browser cookies. AOM asks each agent's own command.

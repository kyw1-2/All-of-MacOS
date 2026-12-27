# AOM 9.6.1 follow-up · Now and Today

This review used vendor product information, support articles and search excerpts for 55 commercial apps, including subscription and freemium products. The 109 links include other platforms and older editions where they illustrate a choice. The last column records the design judgement for AOM. These are patterns considered during review, including existing behaviours to keep. Only AOM was inspected running locally.

## Decisions

- **Now** keeps keyboard entry first, followed by the forecast and agenda in one group. Opening AOM has a name and a stable position across all three pages. The engine switch remains in the footer.
- **Readings** use one line for agents and one for the Mac. A selected agent keeps its background while details are open. A change to forecast height requests a panel resize even when the number of events stays the same.
- **Today** leads with the date and pending actions. Quick actions and system readings share a surface. On a busy day in a wide window the agenda leads and usage sits with recent activity. On a quiet day usage can occupy the leading space. Narrow layouts wrap session buttons and give a request its own row.
- **Appearance** uses the native segmented picker, system type, AOM semantic inks and the existing radius steps. The light panel needs a fine edge where the desktop behind it is white. Increased contrast retains a stronger edge. The motion setting applies to panel presses and activity disclosure.


## Quick entry and menu utilities

| App | Vendor references | AOM decision |
| --- | --- | --- |
| Raycast | [Action Panel · Raycast Manual](https://manual.raycast.com/action-panel) · [Keyboard Shortcuts · Raycast Manual](https://manual.raycast.com/keyboard-shortcuts) | Show the Return hint inside command entry and preserve the existing submit action. |
| Alfred | [Clipboard History - Features - Alfred Help and Support](https://www.alfredapp.com/help/features/clipboard/) · [Use Alfred History to Unburden Your Brain - Alfred Blog](https://www.alfredapp.com/blog/tips-and-tricks/alfred-history-unburden-your-brain/) | Keep clipboard history a labeled shortcut, separate from typed search. |
| 1Password | [Get to know Quick Access · 1Password Support](https://support.1password.com/quick-access/) · [Use Universal Autofill in apps and browsers on your Mac · 1Password Support](https://support.1password.com/mac-universal-autofill/) | Make the path from quick access to the full window explicit. |
| CleanShot X | [CleanShot X – All Features](https://cleanshot.com/features) · [CleanShot X – Screenshots](https://cleanshot.com/screenshots) | Keep area capture one press away and preserve the delay that clears the panel. |
| Paste | [Organize with Pinboards — Paste Help](https://pasteapp.io/help/organize-with-pinboards) · [Paste — Clipboard Manager for Mac, iPhone & iPad](https://pasteapp.io/) | Preserve the user's pinned order in the quick action group. |
| Bartender | [Bartender 6 - Take control of your Menu bar](https://www.macbartender.com/Bartender6/) · [Bartender 3 and the Bartender Bar · Bartender Blog](https://www.macbartender.com/blog/bartender-3-bartender-bar/) | Use spare width in the existing page switch row before adding another toolbar. |
| iStat Menus | [iStat Menus](https://bjango.com/mac/istatmenus/) · [Global settings](https://diagnostics.bjango.com/help/istatmenus6/global/) | Read the system values across a single line with distinct hit areas. |
| CleanMyMac | [Use the CleanMyMac Menu for Mac insights](https://macpaw.com/support/cleanmymac/knowledgebase/cleanmymac-menu) · [Free up memory with the CleanMyMac Menu](https://macpaw.com/support/cleanmymac/knowledgebase/check-and-free-ram) | Retain a direct route from each Mac reading to its detailed view. |
| SoundSource | [Rogue Amoeba · SoundSource Manual — Menu Bar Controls](https://www.rogueamoeba.com/support/manuals/soundsource/?page=menu-bar-controls) · [Rogue Amoeba · SoundSource: What's New in Version 6!](https://rogueamoeba.com/soundsource/whatsnew.php) | Separate the persistent engine switch from the actions that open another window. |
| BetterTouchTool | [Custom Menubar Status Items · BetterTouchTool Documentation](https://docs.folivora.ai/docs/other-triggers/statusbar-items/) · [BetterTouchTool — Great Tools for your Mac](https://folivora.ai/download) | Keep Tools and its configurable icons distinct from Now. |

## The day and its appointments

| App | Vendor references | AOM decision |
| --- | --- | --- |
| Dato | [Menu Bar Apps — Sindre Sorhus](https://sindresorhus.com/apps/menu-bar) · [How to Show the Date in the Mac Menu Bar](https://sindresorhus.com/guides/show-date-menu-bar-mac) | Place calendar context directly below the command field. |
| Fantastical | [Flexibits · Fantastical for Mac Help · Calendar Views](https://flexibits.com/fantastical/help/calendar-views) · [Mini Window, Big Productivity · Flexibits](https://flexibits.com/blog/2022/04/mini-window-big-productivity-getting-the-most-from-fantastical-for-macs-mini-window/) | Keep quick entry and upcoming events together in the small window. |
| Things 3 | [An In-Depth Look at Today, Upcoming, Anytime, and Someday - Things Support](https://culturedcode.com/things/support/articles/4001304/) · [Connecting Your Calendars - Things Support](https://culturedcode.com/things/support/articles/2803583/) | Bring scheduled work into the leading column on busy days. |
| Todoist | [Plan your day with the Today view](https://www.todoist.com/help/todoist/get-started/plan-your-day-with-the-today-view-UVUXaiSs) · [Plan your week with the Upcoming view](https://www.todoist.com/help/todoist/get-started/plan-your-week-with-the-upcoming-view-OKOg1mR8) | Group the day's pending decisions above static tools. |
| TickTick | [Calendar](https://help.ticktick.com/articles/7055782166172532736) · [Beginner's Guide](https://help.ticktick.com/articles/7054286604315131904) | Preserve a compact agenda even when several events coincide. |
| OmniFocus | [OmniFocus for the Web Adds Forecast View - The Omni Group](https://www.omnigroup.com/blog/omnifocus-for-the-web-forecast) · [Perspectives - OmniFocus 4 Reference Manual](https://support.omnigroup.com/documentation/omnifocus/universal/4.3.3/en/perspectives/) | Show a short forecast of work with a count on the disclosure. |
| BusyCal | [BusyCal Menu App · BusyMac](https://www.busymac.com/docs/busycal/70606-busycal-menu/) · [What does the BusyCal Menu app do? · BusyCal & BusyContacts](https://www.busymac.com/docs/faqs/98954-what-does-the-busycal-menu-app-do/) | Keep the optional month available below the immediate agenda. |
| Notion Calendar | [Notion Calendar settings · Notion Help](https://www.notion.com/help/notion-calendar-settings) · [Notion Calendar keyboard shortcuts · Notion Help](https://www.notion.com/help/notion-calendar-keyboard-shortcuts) | Make the next event actionable from the menu bar. |
| Sunsama | [Focus Mode — Sunsama User Manual](https://help.sunsama.com/docs/usage-guides/focus-mode/) · [Today view · Sunsama Changelog](https://roadmap.sunsama.com/changelog/today-view) | Keep the active Focus control beside the current work. |
| Motion | [Reference: Tasks · Help Center](https://www.usemotion.com/help/project-management/task/reference-tasks) · [AI Calendar That Works Like a $100K Personal Assistant · Motion](https://www.usemotion.com/features/ai-calendar) | Separate timed events from the activity that already happened. |

## Navigation and grouping

| App | Vendor references | AOM decision |
| --- | --- | --- |
| Linear | [Favorites – Linear Docs](https://linear.app/docs/favorites) · [Custom Views – Linear Docs](https://linear.app/docs/custom-views) | Keep favorite destinations visible when the detail view changes. |
| Notion | [Navigate Notion with the sidebar · Notion Help](https://www.notion.com/help/navigate-with-the-sidebar) · [Intro to workspaces in Notion · Notion Help](https://www.notion.com/help/intro-to-workspaces) | Retain conditional sections and avoid an extra always-visible heading. |
| Slack | [Organize your sidebar with custom sections · Slack](https://slack.com/help/articles/360043207674-Organize-your-sidebar-with-custom-sections) · [Adjust your sidebar preferences · Slack](https://slack.com/help/articles/212596808-Adjust-your-sidebar-preferences) | Preserve custom navigation groups and their collapsed state. |
| Asana | [Navigate Asana: sidebar, views & shortcuts · Help Center](https://help.asana.com/s/article/navigating-asana) · [Navigating Asana](https://help.asana.com/s/article/navigating-asana-video) | Keep page names legible in the sidebar while scanning detail content. |
| Trello | [Table view · Trello · Atlassian Support](https://support.atlassian.com/trello/docs/single-board-table-view/) · [Your Trello home page · Trello · Atlassian Support](https://support.atlassian.com/trello/docs/the-home-page/) | Use shared time and title columns for the agenda and activity log. |
| ClickUp | [Favorites – ClickUp Help](https://help.clickup.com/hc/en-us/articles/6308862167575-Favorites) · [Create custom Home Sidebar sections – ClickUp Help](https://help.clickup.com/hc/en-us/articles/32855333466903-Create-custom-Home-Sidebar-sections) | Keep the launcher's explicit shortcut at the top of the sidebar. |
| Airtable | [Airtable interface layout: Dashboard](https://support.airtable.com/articles/5415824889-airtable-interface-layout-dashboard) · [Airtable interface layout: Overview](https://support.airtable.com/articles/8961492433-Airtable-interface-layout%3A-Overview) | Pair related data by purpose, with one shared area for actions and readings. |
| Jira | [Introduction to Jira’s Navigation · Atlassian](https://www.atlassian.com/software/jira/guides/navigation/overview) · [What is the new navigation in Jira? · Jira Cloud · Atlassian Support](https://support.atlassian.com/jira-software-cloud/docs/what-is-the-new-navigation-in-jira/) | Keep the same sidebar when changing work areas. |
| Monday.com | [The favorites section – Support](https://support.monday.com/hc/en-us/articles/360009142179-The-favorites-section) · [How to find content in your account – Support](https://support.monday.com/hc/en-us/articles/26674562012050-How-to-find-content-in-your-account) | Keep favorites and transient status values visually distinct. |

## Libraries and saved work

| App | Vendor references | AOM decision |
| --- | --- | --- |
| Bear | [Pin notes and tags](https://bear.app/faq/pin-notes-and-tags/) · [About the Sidebar in Bear](https://bear.app/faq/about-the-sidebar-in-bear/) | Preserve pinned rows above their working groups. |
| Craft | [Calendar view - Craft Help Center](https://support.craft.do/en/plan-and-do/calendar) · [Keyboard Shortcuts - Craft Help Center](https://support.craft.do/en/introduction/shortcuts) | Use a single prominent date to orient the whole view. |
| Ulysses | [Ulysses’ Library - Ulysses](https://help.ulysses.app/en_US/ulysses-library) · [Customize Your Toolbar - Ulysses](https://help.ulysses.app/en_US/dive-into-editing/customize-your-toolbar) | Keep navigation separate from the local action strip. |
| Evernote | [Sidebar and Navbar Overview – Evernote Help & Learning](https://help.evernote.com/hc/en-us/articles/221189627-Sidebar-and-Navbar-Overview) · [Create shortcuts – Evernote Help & Learning](https://help.evernote.com/hc/en-us/articles/209004637-Create-shortcuts) | Leave frequent actions one click away when the list grows. |
| Day One | [Journal views in Day One for macOS](https://dayoneapp.com/guides/tips-and-tutorials/journal-views-in-day-one-for-macos/) · [Getting Started with Day One on the Web](https://dayoneapp.com/guides/day-one-on-the-web/getting-started-on-the-web/) | Retain the chronological order of the day ruler. |
| Goodnotes | [Use Favorites and bookmarks in Goodnotes – Goodnotes Support](https://support.goodnotes.com/hc/en-us/articles/7353727934095-Use-Favorites-and-bookmarks-in-Goodnotes) · [Use the Sidebar to navigate your document – Goodnotes Support](https://support.goodnotes.com/hc/en-us/articles/9497798035983-Use-the-Sidebar-to-navigate-your-document) | Preserve separate controls for visiting a page and choosing favorites. |

## Sync status

| App | Vendor references | AOM decision |
| --- | --- | --- |
| Dropbox | [Find the Dropbox icon in your taskbar or menu bar - Dropbox Help](https://help.dropbox.com/installs/dropbox-icon-in-taskbar) · [Activity, notifications, and recent history lists - Dropbox Help](https://help.dropbox.com/organize/recents-overview?fallback=true) | Distinguish recent activity from current device status. |
| Google Drive | [Install Drive for desktop - Google Workspace Learning Center](https://support.google.com/a/users/answer/13022292?hl=en) · [Use Google Drive for desktop - Google Drive Help](https://support.google.com/drive/answer/10838124?co=GENIE.Platform%3DDesktop) | Keep a labeled route from a menu utility to its main app. |
| OneDrive | [What do the OneDrive icons mean? · Microsoft Support](https://support.microsoft.com/en-au/onedrive/what-do-the-onedrive-icons-mean) · [Work with synced files in File Explorer · Microsoft Support](https://support.microsoft.com/en-us/sharepoint/sync/work-with-synced-files-in-file-explorer) | Pair each device symbol with text describing its state. |

## Work areas and inspectors

| App | Vendor references | AOM decision |
| --- | --- | --- |
| Figma | [Explore the navigation bar and left sidebar – Figma Learn - Help Center](https://help.figma.com/hc/en-us/articles/360039831974-Explore-the-navigation-bar-and-left-sidebar) · [Hide or minimize the UI – Figma Learn - Help Center](https://help.figma.com/hc/en-us/articles/41414918021271-Hide-or-minimize-the-UI) | Keep navigation anchored when the content reorganizes. |
| Sketch | [Inspect · Sketch](https://www.sketch.com/docs/developer-handoff/inspect/) · [Web layer list and inspector improvements · Sketch](https://www.sketch.com/changelog/web-layer-list-and-inspector-improvements/) | Mark the agent whose details are being inspected. |
| Adobe Lightroom | [Workspace basics in Lightroom Classic](https://helpx.adobe.com/lightroom-classic/desktop/workspace/workspace-basics.html) · [Workspace overview in Lightroom on mobile](https://helpx.adobe.com/lightroom/mobile/get-started/workspace-overview.html) | Group operations by the work in progress. |
| Adobe Photoshop | [Use Contextual Task Bar in Photoshop](https://helpx.adobe.com/photoshop/desktop/get-started/learn-the-basics/boost-workflows-with-the-contextual-task-bar.html) · [Photoshop workspace overview](https://helpx.adobe.com/photoshop/desktop/get-started/learn-the-basics/workspace-overview.html) | Keep the chosen ring adjacent to the expanded controls. |
| Canva | [Get to know the glowed up editor and homepage - Canva Help Center](https://www.canva.com/help/glow-up/) · [Customizing templates - Canva Design School](https://www.canva.com/design-school/resources/using-and-customizing-templates/) | Change local actions according to the selected item. |
| Final Cut Pro | [Arrange the main window in Final Cut Pro for Mac - Apple Support](https://support.apple.com/en-euro/guide/final-cut-pro/ver2a27194eb/mac) · [Change the workspace layout in Final Cut Pro for Mac – Apple Support (UK)](https://support.apple.com/en-gb/guide/final-cut-pro/ver6b3626147/mac) | Give the two working areas independent surfaces at wide sizes. |
| Logic Pro | [Customize the control bar in Logic Pro for Mac - Apple Support (TM)](https://support.apple.com/en-tm/guide/logicpro/lgcp5bdd6d9d/mac) · [Control bar and view control bar - Apple Support (IN)](https://support.apple.com/en-in/guide/logicpro-ipad/devc8a6b875d/ipados) | Keep quick actions aligned with their changing readings. |
| Pixelmator Pro | [Use the Pixelmator Pro toolbar on Mac - Apple Support (CA)](https://support.apple.com/en-ca/guide/pixelmator-pro/pixbb01478cd/4.4/mac/26) · [Pixelmator Pro for Mac interface - Apple Support (SK)](https://support.apple.com/sk-sk/guide/pixelmator-pro/pix96e754af4/mac) | Make overflow a single action at the end of the tool strip. |
| ScreenFlow | [ScreenFlow User Guide](https://www.telestream.net/pdfs/user-guides/ScreenFlow-10-User-Guide.pdf#page=105) · [The Editing Window](https://www.telestream.net/telestream-support/screen-flow/help/Getting_Started.04.06.html) | Keep a compact time overview beside the corresponding event list. |

## Priority and overflow

| App | Vendor references | AOM decision |
| --- | --- | --- |
| Spark Mail | [Smart Inbox: Automatically sort & organize your email](https://sparkmailapp.com/features/smart_inbox) · [Create Smart Folder on Desktop · Spark Knowledge Base](https://sparkmailapp.com/help/manage-your-inbox/create-smart-folder) | Separate requests that need an answer from recent history. |
| Superhuman | [Custom Split Inbox – Superhuman Help Center](https://help.superhuman.com/hc/en-us/articles/46005636204941-Custom-Split-Inbox) · [Split Inbox Library – Superhuman Help Center](https://help.superhuman.com/hc/en-us/articles/46005691544973-Split-Inbox-Library) | Let the activity list expand without opening another window. |
| Outlook | [Focused Inbox for Outlook · Microsoft Support](https://support.microsoft.com/en-us/outlook/mail/focused-inbox-for-outlook) · [Learn about Focused Inbox · Microsoft Support](https://support.microsoft.com/en-us/outlook/what-is-focused-inbox) | Lead with waiting work, leave older activity behind a disclosure. |
| Zoom | [Using host and co-host controls in a meeting](https://support.zoom.com/hc/en/article?id=zm_kb&sysparm_article=KB0065164) | Keep persistent session controls accessible during page changes. |
| Microsoft Teams | [Explore the new chat and channels experience in Microsoft Teams · Microsoft Support](https://support.microsoft.com/en-us/teams/teams-channels/explore-the-new-chat-and-channels-experience-in-microsoft-teams) · [See all channels in Microsoft Teams · Microsoft Support](https://support.microsoft.com/en-us/teams/chat-channels/see-all-channels-in-microsoft-teams) | Keep page group names visible in the expanded sidebar. |
| Spotify | [Your Library - Spotify](https://support.spotify.com/us/article/your-library/) · [Sort and filter - Spotify](https://support.spotify.com/lc/article/sort-and-filter/) | Keep access to the full list when showing only a subset. |
| Tower | [Tower Interface Overview · Tower Help (Windows)](https://www.git-tower.com/help/guides/first-steps/tower-overview/windows) · [Repositories Overview · Tower Help (Windows)](https://www.git-tower.com/help/guides/manage-repositories/overview/windows) | Keep row labels distinct from their attached status values. |
| IntelliJ IDEA | [Arrange tool windows · IntelliJ IDEA Documentation](https://www.jetbrains.com/help/idea/manipulating-the-tool-windows.html) · [Tool windows · IntelliJ IDEA Documentation](https://www.jetbrains.com/help/idea/tool-windows.html) | Keep a compact sidebar usable alongside the main work area. |

# AOM 9.15: every page looked at again

143 pages were gathered by search on 2026-12-31 for a round of UI work on two apps; the list is at the end and is shared by both.
Most were read as search extracts, not from start to end. Every AOM page was then looked at in pictures from the test Mac,
light and dark, at 1320 × 860 and 980 × 652. No text, code or picture is copied.

| Change | Why | Decision |
|---|---|---|
| One clock | Today and the panel said 18:30; Focus, Recap, Files, tools, the launcher and backups said 6:30 PM of the same evening | `Date.aomTime` and `aomStamp`, 24-hour, as 9.9 chose for the limits. World-clock answers and VoiceOver names of captures keep the Mac's own form |
| Sidebar's first heading | The search was a bar on the list, macOS drew its scrolled-under line at rest, and “Now” stood on it on every page | The search stands over the list, which starts below it. The soft edge style was tried first and changed nothing |
| Panel, Tools | Controls were 328 pt wide over commands of 336 | A unit is 78 pt, so all share both edges |
| Panel, Edit Controls | The resize and remove badges covered names (“Bluetooth”, “App Audio”) | Both stand over the corner, half in the gap; the page's clip leaves them room |
| Panel, capture tiles | Two tiles without a second line stood lower than the others in their row | They say their keys, or “Capture” |
| Archives | Entries were listed in the order they were packed: 18, 8, 9, 11 | Finder's order, folders before what is in them; the folder part of a path is dim |
| Automation list | “4 Finge…inch Out → Maximi…dow” | A usual input is read whole, the action gives way |
| Audio, inspector | While mixing is off, “Saved Effects” repeated the signal path above it: boost, balance, equalizer | The path says them once; the section comes back with its controls |
| Setup Guide, HUDs | They sent people to “Menu Bar › Weather”, “Menu Bar Items”, “AOM Menu” and “App Audio”, none of which is on the page | The names the pages show: Settings › Weather, Layout, Panel and Menu, App mixing |
| Menu Bar, tab row | A blue arrow after Settings meant “back to Layout”, beside the Layout tab | Only Esc does it now |
| Setting rows with ⓘ | The button's 24 pt made the title's line taller, so title and detail stood further apart than in the rows around it | The button keeps its 24 pt and takes no height from the line |
| Tool windows (App Updates, Local Servers, Repositories, Copy Table, Save What's Open, Scan, Bluetooth Batteries) | The big line repeated the title bar above it; App Updates had a row for one button | The big line says what was found: “2 Updates”, “4 servers for your projects”. Check Again stands on it |
| Recording editor | Square system buttons under a white title strip, and “Edit Recording” twice | The ground and buttons of the other windows; the name of the movie once more, not the window's |
| Scan with iPhone | Two of five buttons were square | Capsules, as beside them |
| Panel, month | A day could only be looked at | A press says its busy times under the month, without titles; today opens Today |
| Settings: Dictation, mouse, clipboard images, world clocks | Bare controls in a stack, two of them without a title; “Global shortcut” of nothing named; a sentence cut before “password fields” | Rows and section titles as on the other pages and in System Settings; the rest of the sentence is behind ⓘ |
| Settings: Shortcuts, Privacy, AI | A white strip behind the title, on three pages of fifteen | None: nothing scrolls under it there |
| Menu Bar, System Stats | One name on the header, the tab and the section | The section is “CPU, Memory and Network” |
| Words | Behaviour, favourite, centres and greys beside Color and Favorites | One spelling |
| Window Tiling | In a wide window the displays kept to 960 pt | Up to 1,040 pt |

Looked at and left: the empty lower part of Window Tiling is where saved layouts are listed; the picture's sample has none.

# Checks

- After the service fixes were merged the suite ran whole on `f3a005a3`: 3,597 tests, 17 skipped, none failed. The release configuration compiled.
- An earlier whole run (`9a7f9c98`) had one failure: `SetupRouteTests` still wanted the guide's old names; the test was corrected.
- 28 more states were seen in light and dark (`f3a005a3`). Two picture checks, `recap-table` and `today-lists`, look for parts that earlier versions moved; the pages themselves were right.
- The changed pages were seen again in light and dark after the changes. The names changed in notices were compared with the pages in the source, not each shown.
- Not tried by hand on a Mac.

# Pages gathered

### Mac utilities and finding a feature (25)

- [Raycast – Spotlight Replacement And Oh So Much More - Podfeet Podcasts](https://www.podfeet.com/blog/2022/08/raycast/)
- [Bartender 4.0 Offers Powerful New Control Over Your Mac's Menu Bar Apps - MacStories](https://www.macstories.net/reviews/bartender-4-0-offers-powerful-new-control-over-your-macs-menu-bar-apps/)
- [Bartender review: From menu-bar clutter to top-shelf power.](https://thesweetbits.com/tools/bartender-review/)
- [Bartender 4 - Huge Redesign for Big Sur - Podfeet Podcasts](https://www.podfeet.com/blog/2021/02/bartender-4/)
- [CleanShot’s bulldozed settings – Unsung](http://unsung.aresluna.org/cleanshots-bulldozed-settings/)
- [iStat Menus 7 Review: This Great Mac App Has Just Got Better](https://www.forbes.com/sites/barrycollins/2024/09/07/istat-menus-7-review-this-great-mac-app-has-just-got-better/)
- [Bartender 5 Review: A Must-Have For Mac Owners](https://www.forbes.com/sites/barrycollins/2023/10/17/bartender-5-review-a-must-have-for-mac-owners/)
- [New BetterTouchTool UI Progress](https://community.folivora.ai/t/new-bettertouchtool-ui-progress/4261?page=5)
- [A decade with Bartender showed me how overdue this macOS feature is - 9to5Mac](https://9to5mac.com/2026/01/27/a-decade-with-bartender-showed-me-how-overdue-this-macos-feature-is/)
- [iStat Menus 7.0 Brings Comprehensive Redesign and New Features | Page 6 | MacRumors Forums](https://forums.macrumors.com/threads/istat-menus-7-0-brings-comprehensive-redesign-and-new-features.2432615/page-6)
- [Bartender 5 Is the Essential Menu Bar Upgrade for macOS Sonoma - MacStories](https://www.macstories.net/reviews/bartender-5-is-the-essential-menu-bar-upgrade-for-macos-sonoma/)
- [Bartender 5 Serves Up Your Mac Menu Bar With Custom, Decluttered Style](https://eshop.macsales.com/blog/86939-bartender-5-serves-up-your-mac-menu-bar-with-custom-decluttered-style/)
- [Mause Reviews](https://mausereviews.wordpress.com/category/applications/istat-menus/)
- [Bartender 5 is a Major Upgrade in Style and Features - Podfeet Podcasts](https://www.podfeet.com/blog/2023/11/bartender-5/)
- [From Raycast to Tinycast: Lesser of two evils? - r/macapps](https://r.datuan.dev/r/macapps/comments/1x9ipui/from_raycast_to_tinycast_lesser_of_two_evils/)
- [Inside Bartender 6: Trust, Control, and the Future of the macOS Menu Bar | TheSweetBits](https://thesweetbits.com/inside-bartender-trust-control-and-the-future-of-macos-menu-bar/)
- [Bartender for Mac is good again, and my menu bar is very thankful - 9to5Mac](https://9to5mac.com/2026/03/11/bartender-for-mac-is-good-again-and-my-menu-bar-is-very-thankful/)
- [An ode to Bartender - BrettTerpstra.com](https://brettterpstra.com/2021/03/16/an-ode-to-bartender/)
- [BetterTouchTool Clipboard Manager is great! - Software - MPU Talk](https://talk.macpowerusers.com/t/bettertouchtool-clipboard-manager-is-great/26955)
- [Hands on: Tighten up the creep of Menubar apps in macOS with Bartender 3 | AppleInsider](https://appleinsider.com/articles/18/03/09/hands-on-tighten-up-the-creep-of-menubar-apps-in-macos-with-bartender-3)
- [iStat Menus 7.0 Brings Comprehensive Redesign and New Features | Page 7 | MacRumors Forums](https://forums.macrumors.com/threads/istat-menus-7-0-brings-comprehensive-redesign-and-new-features.2432615/page-7)
- [Lounge: macOS Tahoe menu bar manager with notch-aware icon control](https://chatgate.ai/post/lounge)
- [Premium native menu bar apps - SummonOS Docs](https://sumonos.rohi-lab.org/docs/research/2026-10-18-mac-gui-design/01-menubar-apps/)
- [iBar-Menubar Review: Mac Menu Bar Utility — TechBloat](https://www.techbloat.com/software/ibar-menubar/)
- [Menu Bar Manager for macOS 27 — Ice, Bartender and 5 More Tested — Wada Digital Lab](https://en.wadadigitallab.com/blog/macos27-menubar-app)

### Apple guidance: labels, empty states, undo (25)

- [Sidebars](https://developer.apple.com/design/human-interface-guidelines/sidebars.md)
- [Keyboards](https://developer.apple.com/design/human-interface-guidelines/keyboards.md)
- [The menu bar](https://developer.apple.com/design/human-interface-guidelines/the-menu-bar.md)
- [Writing for interfaces - WWDC22 - Videos - Apple Developer](https://developer.apple.com/videos/play/wwdc2022/10037/)
- [Essential Design Principles - WWDC17 - Videos - Apple Developer](https://developer.apple.com/videos/play/wwdc2017/802/)
- [Menus](https://developer.apple.com/design/human-interface-guidelines/menus.md)
- [What's new in AppKit - WWDC22 - Videos - Apple Developer](https://developer.apple.com/videos/play/wwdc2022/10074/)
- [Toolbars — Apple Developer Docs](https://apple-docs.everest.mt/docs/design/human-interface-guidelines/toolbars/)
- [Build an AppKit app with the new design - WWDC25 - Videos - Apple Developer](https://developer.apple.com/videos/play/wwdc2025/310/)
- [Discoverable design - WWDC21 - Videos - Apple Developer](https://developer.apple.com/videos/play/wwdc2021/10126/?time=1215)
- [Adopt the new look of macOS - WWDC20 - Videos - Apple Developer](https://developer.apple.com/videos/play/wwdc2020/10104/)
- [macOS Settings Window Guidelines](https://zenn.dev/usagimaru/articles/b2a328775124ef?locale=en)
- [SwiftUI on the Mac: Build the fundamentals - WWDC21 - Videos - Apple Developer](https://developer.apple.com/videos/play/wwdc2021/10062/)
- [macOS App Design — Complete Guide · SaglitzDesign](https://saglitz.com/design/macos-app-design)
- [SKILL.md](https://github.com/dickwu/apple-design-skill/blob/main/SKILL.md)
- [2014-os-x-human-interface-guidelines/full_document.md](https://github.com/johnzfitch/human-interface-markdown/blob/master/2014-os-x-human-interface-guidelines/full_document.md)
- [Discoverable design - WWDC21 - Videos - Apple Developer](https://developer.apple.com/videos/play/wwdc2021/10126/?time=767)
- [rules/18-app-lifecycle.md](https://github.com/lightscape-jm/swiftui-hig-audit/blob/main/rules/18-app-lifecycle.md)
- [macOS design language: Tahoe, Liquid Glass, Golden Gate - SummonOS Docs](https://sumonos.rohi-lab.org/docs/research/2026-10-18-mac-gui-design/02-hig-tahoe-golden-gate/)
- [编写用户界面 - WWDC22 - 视频 - Apple Developer](https://developer.apple.com/cn/videos/play/wwdc2022/10037/)
- [Writing for interfaces - WWDC22 - Videos - Apple Developer](https://developer.apple.com/videos/play/wwdc2022/10037/?time=993)
- [Human Interface Guidelines in Practice :: Irurueta Docs](https://www.irurueta.com/apps/apple/human-interface-guidelines.html)
- [15 · Everyday patterns — LearningUX](https://learningux.com/en/modules/15-everyday-patterns/)
- [mac-design: an Agent Skill by daveebbelaar｜FunCoding](https://funcoding.ai/en/skills/daveebbelaar/bama/mac-design/)
- [可被发现的设计 - WWDC21 - 视频 - Apple Developer](https://developer.apple.com/cn/videos/play/wwdc2021/10126/)

### Tax and government forms (25)

- [Check answers – GOV.UK Design System](https://design-system.service.gov.uk/patterns/check-answers/)
- [Direct File Design System Wiki ¶](https://docs.openfile.tax/en/latest/design/design-system.html)
- [Designing Solutions for Unpleasant Tasks :: UXmatters](https://www.uxmatters.com/mt/archives/2014/05/designing-solutions-for-unpleasant-tasks.php)
- [How TurboTax turns a dreadful user experience into a delightful one](https://www.appcues.com/blog/how-turbotax-makes-a-dreadful-user-experience-a-delightful-one)
- [A Prototype for Free, Trustworthy Tax Filing](https://codeforamerica.org/news/federal-tax-direct-file-prototype/?hss_channel=tw-64482503)
- [IRS Direct File Pilot | Johanna Ostrich](https://johannaostrich.com/html/directFile-pilot.html)
- [TurboTax Live — Jonathan Smith](https://jsmithdesign.co/selected/turbotax-live/)
- [IRS Direct File | Andrew Nelson](https://andyhub.com/work/direct-file/)
- [TaxAct Simply State Flow — Jake Etheridge](https://jakeux.com/work/taxact-stateflow)
- [Exploring IRS Direct File using the All Screens page | Jared Cunha](https://jaredcunha.com/blog/exploring-direct-file-using-the-all-screens-page)
- [Intuit TurboTax Deluxe 2019 (Tax Year 2018) - Review 2019 - PCMag UK](https://uk.pcmag.com/accounting-tax-software/74778/intuit-turbotax-deluxe-2019-tax-year-2018)
- [IRS Direct File, Year 2 | Johanna Ostrich](https://johannaostrich.com/html/directFile-year2.html)
- [Ryan Cather - Senior Product Designer & Strategist](https://ryancather.com/case-study)
- [(깊게 이해하기) 삼쩜삼 앱 서비스 분석](https://velog.io/@jjoljjolla/3.3)
- [Progressive Disclosure - TurboTax | Human Standards](https://www.humanstandards.org/examples/cognitive-load/progressive-disclosure-turbotax/)
- [Pioneering IRS Direct File—a Free E-Filing System for American Taxpayers](https://coforma.io/case-studies/irs-direct-file)
- [삼쩜삼 UIUX 레퍼런스 | 유아이볼](https://uibowl.io/name/%EC%82%BC%EC%A9%9C%EC%82%BC)
- [삼쩜삼, AARRR 해적지표로 알아보기.](https://brunch.co.kr/@e6b24f6f7c6949f/27)
- [Implementing Wizards the Right Way](https://yoosuf.me/blog/implementing-wizards-the-right-way/)
- [TurboTax-Style Progress Tracker UI in SwiftUI: Guide | VP0 Journal](https://vp0.com/blogs/turbotax-clone-progress-tracker-ui-swiftui)
- [쩜 다르게, 쩜 쉽게, 쩜 많이 유도되는 페이지](https://brunch.co.kr/@2902c1f0270046b/26)
- [버즈빌 | 앱 파헤치기(1) - '삼쩜삼', 세금 환급앱이 고객을 묶어두는 법](https://www.buzzvil.com/resources/6EHPmVoQXhcwojVmF0yknw)
- [src/ui/pages/ReviewPage.tsx](https://github.com/xavierliwei/opentax/blob/main/src/ui/pages/ReviewPage.tsx)
- [Free File Fillable Forms User’s Guide](https://www.irs.gov/pub/irs-utl/free_file_fillable_forms_user_guide.pdf)
- [Direct File is Open Source! - by Alex Mark](https://alexthemark.substack.com/p/direct-file-is-open-source)

### Transaction lists, filters, bulk edits (25)

- [Transactions | Securo Docs](https://docs.usesecuro.com/docs/features/transactions)
- [Transaction ledger - Andre Salcido - Product Design Lead |](https://andresalcidodesign.com/portfolio/responsive-web-transaction-ledger-for-checking-and-credit-card-accounts/)
- [Transactions - Monize documentation](https://monize.net/docs/transactions)
- [Transaction management · sarim2000/pennywiseai-tracker | Grepository](https://www.greptile.com/grepository/sarim2000/pennywiseai-tracker/docs/transaction-management)
- [Transactions ledger: web component with live demo · Design Lounge](https://www.designlounge.live/p/table-transactions-ledger)
- [Transactions - MX Documentation](https://docs.mx.com/products/experience/mobile/features/transactions)
- [Search and filter | MoneyMatter Docs](https://docs.moneymatter.app/transactions/search-and-filter/)
- [Credit Union Transaction Search and Discovery UX: Design Playbook 2026-2027](https://creditunionwebsolutions.com/blog/credit-union-digital-banking-transaction-search-and-discovery-ux-a-design-playbook-for-modern-transaction-history-interfaces-smart-categorization-and-member-self-service-in-2026-2027/)
- [Add, Split and Categorize Transactions | arc docs](https://arc.moi/docs/transactions/)
- [Lists and tables · VegaStack Design](https://design.vegastack.com/docs/foundations/list-toolbar)
- [feat(ui): list the budget operations in a table](https://github.com/Cloeille/picsou-finance/pull/1370)
- [Table UI Design: Data Table Best Practices & Examples](https://saurabhyadav.design/blog/data-table-ui-design/)
- [Data Table · Bugwise](https://bugwise.kairoom.dev/components/data-table/)
- [Search and bulk edit journey flow — Business Banking Platform | UI Ants](https://uiants.co/flows/business-banking-search-and-bulk-edit-journey)
- [ivogomes/fin](https://github.com/ivogomes/fin)
- [TransactionTable — React accounting component for shadcn/ui](https://lopifi.com/components/transaction-table)
- [Filtering transactions similar to Mercury: shadcn/ui Filtering & Sorting Flow | shadcn/ui ](https://pro.shadcn.co/flows/mercury-filtering-transactions)
- [How to Bulk Edit Transactions | Summ Knowledge Base](https://help.summ.com/articles/4690124725-how-to-bulk-edit-transactions)
- [CHANGELOG.md](https://github.com/BradMorphsters/tuskledger/blob/main/CHANGELOG.md)
- [Data Table](https://uxpatterns.dev/skills/table)
- [Ledger & tables — React component specs — Lopifi](https://lopifi.com/docs/catalog/ledger-tables)
- [Vanguard UI Design Guidelines](https://vanguard-group-ltd.github.io/designguidelines/)
- [Filter](https://www.marigold-ui.io/patterns/user-input/filter)
- [Expense categories, payees and transaction tags | DayTotal](https://daytotal.app/features/transaction-organization/)
- [Design guide — flair design system](https://design.flair.hr/principles)

### Settings pages and toggles (23)

- [Guidelines for app settings - Windows apps | Microsoft Learn](https://learn.microsoft.com/en-us/windows/apps/design/app-settings/guidelines-for-app-settings)
- [User and workspace settings](https://code.visualstudio.com/docs/configure/settings.md)
- [Toggle-Switch Guidelines - NN/G](https://www.nngroup.com/articles/toggle-switch-guidelines/)
- [Browser settings - Acorn Design System](https://acorn.firefox.com/latest/desktop/patterns/browser-settings-txAMsYCR)
- [Design/Apps/Settings/Research – GNOME Wiki Archive](https://wiki.gnome.org/Design(2f)Apps(2f)Settings(2f)Research.html)
- [Building Inclusive Toggle Buttons — Smashing Magazine](https://www.smashingmagazine.com/2017/09/building-inclusive-toggle-buttons/)
- [Android settings design guidelines | Android OS core topics | Android Open Source Project](https://source.android.google.cn/docs/core/settings/settings-guidelines)
- [New settings editor feedback](https://github.com/microsoft/vscode/issues/50249?timeline_page=1)
- [Settings that need no explaining - Heinzelmännchen](https://heinzel.team/SETTINGS_UX/)
- [设置 - 模式 - Material Design 1](https://www.mdui.org/zh-cn/design/1/patterns/settings.html)
- [Customize | Primer](https://primer.style/product/scenario-patterns/customize/)
- [Settings management UX Pattern | UX Patterns Guide](https://uxpatternsguide.com/patterns/settings-management/)
- [設定  |  Mobile  |  Android Developers](https://developer.android.com/design/ui/mobile/guides/patterns/settings?hl=zh-tw)
- [Settings screen search (settings item search and highlight) UI design](https://envydesign.jp/patterns/en/settings-search/)
- [skills/hig/settings.md](https://github.com/Prisma-Labs-Dev/apple-skills/blob/HEAD/skills/hig/settings.md)
- [Forms and settings](https://raft-design.botiverse.build/patterns/forms.md)
- [Apple Human Interface Guidelines — Menus — v35 vs v34](https://appguidelines.com/human-interface-guidelines/version/35/menus/)
- [2008-06-apple-human-interface-guidelines/full_document.md](https://github.com/johnzfitch/human-interface-markdown/blob/master/2008-06-apple-human-interface-guidelines/full_document.md)
- [Building a Settings bundle for your app — Apple Developer Docs](https://apple-docs.everest.mt/docs/foundation/building-a-settings-bundle-for-your-app/)
- [Settings page UX Pattern | UX Patterns Guide](https://uxpatternsguide.com/patterns/settings-page/)
- [2009-apple-human-interface-guidelines/full_document.md](https://github.com/johnzfitch/human-interface-markdown/blob/master/2009-apple-human-interface-guidelines/full_document.md)
- [content-design/_settings-preferences/preference-explanations.md](https://github.com/adedayoagarau/content-design-prompt-library/blob/main/content-design/_settings-preferences/preference-explanations.md)
- [Settings management](https://uxpatternsguide.com/agent/patterns/settings-management.md)

### Menu bar panels and popovers (20)

- [Popovers](https://developer.apple.com/design/human-interface-guidelines/popovers.md)
- [docs/DESIGN.md](https://github.com/didriksg/Crisp/blob/8b16cd72/docs/DESIGN.md)
- [Menu bar apps with SwiftUI and AppKit: panels, windows, and focus | Vedran Burojevic](https://vburojevic.dev/blog/menu-bar-apps-swiftui-appkit/)
- [Surface 1: menu bar app - SummonOS Docs](https://sumonos.rohi-lab.org/docs/ux-surfaces/01-menu-bar/)
- [human-interface-guidelines/components/widgets.md](https://github.com/incrediblecrab/apple-os-documentation/blob/main/human-interface-guidelines/components/widgets.md)
- [Building Menu Bar Apps with SwiftUI · Joe Morton](https://joem.app/blog/building-menu-bar-apps)
- [Sources/OpenUsage/App/StatusItemController.swift](https://github.com/robinebers/openusage/blob/main/Sources/OpenUsage/App/StatusItemController.swift)
- [macOS: let status item popovers participate in keyboard menu navigation](https://github.com/expo/exact/issues/9055)
- [Crisp/Views/MenuBarView.swift](https://github.com/didriksg/Crisp/blob/8b16cd72/Crisp/Views/MenuBarView.swift)
- [N/A](https://menubar.sh/llms-full.txt)
- [docs/MENU_UI_GUIDELINES.md](https://github.com/noahhhi/HoRNDIS-Userspace/blob/main/docs/MENU_UI_GUIDELINES.md)
- [skills/macos/rules/_sections.md](https://github.com/ehmo/platform-design-skills/blob/main/skills/macos/rules/_sections.md)
- [apple-hig/references/platforms/macos.md](https://github.com/yue1123/apple-hig-skills/blob/master/apple-hig/references/platforms/macos.md)
- [Docs/Requirements.md](https://github.com/zunguyen/Just10/blob/main/Docs/Requirements.md)
- [The menu bar | Apple Developer Documentation](https://developer.apple.com/design/human-interface-guidelines/the-menu-bar)
- [Layout · applecn](https://applecn.vercel.app/foundations/layout)
- [Menu bar and window mechanics - SummonOS Docs](https://sumonos.rohi-lab.org/docs/research/2026-10-18-mac-gui-design/03-menubar-and-window-mechanics/)
- [Building a macOS Menu Bar App in Swift: Architecture Decisions That Matter — Stash](https://yourstash.ai/articles/macos-menu-bar-app-swift)
- [Surface table: findings and rules for every surface - SummonOS Docs](https://sumonos.rohi-lab.org/docs/ux-surfaces/00-findings/)
- [macOS UX surface table - SummonOS Docs](https://sumonos.rohi-lab.org/docs/ux-surfaces/surface-table/)

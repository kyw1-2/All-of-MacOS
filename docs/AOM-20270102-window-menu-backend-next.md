# 창/메뉴 막대 백엔드 추가 점검 · 824bce4

## 수정 (소스 확인; macOS 런타임 미실행)

1. **Saved Window Layout / Scene의 불완전 인벤토리.** 기존 `WindowManager.readWindows`는 실패한 AX 앱·윈도우, deadline 및 100개 제한을 누락한 채 정상 배열을 반환하고, 같은 이름의 레이아웃을 저장할 때 일부 값만 덮어썼다. 누락된 창은 restore의 unique match도 바꿀 수 있다. 이제 엄격한 save/restore/preview/scene 창 읽기에서 앱·윈도우 완료 여부, 제한, 프로세스 수명, 연결·디스플레이 ID와 실제 프레임의 일치 확인 실패 시 기존 원본을 계속 보존하고 재검토한다. 표시/일반 look-only API는 기존 부분 관측 반환을 유지한다. Scene은 창 위치를 생략하면 기존 problems 안내에 정확히 남긴다.
2. **PID 재사용 및 비동기 AX 조작.** 원래 프로세스와 현재 프로세스를 NSRunningApplication의 documented equality로 대조한다. 창 Target, 목록/Palette menu extra의 실제 읽기 시작 시 프로세스 참조를 묶고, 드래그·클릭·지연 AX 쓰기 전 권한/현재 소유자/잠금 상태를 재검사한다. partial source scan으로는 같은 항목을 확인했다고 간주하지 않으며 임시 pid: 식별자로 native persist 설정을 만들지 않는다. 지속 alias/pin key는 변경하지 않는다. 새 표준 Menu Bar 팝오버 UI/모양·릴리스 노트에는 손대지 않았다.
3. **동일 앱 창 이동 AXEnhancedUserInterface 경쟁.** 이전 두 창의 move가 겹치면 먼저 끝난 move가 접근성 모드를 복원하여 다른 동작 중간에 변경할 수 있었다. 실제 프로세스별 카운터로 동시 move가 모두 끝날 때만 원래 true였고 실제 suspending한 설정을 복원한다. 종료/relaunch·오래된 completion이 새 앱 설정을 복원하지 않는다. 권한 자체가 도중 회수되면 원래 process가 아닌 새 process를 건드리지 않고 종료한다.
4. **메뉴 막대 첫 실행 seed/새 앱 기억.** 불완전하거나 오래된 판독이 영구 migration flag와 앱 배치/seenApps를 바꾸는 경로를 구분한다. 첫 seed는 전체 읽기 완료·현재 화면/배치 revision·chevron 기하가 확인될 때만 가능. 이미 migration 대상이 아닌 경우에는 별개 앱이 타임아웃해도 자신의 완료 관측만 기억한다. stale read는 저장하지 않는다.

## 깊게 읽은 경로 및 근거

- 직접 deep read: `AllOfMacOS/Services/WindowManager/WindowManager.swift` (관측·save·restore·undo·AX frame 적용), `AllOfMacOS/Services/Scenes/SceneReader.swift`, `AOMCore/Services/WindowManager/SavedWindowRestorePlan.swift`, `AOMCore/Services/WindowManager/AXDeadline.swift`, `AOMCore/Services/Core/AOMAX.swift`의 AX facts/values/read helper.
- 직접 deep read: `AllOfMacOS/Services/MenuBar/AOMMenuShelf.swift`, `MenuBarLayout.swift`(scan/move/retry/assign), `MenuBarHotkeys.swift`, `MenuBarNativeHiding.swift`(new-item 적용 경로), `MenuBarBehavior.swift`(arrangement revision/seen/policy), `Palette/PaletteRoutes/PaletteMenuBarItems.swift`, `Views/MenuBar/MenuBarLayoutEditor.swift`의 기존 cursor identity 조건. View 변경은 조건 한 줄, 시각 배치 변경 없음.
- Oracle retained REA 참고: Shortcat `full/38/0001200.tsv.gz` 10004df14, Homerow `full/39/0000500.tsv.gz` 100013870의 AXObserver/AXUIElement 참조 (기존 검토원 직접 확인); API 존재 근거일 뿐 해당 앱 처리 의미/실행 안전성을 확인한 것이 아니다. 독립 구현, 코드 복제 없음, 이번 Oracle 신규 접근 없음.
- [Apple NSRunningApplication processIdentifier](https://developer.apple.com/documentation/appkit/nsrunningapplication/processidentifier), [NSRunningApplication](https://developer.apple.com/documentation/appkit/nsrunningapplication): 동일 실행 앱 판단은 PID보다 isEqual. [AXUIElementCopyAttributeValue](https://developer.apple.com/documentation/applicationservices/1462085-axuielementcopyattributevalue), [AXUIElementGetPid](https://developer.apple.com/documentation/applicationservices/1460337-axuielementgetpid), [CGWindowListCopyWindowInfo](https://developer.apple.com/documentation/coregraphics/cgwindowlistcopywindowinfo): 실제 오류·소유 PID·빈 결과 구분.

## 검증 범위와 한계

`WindowMenuIntegrityPassTests.swift`: 부분 인벤토리/100개 경계, 변경된/모호한 디스플레이, 동일/교체 process lease, 원본 부분 read 메뉴 선택·match, migration 상태별 gate, 일시적 PID native 배치 검증. 합성 XCTest 소스 6개 추가, 실제 AX/윈도우/키 입력 실행 없음. 정적 소스 점검 및 diff 검사만. UI 브랜치, Mac, 실제 개인 데이터, 원격 공개, Swift/XCTest 실행 없음.

별도 확인: macOS 실물 장치에서 AX에서 지원하지 않는 개별 attribute와 실행 중의 실제 타이밍, 누락된 앱이 지속되는 경우 명확한 재시도 UX, 디스플레이 연결 중 지속 gesture 및 permission revoked 상황에서 이미 중단된 외부 보조기능 속성 복원 가능 여부. 이 범위 이외 서비스 전체의 안전성이나 성능 배수를 단정하지 않는다.

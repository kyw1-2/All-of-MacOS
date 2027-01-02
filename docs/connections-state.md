| 상태 | 읽기·원본 | 바꾸는 곳 | 표시·소비 | 따로 읽거나 저장하는 후보(9.22) |
|---|---|---|---|---|
| 집중 세션 | FocusSession.run, awaitsNextRound | FocusSession 시작·중지·단계 전환 | TodaySource, Island, 메뉴 토큰 | 시스템 방해금지와 별개 |
| 장면 | SceneStore, SceneRunner.runningID | SceneRunner → WindowManager, AudioOutputService, KeepAwakeService | 장면 시트, 런처 | 실행 중만 존재, 종료 시 일괄 복원 없음 |
| 회의 | PaletteSchedule → MeetingAlerts.upcoming | 캘린더 수정·권한, MeetingAlerts 재조회 | Island, 메뉴, Context | TodaySource 일간 캐시 별도. 일정≠통화 감지 |
| 마이크 음소거 | MicMuteController.isMuted, Core Audio | MicMuteModule·누름·외부 변경 | TodayState, 메뉴 패널·상태, 마이크 설정 | 입력 변경 시 canMute도 확인 |
| 출력·음량 | Core Audio → AudioOutputService | 장면·자동화·시스템 | 메뉴 음량, 소리 패널 | AudioLevelListener 구독 중복 후보 |
| 잠자기 방지 | KeepAwakeService.current | 런처·단축키·장면·자동화·메뉴·오늘·규칙 | 메뉴, 오늘, 런처 | 장면은 기존 세션 유지 |
| 배터리 | AOMPowerSourceMonitor, HardwareCareModel | 전원·충전 정책 | 메뉴, 배터리 설정, 자동화 | SystemConditions 별도 IOPS 조회 |
| 네트워크 | NWPathMonitor, CoreWLAN, NetworkThroughput | OS 연결·전환 | HotspotSaver, Wi-Fi 트리거, 메뉴 속도 | 비용·SSID·속도는 다른 값 |
| 에이전트 한도 | AgentLimitsMonitor | 갱신·AgentAccounts·재설정 | 오늘, 메뉴, Island | cells와 stopped의 시간 경계 |
| 권한 | OS → AOMPermission, PaletteSchedule.access | 사용자·시스템 설정 | 권한 설정, 모듈 상태, 회의·오늘 | 비동기 응답·재활성화 때 캐시 확인 |

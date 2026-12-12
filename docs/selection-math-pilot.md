# 7.46 선택 영역 계산 분리 실험 (배포 대상 아님)

기준은 5c34d11f78a23e9044e8e8224a2f8a7748aa5090 한 개다. 가설은 **선택 영역 내부 구현만 바뀔 때 앱을 다시 컴파일하지 않고 링크할 수 있는가**다. 앱 전체 릴리스가 빨라진다는 가설과 다르다.

- AOMSelectionMath는 Foundation과 CoreGraphics만 쓰는 독립 타깃이다. AOMCore와 서로 의존하지 않아 동시 빌드가 가능하지만 실제 병렬 실행은 빌드 로그로 판정한다. [Swift package 접근 수준](https://github.com/swiftlang/swift-evolution/blob/main/proposals/0386-package-access-modifier.md)을 사용하고 외부 제품이나 public API를 추가하지 않았다.
- 비율, 선택 핸들, 스냅, 드래그·크기·방향키 계산은 새 타깃으로, 설정 저장·접근성 이름·시스템 커서와 실제 화면 조작은 소비자인 SelectionOverlay 한 파일에 남겼다. 앱의 Swift 파일은 560→559개, 줄 수는 190,913→190,597(−316, 약 0.17%)이다. 319줄을 두 파일에 옮겼으므로 전체 코드를 그만큼 없앤 것이 아니다. 추가 모듈 발행·링크와 경계를 넘는 호출이 오히려 손해일 수 있다.
- 물리 경로는 AOMCore/SelectionMath이고 기존 AOMCore 타깃에서 제외한다. 기존 변경 감지와 서명 캐시 키에 빠지지 않는 대신, 이 타깃을 편집하면 **현재 release.yml의 캐시 계열 자체가 바뀐다.** 같은 scratch 결과를 서버 캐시 적중으로 해석하지 않는다. UI 편집으로 앱이 다시 컴파일되는 문제도 별개다. 서명·배포 워크플로, WMO 및 최적화 설정은 그대로다.

## 검증 순서와 상한

CI 전용이다. 아래는 실행 결과가 아닌 수동 절차다. 원격에 이 단일 커밋의 실험 브랜치가 있어야 한다. 기본 브랜치에 이미 등록된 tests.yml과 release-timing.yml을 사용하며, **기본 브랜치에서 실행하지 않는다.** 먼저 해당 원격 브랜치가 정확한 실험 SHA인지 확인한다. 이전 워크플로는 알 수 없는 구성 이름을 Release로 처리한다.

1. 먼저 tests.yml을 package=false로 한 번만 실행한다. SelectionMathTests 6개가 실제 실행되고 전체 테스트와 외부 빌드에 포함되는 소스의 타입 검사가 통과해야 다음 단계로 간다. 실패·누락 시 중지한다.
2. 다음 명령으로 **한 쌍만** 측정한다. 같은 Xcode 27 러너에서 별도 scratch를 사용하며 서명, 설치, 원격 캐시 복원·저장이 없다. 최대 55분이다. ab=[]는 기존 컴파일러 플래그 실험을 끈다.

```sh
ref=experiment/dot-746-module-1212
base=5c34d11f78a23e9044e8e8224a2f8a7748aa5090
# 1. Only proceed after a successful, reviewed suite.
gh workflow run tests.yml --ref "$ref" -f package=false
# 2. Separate dispatch, not a follow-on step or automatic job.
gh workflow run release-timing.yml --ref "$ref" -f 'ab=[]' -f base_ref="$base" -f 'refs_configs=["selection-debug"]' -f 'release_order=base head'
```

3. refs-selection-debug의 refs.txt와 로그에서 clean(새 scratch), noop, math(비율 표시 문자열 한 줄), ui(바로 직전 상태에서 다른 화면 도움말 한 줄)를 각각 비교한다. 이 실험은 테스트 타깃을 제외한 Debug 앱 빌드다. 양쪽 모두 같은 순서로 편집하고 매번 실행 파일 또는 연결된 Debug dylib의 표식 유무를 확인한다. 두 표식이 마지막에 함께 남아야 한다. 시간은 빌드와 링크만 잰다. 각 .changes는 직전 단계 대비 오브젝트의 경로·inode·수정 시각·크기 변동 목록이다. 파일 재작성과 실제 컴파일은 다르므로 Swift 로그의 Compilation Requirements와 Compilation을 함께 대조한다. 무변경 때 재컴파일되거나 표식·출력·빌드 로그가 없으면 원인을 확인하기 전까지 결과를 버린다.
4. math의 앱 재컴파일이 사라지고 유의미한 절감이 보일 때만 release_order를 ‘head base’로 바꿔 한 번 더 실행한다. 두 순서의 단계별 head/base 비율을 기하평균하되 원자료도 남긴다. UI와 clean은 5% 이상 느려지지 않고, 실제로 자주 하는 편집에서 두 번 모두 10% 이상 빨라지는 경우만 확대 검토한다. 순서에 따라 결론이 바뀌면 미확정이다. 드문 수식 파일 편집만 빨라지면 이 실험은 여기서 끝내고 병합하지 않는다.
5. 효과가 충분한 경우에만 별도 예산으로 최적화 빌드를 검토한다. 기존 refs의 release 구성은 양 순서로 **clean만** 비교한다. 실제 UI 증분 Release와 캐시 전송·복원·저장, 검증, 서명, DMG 시간은 각각 별도 계측하며 합산 임계 경로를 비교한다. 이전 [7.38 실험](design-7.38.md)은 순서별 0.837과 1.205가 상쇄됐다. Debug 결과나 단일 순서로 릴리스 개선을 주장하지 않는다.
6. 채택 전에는 동일 러너의 perf-bench.yml에서 최적화 빌드끼리 번갈아 캡처·오디오 첫 진입, 재열기, 유휴 CPU를 확인한다. 페이지 벤치가 보장하지 않는 핸들 드래그 지연, 비율 유지, 보조 디스플레이, 방향키·VoiceOver와 커서도 별도 확인한다. 회귀, 측정 불가, 또는 실사용 이득 부족이면 분리 커밋을 제외한다. 이 실험용 워크플로 변경은 제품 변경과 함께 반영하지 않는다.

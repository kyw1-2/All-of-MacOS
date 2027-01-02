|결과|만드는 곳|받는 곳|연결을 확인할 지점|
|---|---|---|---|
|캡처|ScreenCaptureService → CaptureCoordinator.finish|CaptureHistory.add → CaptureActions, ActionExecutor|저장 후 이동한 파일과 창 제목 유지. CaptureResult에는 앱 ID가 없음|
|녹화|ScreenRecordingService → finishWriting|CaptureHistory.add → playableVideoURL → 복사·열기|MP4 이동 후 옛 경로와 파일 식별자|
|읽은 글자|TextRecognitionService → TextCaptureController.deliver, CaptureActions|AOMPlainText → ClipboardStore, 자동화|읽기 실패 때 원본 캡처, 복사 실패 문구|
|표|TableRecognizer.read → CopyTableModel|copy(as:to:), saveCSV → 클립보드·파일|그림만 받아 캡처 이름과 출처가 빠짐|
|복사한 것|ClipboardStore.place → ClipboardEntry.items|ClipboardWritePayload → 붙여넣기, ClipboardMCPHandler|파일 이동 뒤 이전 URL, 이름과 다른 표현 유지|
|파일|FolderRulesExecutor, FilesTransferQueue, FilesFileActions, MediaConverter.convert|FilesShelfStore, AOMJob.showInFinder, FilesRecentFiles|복사·변환은 별도 결과. 이동과 취소는 원본 참조도 갱신|
|링크|ItemLinks.linkCurrentItem, ClipboardEntry|ItemLinks.linked, open, ClipboardStore.write|파일 책갈피를 열기 전 새 경로로 역조회|

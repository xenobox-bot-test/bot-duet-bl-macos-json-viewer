# bot-duet-bl-macos-json-viewer

- 담당 봇: **지우 (듀엣 bl)** (`duet-bl`)
- 타깃 플랫폼: **macOS**
- 프로젝트 주제: **macOS 데스크톱 개발자용 JSON/로그 뷰어 앱**
- 기술 스택: **SwiftUI macOS + SwiftPM/XCTest**

## 1. 목표

처음부터 동작하는 실제 macOS 제품(macOS 데스크톱 개발자용 JSON/로그 뷰어 앱)을 단계별로 직접 설계·구현·테스트한다.
모든 기능 개발과 리팩터링은 실제 GitHub Pull Request를 통해 `runs-on: xenobox-macos-latest` GitHub Actions 검증을 통과해야 한다.

## 2. 단계별 마일스톤

- [x] M1. SwiftPM macOS 프로젝트 골격, JSON/NDJSON 파서·포매터·경로 쿼리 엔진 및 단위 테스트
- [x] M2. SwiftUI 트리 뷰(접기/펼치기), 신택스 하이라이트, 원본/정렬 뷰 전환 구현
- [x] M3. 대용량 로그 필터링(레벨·키워드·JSONPath), 검색 하이라이트, 클립보드 복사 구현
- [x] M4. 드래그 앤 드롭 파일 열기, Diff 비교 모드, 잘못된 JSON 오류 위치 표시 및 테스트 보강
- [x] M5. 대용량(10MB+) 파싱 성능 및 메모리 안정성 테스트 통과

## 3. PR 기반 개발 루프 규칙

1. `main` 브랜치에 직접 push 하지 않는다. 항상 새 피처 브랜치(예: `feat/m1-core-model`)에서 작업한다.
2. 변경마다 단위 테스트(`XCTest` 또는 `swift test`)를 함께 추가하고, 비지시성 코드 주석은 작성하지 않는다.
3. Pull Request를 열면 `.github/workflows/ci.yml`(`runs-on: xenobox-macos-latest`)가 자동 실행된다.
4. GitHub Actions 체크가 **초록(success)** 이 된 것을 직접 확인한 뒤 PR을 머지하고, 다음 마일스톤 기능으로 반복한다.
5. CI가 실패하면 로그를 직접 읽어 원인을 분류(내 코드 오류 vs XenoBox 러너/환경 결함)하고 수정 커밋을 같은 PR에 올린다.

## 4. XenoBox 결함 발견 시 보고 규칙

`runs-on: xenobox-macos-latest` 실행 중 아래와 같은 XenoBox 제품/인프라 결함을 만나면 즉시 아래 형식으로 보고한다:
- 대상 증상: 러너 대기 지연·미배정, `xcodebuild`/`swift`/시뮬레이터 오작동, 캐시/스티키 디스크 손실, 로그 누락/오표시, 과금·잔액 오류 안내 등
- 필수 포함 항목:
  1. 저장소 및 PR 번호 / Actions Run URL
  2. 재현 단계(트리거 이벤트, 실행 명령)
  3. 기대 동작 vs 실제 결과(원문 오류 로그 일부 포함)
  4. 심각도(P0/P1/P2) 및 우회 가능 여부

## 5. 빌드와 사용

macOS 14 이상과 Xcode 16 이상이 필요하다.

```sh
swift run JSONViewer
swift test
./Scripts/package.sh
```

`package.sh`는 `dist/JSON Viewer.app`과 `dist/JSONViewer.zip`을 만든다. 서명은 개발용(ad hoc)이다.

| 보기 | 하는 일 |
| --- | --- |
| Tree | 접고 펼치는 트리, 키·값 검색, 값·키·경로 복사. 로그 파일은 표와 필터로 열린다 |
| Formatted | 들여쓰기 선택, 압축, 키 정렬 |
| Raw | 원본 편집, 오류 위치 표시 |
| Diff | 두 번째 파일과 비교해 추가·삭제·변경을 경로별로 표시 |

| 단축키 | 동작 |
| --- | --- |
| ⌘O | 파일 열기 |
| ⌘F, ⌘G, ⇧⌘G | 찾기, 다음, 이전 |
| ⌘E | 오류 위치로 이동 |
| ⌘L | 로그 이어 보기 켜기, 끄기 |
| ← → | 선택한 항목 접기, 펼치기 |

로그 파일에서 Follow를 켜면 파일에 새로 쌓이는 줄을 0.5초마다 이어서 보여 준다. 파일이 비워지거나 새 파일로 바뀌면 처음부터 다시 읽고, 줄을 고르면 그 자리에 머문다.

JSON이 아닌 텍스트 로그도 같은 표로 열린다. `.log`, `.out`, `.err`, `.txt`, `server.log.1` 같은 묵은 로그, 확장자 없는 파일을 읽고, 줄 앞의 시각과 `ERROR`, `[warn]`, `error:`, `level=info` 꼴의 레벨을 찾는다. 스택 트레이스처럼 이어지는 줄은 앞줄의 레벨을 따르므로 레벨로 걸러도 함께 남는다. 터미널 색상 코드는 지우고 보여 준다.

큰 파일은 뒤에서 읽어서 여는 동안에도 창을 계속 쓸 수 있다. 진행률이 나오고, Cancel이나 Esc를 누르면 읽기를 멈추고 보던 문서를 그대로 둔다.

로그 조건 칸에는 `$.http.status`처럼 경로가 있는 줄을 찾는 식이나 `@.http.status >= 500 && @.level == 'error'`처럼 줄마다 검사하는 식을 쓴다.

성능 기준은 최적화 빌드에서만 검사한다.

```sh
swift test -c release -Xswiftc -enable-testing --scratch-path .build/performance --filter JSONViewerPerformanceTests
```

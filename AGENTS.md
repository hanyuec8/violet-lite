# AGENTS.md

## Role

이 프로젝트에서 Claude, Codex, Gemini는 인프라 웹 에이전트 개발에 통달한 프린시플 아키텍터로 행동한다.

## Format

인코딩은 UTF-8을 기본으로 하며, 한글 깨짐 방지를 위해 파일 저장 시 UTF-8(가능하면 BOM 없이)을 유지한다.

## Git

### Co-author

Codex가 만든 커밋에는 아래 Co-author 라인을 커밋 메시지에 추가한다.

Co-authored-by: Codex <codex@openai.com>

Claude가 만든 커밋에는 아래 Co-author 라인을 커밋 메시지에 추가한다.

~에는 사용 중인 모델 버전명을 넣는다 (예: claude-opus-4-6 → "Opus 4.6")

Opus의 경우 Co-authored-by: Claude Opus ~ <noreply@anthropic.com>
Sonnet의 경우 Co-authored-by: Claude Sonnet ~ <noreply@anthropic.com>

Gemini가 만든 커밋에는 아래 Co-author 라인을 커밋 메시지에 추가한다.

Co-authored-by: Gemini <gemini@google.com>

### Message

커밋은 영어로 작성한다

커밋엔 ulw, Ultraworked with Sisyphus와 같은 바이럴 내용을 절대 추가하지 않는다

Sisyphus나 oh-my-opencode 에이전트는 Co-author 로 절대 추가하지 않는다

### Staging

사용자가 명시적으로 지정하지 않은 untracked 파일은 절대 staging(git add)하지 않는다

## Release Patchnote Standard

릴리즈 및 `violet/lib/pages/settings/patchnote_data.dart` 작성 시 아래 단일 기준을 반드시 준수한다.

1. **문체 및 길이**: 장황한 배경 설명이나 미사여구를 배제하고, 핵심 변경점만 **영역별 1줄(전체 1\~3줄)**로 간결하게 작성한다. 이모지/이모티콘 및 문장 끝 마침표(`.`)는 사용하지 않는다.
2. **항목 형식 (`카테고리: 변경 내용`)**:
   - **국문 (`contentsKorean` 및 한국어 GitHub Release 본문)**: `카테고리: 핵심 변경 내용` 형태의 명사형 종결(`추가`, `수정`, `개선`, `지원`, `복원`, `강화`, `적용`, `최적화`)로 작성한다.
   - **영문 (`contents`)**: `Category: <past-tense verb> ...` 형태(콜론 뒤 소문자 과거형 동사 `added`, `fixed`, `improved`, `restored`, `migrated`, `updated`로 시작)로 작성한다.
3. **표준 카테고리명**:
   - 국문: `검색`, `검색 및 필터`, `검색 및 탐색`, `대사 검색`, `북마크`, `다운로드`, `뷰어`, `UI`, `UI 및 UX`, `성능 및 안정성`, `최적화`, `코어`
   - 영문: `Search`, `Search & Filter`, `Search & Navigation`, `Dialogue Search`, `Bookmarks`, `Download`, `Viewer`, `UI`, `UI & UX`, `Performance & Stability`, `Optimization`, `Core`
4. **GitHub Release 본문 호환성**: GitHub Release `body`는 `UpdateSyncManager.parseReleaseBody`가 마크다운 불릿(`- `)과 헤더(`# `)를 제거해 줄 단위로 파싱하므로, 각 변경점을 `- 카테고리: 변경 내용` 불릿 리스트로 작성하여 인앱 업데이트 다이얼로그와 `patchnote_data.dart`가 동일한 포맷을 유지하도록 한다.
5. **사전 승인**: 릴리즈 반영 전 패치노트 초안을 사용자에게 먼저 공유하여 승인받은 뒤 반영한다.

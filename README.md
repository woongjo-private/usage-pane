# usage-pane

Claude Code 의 5시간·주간 사용 한도를 프롬프트 바로 위 한 줄에 늘 보여 주는 mod.

```
5시간 37% ███░░░░░ 2시간 30분 · 주간 71.5% ██████░░ 2일 21시간
```

- 사용 % 와 막대, 리셋까지 남은 시간을 보여 준다. 50% 미만은 기본 글자색, 50% 이상 초록, 70% 이상 노랑, 80% 이상 주황, 90% 이상 빨강.
  - 테마 색 키에 주황이 없어 80% 단계만 원색(`#ff8700`)이고, 나머지는 밝은·어두운 테마를 따른다.
  - 전에는 70% 미만 초록·70% 경고색·90% 빨강 세 단계였다. 단계를 더 나눠 달라는 요청으로 바꿨다(2026-12-03).
- 창이 좁으면 막대를 빼고 숫자와 남은 시간만 보여 준다.
- `/usage-pane` 으로 우측 패널을 열면 리셋 시각, 컨텍스트, 이 세션 비용(API 환산)까지 보인다.

## 설치

터미널의 Claude Code 프롬프트에서:

```
/plugin install usage-pane --marketplace woongjo-private/usage-pane
```

셸에서:

```bash
claude plugin install usage-pane --marketplace woongjo-private/usage-pane
```

`Add marketplace?` 에는 `y`, 범위는 user 를 고르면 이후 모든 세션에서 동작한다.

데스크톱 앱 Code 탭에서는 `/plugin` 이 동작하지 않는다. 프롬프트 입력창 옆 + → Plugins → Add marketplace 에 `woongjo-private/usage-pane` 을 넣고 Add plugin 을 누른다.
터미널에서 user 범위로 설치한 mod 는 데스크톱 앱 Code 탭 세션에서도 동작한다.

## 갱신 주기

- 사용 % 는 Claude API 응답에 실려 오는 값이다. 턴이 끝날 때마다, 그리고 턴 중에도 1%p 이상 움직이면 갱신된다. 응답이 없으면 바뀌지 않는다.
- 마지막 측정값을 저장해 두어 새 세션도 첫 응답 전에 바로 보여 준다. 다른 세션이 더 최근에 잰 값은 1분마다 가져온다.
- 리셋까지 남은 시간은 1분마다 줄어든다. 리셋 시각이 지나면 0% 로 바뀐다.
- claude.ai 웹·모바일에서 쓴 양은 이 컴퓨터의 Claude Code 세션이 다음 응답을 받을 때 반영된다.

## 알아 둘 것

- 한도는 구독(Pro·Max·Team) 계정에서만 제공된다. 측정값이 없으면 한 줄을 그리지 않는다.
- 리셋 시각은 KST(UTC+9) 기준으로 보여 준다.
- Claude Code 2.1.308 에서 만들고 확인했다. mod(function hooks) 를 지원하지 않는 이전 버전에서는 동작하지 않는다.

## 채팅에서도 보기 — 메뉴 막대 앱 (`menubar/`)

usage-pane 은 Claude Code 안에서만 동작한다. 데스크톱 앱 Chat 탭이나 claude.ai 웹에서 채팅할 때도 한도를 보려면
메뉴 막대 앱 UsageBar 를 쓴다. Claude와 Codex의 사용량을 각각 한 줄씩, 총 두 줄로 표시한다.
각 숫자는 **남은 비율이 아니라 사용한 비율**이다.
메뉴 막대와 상세 메뉴의 사용 비율은 정수로 반올림해 표시한다. 5시간 영역은 `100%`가 들어가는 폭으로 고정해 두 줄의 `주간` 시작 위치를 맞춘다.

```
Claude  5시간 29% · 주간 44%
Codex   5시간 12% · 주간 35%
```

```bash
./menubar/build.sh
open menubar/build/UsageBar.app
```

- Xcode Command Line Tools 의 `swiftc` 만 쓴다. 따로 설치할 것은 없다.
- 로그인할 때 켜려면 시스템 설정 → 일반 → 로그인 항목 → + 에서 `UsageBar.app` 을 추가한다.
- 메뉴를 열면 Claude Code와 Codex 각각의 사용 %·리셋 시각·측정 시각이 보인다.
- 메뉴 막대의 사용 % 색은 mod 와 같다: 50% 미만 기본 글자색, 50% 이상 초록, 70% 이상 노랑, 80% 이상 주황, 90% 이상 빨강. 색은 반올림해 보이는 정수로 고르므로 69.6% 는 `70%` 노랑이다.
  - 전에는 70% 이상 주황·90% 이상 빨강 두 단계였고, 반올림 전 값으로 골라 `70%` 로 보여도 기본색인 경우가 있었다. mod 와 함께 바꿨다(2026-12-03).
- 측정한 지 오래된 값도 흐리게 그리지 않는다. 15분이 지나면 흐리게 그렸는데, 채팅만 쓰는 동안 고장처럼 보여 뺐다(2026-11-02). 측정 시각은 메뉴에서 확인한다.
- Codex 조회 실패 시 이전 값을 그대로 두고 `!`를 붙인다. 오류 내용은 메뉴에서 확인한다.
- 플랜에 없는 창이나 아직 확인하지 못한 값은 `—`로 표시한다. 예를 들어 Codex Pro 100 처럼 주간 한도만 있는 플랜이면 메뉴 막대는 `5시간 — · 주간 4%`, 메뉴는 `5시간 한도 없음 — 이 플랜은 주간 한도만 있습니다` 가 정상이다.
  - 전에는 메뉴에 `— (계정에서 제공하지 않음)` 으로 적었는데 플랜에 따라 원래 없는 창이라 어색해 바꿨다(2026-12-02).
- 메뉴의 Claude Code·Codex 제목 옆에 쓰는 플랜과 정가를 붙인다(예: `Claude Code · Team Premium · 월 $125 (연간 결제 시 $100)`, `Codex · Pro 100 · 월 ₩159,000`).
  - Claude: Claude Code 가 `~/.claude.json` 의 `oauthAccount` 에 남기는 `organizationType`·`seatTier`·`userRateLimitTier` 를 읽는다. 토큰은 이 파일에 없다. 좌석 종류(`team_tier_1` = Premium 등)는 Claude Code 가 쓰는 표를 옮겼다.
  - Codex: 사용량 조회 응답(`account/rateLimits/read`)의 `planType` 을 쓴다. 따로 호출하지 않는다. `prolite`·`pro`·`promax` = Pro 100·200·500 은 Codex CLI 의 표시 이름 표에서 확인했다.
  - **가격은 어느 응답에도 없어 공식 페이지를 보고 `menubar/Plans.swift` 에 손으로 적었다(2026-12-02, 한국에서 본 금액).** 가격이 바뀌면 그 파일만 고친다. 페이지에 금액이 없는 플랜(Codex Pro 200·500)과 모르는 값은 이름만 보인다.
  - 처음엔 `Team (Max 5x)`·`Pro Lite` 로 적었다가, 좌석 종류와 Pro 등급을 프로그램 안의 표로 확인해 바꿨다(같은 날).
- `UsageBar --once` 는 메뉴 막대 없이 한 번 읽어 메뉴 막대 글자와 메뉴 내용을 출력한다.
- `./menubar/test.sh` 는 저장값·글자·주기·Codex 창 구분과 가짜 CLI를 이용한 초기화/조회/오류/시간 초과, 임시 원격·clone 으로 업데이트 확인·적용을 확인한다. `--preview`를 붙이면 두 줄과 "지금 새로고침" 항목(보통·강조)의 밝은/어두운 테마 미리보기도 `menubar/build/`에 저장한다.

### 갱신 주기

- 메뉴 → 갱신 주기에서 1·3·5·10·30분 중에 고르거나, "직접 입력…"에 분 단위 정수(1~1440)를 넣는다. 기본은 1분이다.
- 바꾸면 바로 한 번 갱신하고 그때부터 새 주기로 세며, 다음 실행에도 유지된다. 메뉴를 열 때와 잠자기에서 깰 때도 갱신한다.
- 메뉴의 "지금 새로고침"은 눌러도 메뉴를 닫지 않고, 다시 읽은 값을 그 자리에서 보여 준다. Codex 조회 중에는 Codex 측정 시각 줄이 "사용량 조회 중…"으로 바뀌고 줄 수는 그대로라 아래 항목이 밀리지 않는다.
  - 일반 메뉴 항목은 누르면 메뉴가 닫혀서 이 항목만 직접 그린다. 모양은 macOS 27.2 의 일반 항목에서 잰 치수(줄 24pt, 강조 모서리 7pt 등)를 따른다.
- 셸에서는 `defaults write io.github.woongjo-private.usage-bar refreshMinutes -int <분>` 으로 주고 앱을 다시 켠다.
- Claude는 저장 파일을 다시 읽고, Codex는 백그라운드에서 사용량만 조회한다. Codex 조회가 늦거나 실패해도 메뉴 막대와 Claude 표시는 계속 동작한다.

### 업데이트

여러 기기에 clone 해서 쓰므로, 한 기기에서 main 에 푸시한 변경을 다른 기기는 메뉴에서 받는다.

- 메뉴 아래쪽 항목이 평소엔 `버전 6fbcf85 · 최신` 으로 눌리지 않는다. main 에 새 커밋이 감지되면 `업데이트 설치 — 새 커밋 N개` 로 바뀌어 눌린다. 마우스를 올리면 받을 커밋 제목이 보인다.
- 자동으로 적용하지 않는다. 누르면 받아서(fast-forward) `menubar/test.sh` → `menubar/build.sh` 를 돌리고 앱을 다시 켠다. `menubar/` 가 바뀌지 않은 커밋(README·mod)은 받기만 하고 앱은 그대로 둔다. mod 변경은 새 Claude Code 세션부터 반영된다.
- 확인은 앱을 켤 때, 1시간마다, 메뉴를 열 때(마지막 확인이 5분 넘었을 때), 잠자기에서 깰 때 한다. `git fetch` 만 해서 작업 트리는 건드리지 않는다.
- 함께 올리는 clone: 앱이 선 저장소(`<repo>/menubar/build/UsageBar.app`)와, `~/.claude/settings.json` 의 `env.CLAUDE_CODE_PLUGIN_DIRS` 경로 중 원격이 같은 clone(mod). 앱을 저장소 밖으로 복사해 쓰면 업데이트하지 않는다.
- 새 커밋을 판단하는 기준은 앱을 빌드한 커밋이다. `build.sh` 가 앱 Info.plist 의 `UsageBarCommit` 에 남긴다. main 보다 앞선 로컬 빌드는 업데이트로 보지 않는다.
- 받을 clone 이 main 이 아니거나, 커밋 안 한 변경(추적 중인 파일)·푸시 안 한 커밋이 있으면 받지 않고 그 이유를 메뉴에 보인다. untracked 파일은 막지 않는다.
- 테스트가 깨지면 빌드하지 않는다. `build.sh` 는 새 앱을 `build/UsageBar.next.app` 에 다 만든 뒤 바꿔 넣으므로 빌드가 실패해도 지금 앱이 남는다. 실패하면 `업데이트 다시 시도 — <이유>` 로 남고 다시 누를 수 있다. 로그는 `~/Library/Logs/UsageBar-update.log`.
- 셸에서는 `UsageBar --check-update` 로 확인만, `UsageBar --update` 로 받기·테스트·빌드까지 한다(앱은 다시 켜지 않는다).

### Claude 수치 출처

- usage-pane 이 남기는 마지막 측정값(`~/.claude/plugins/store/usage-pane_*.json`)을 읽는다. 이 값은 Claude Code 세션이
  응답을 받을 때마다 바뀐다. 그래서 **채팅에서만 쓴 양은 다음에 Claude Code 세션이 응답을 받을 때 반영된다.**
- Claude Code `/usage` 가 쓰는 `GET https://api.anthropic.com/api/oauth/usage` 를 직접 조회하면 채팅 사용량도 바로
  반영되지만 넣지 않았다. 키체인의 CLI 로그인 토큰(`Claude Code-credentials`)이 필요한데, 데스크톱 앱만 쓰면 이 토큰이
  만료된 채로 남는다 (2026-10-29 확인: `expiresAt` 0, API 401). 토큰을 앱이 대신 갱신하지 않기로 했고, 이 조회는 쓰지 않기로 결정했다.

### Codex 수치 출처

- 기존 Codex 로그인을 이용해 `codex app-server`의 [`account/rateLimits/read`](https://learn.chatgpt.com/docs/app-server#6-rate-limits-chatgpt)를 호출한다. API 키를 추가하거나 인증 파일/키체인 토큰을 직접 읽지 않는다.
- `initialize` → `initialized` → `account/rateLimits/read`만 사용한다. 새 채팅이나 AI 요청을 만들지 않으며, 조회 뒤 서버를 종료한다. 조회 제한 시간은 15초다.
- ChatGPT/Codex 앱에 포함된 CLI, PATH, Homebrew 설치 경로를 찾는다. 별도 경로가 필요하면 실행 환경에 `CODEX_CLI_PATH=/절대/경로/codex`를 지정할 수 있다.
- `rateLimitsByLimitId.codex`를 우선하고 구버전의 `rateLimits`도 지원한다. 창의 길이가 300분이면 5시간, 10080분이면 주간으로 표시한다. `primary`가 주간일 수 있으므로 위치로 추측하지 않는다.
- 없는 창을 0%나 무제한으로 해석하지 않는다. 리셋 시각이 지난 Codex 값은 새 조회 전까지 `—`로 표시한다.
- 로그인·네트워크 오류는 메뉴에서 안내한다. 별도 계정으로 로그인한 CLI를 지정하면 그 계정의 사용량이 표시되므로 데스크톱 앱과 같은 계정인지 확인한다.

### Codex 입력창 위 표시

Claude mod의 `ui.render / AbovePrompt`는 Claude 전용이다. GPT 앱의 Codex 플러그인에는 현재 같은 위치에 UI를 삽입하는 공개 훅이 확인되지 않았다.
공식 [Plugin Extensions](https://developers.openai.com/plugins/build/extensions)는 대화 옆 패널 등을 제공한다. 메뉴 막대 표시는 Codex의 새 채팅에서도 계속 볼 수 있다.

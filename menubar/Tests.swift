// UsageBar 의 순수 함수(저장값 읽기·글자 만들기·주기 입력)를 확인한다. 실행: ./menubar/test.sh
import AppKit

func json(_ s: String) -> [String: Any] {
  try! JSONSerialization.jsonObject(with: Data(s.utf8)) as! [String: Any]
}

@main
struct Tests {
  static func main() {
    var failed = 0
    func check(_ ok: Bool, _ name: String) {
      print(ok ? "ok   \(name)" : "FAIL \(name)")
      if !ok { failed += 1 }
    }

    // 직접 입력
    check(parseMinutes("15") == 15, "parseMinutes: 정수")
    check(parseMinutes(" 15분 ") == 15, "parseMinutes: 공백과 '분' 은 받는다")
    check(parseMinutes("1") == 1 && parseMinutes("1440") == 1440, "parseMinutes: 경계값")
    check(parseMinutes("0") == nil && parseMinutes("1441") == nil, "parseMinutes: 범위 밖은 거른다")
    check(parseMinutes("1.5") == nil && parseMinutes("abc") == nil && parseMinutes("") == nil, "parseMinutes: 소수·글자·빈칸은 거른다")

    // 저장된 주기
    check(clampMinutes(0) == DEFAULT_MINUTES, "clampMinutes: 저장값 없으면 기본값")
    check(clampMinutes(-5) == DEFAULT_MINUTES, "clampMinutes: 음수는 기본값")
    check(clampMinutes(45) == 45, "clampMinutes: 범위 안은 그대로")
    check(clampMinutes(99_999) == MAX_MINUTES, "clampMinutes: 너무 길면 하루로")
    check(minutesText(45) == "45분" && minutesText(90) == "1시간 30분", "minutesText")

    // usage-pane 저장 파일 (2026-10-29 실제 파일과 같은 모양)
    let held = parseStore(json("""
    {"limits": {"windows": [
      {"kind": "five_hour", "percentUsed": 27, "resetsAt": "2026-10-29T09:50:00.000Z"},
      {"kind": "seven_day", "percentUsed": 71.5, "resetsAt": "2026-11-02T00:00:00.000Z"},
      {"kind": "spend_limit", "percentUsed": 10}
    ], "measuredAt": 1793263295755}}
    """))
    check(held?.windows.map(\.kind) == ["five_hour", "seven_day", "spend_limit"], "parseStore: 창 목록")
    check(held?.windows[1].percentUsed == 71.5 && held?.windows[2].resetsAt == nil, "parseStore: 사용 %·리셋 시각 없는 창")
    check(held.map { abs($0.measuredAt.timeIntervalSince1970 - 1_793_263_295.755) < 0.001 } ?? false, "parseStore: measuredAt 은 ms")
    check(parseStore(json(#"{"other": 1}"#)) == nil, "parseStore: limits 없으면 nil")

    // 메뉴 막대 글자
    let now = parseDate("2026-10-29T09:00:00Z")!
    let bar = barParts(held, now: now).map { "\($0.label) \($0.used.map(percentText) ?? "—")" }
    check(bar == ["5시간 27%", "주간 72%"], "barParts: 5시간·주간만, 정수로 순서대로")

    // 리셋이 지난 창은 0%
    let later = parseDate("2026-10-29T10:00:00Z")!
    check(usedOf(held!.windows[0], now: later) == 0, "usedOf: 리셋 지나면 0%")
    check(percentText(43.5) == "44%" && percentText(27.0) == "27%" && percentText(100) == "100%", "percentText: 정수로 반올림")

    // 사용량 색: 50% 미만 기본, 50 초록·70 노랑·80 주황·90 빨강. 보이는 정수 기준.
    let tones: [(Double, NSColor?)] = [
      (49.4, nil), (49.5, .systemGreen), (69.4, .systemGreen), (69.5, .systemYellow), (79.4, .systemYellow),
      (79.5, .systemOrange), (89.4, .systemOrange), (89.5, .systemRed), (100, .systemRed),
    ]
    for (used, color) in tones {
      check(toneColor(used) == color, "toneColor: \(used)% → \(percentText(used)) 단계 색")
    }

    // 오래된 측정값도 흐리게 그리지 않는다
    let oldRow = statusRow("Claude", limits: held, now: held!.measuredAt.addingTimeInterval(60 * 60))
    var colors: [NSColor] = []
    oldRow.enumerateAttribute(.foregroundColor, in: NSRange(location: 0, length: oldRow.length)) { value, _, _ in
      if let color = value as? NSColor { colors.append(color) }
    }
    check(colors.contains(.labelColor) && !colors.contains(.secondaryLabelColor), "statusRow: 한 시간 지난 측정값도 흐리게 그리지 않는다")

    // Codex 창의 기간과 버킷을 기준으로 구분한다. primary/secondary 위치로 추측하지 않는다.
    let both = parseCodexLimits(json("""
    {"rateLimitsByLimitId":{"codex":{
      "primary":{"usedPercent":12.5,"windowDurationMins":300,"resetsAt":1793278800},
      "secondary":{"usedPercent":43,"windowDurationMins":10080,"resetsAt":1793577600}
    }},"rateLimits":{"primary":{"usedPercent":99,"windowDurationMins":300}}}
    """), measuredAt: now)!
    check(both.windows.map(\.kind) == ["five_hour", "seven_day"], "Codex: 300분·10080분 창")
    check(both.windows[0].percentUsed == 12.5, "Codex: 여러 버킷 응답을 레거시보다 우선")
    check(both.windows[0].resetsAt?.timeIntervalSince1970 == 1_793_278_800, "Codex: 리셋 시각은 초")
    let weekly = parseCodexLimits(json("""
    {"rateLimitsByLimitId":{"codex":{"primary":{"usedPercent":4,"windowDurationMins":10080},"secondary":null}}}
    """), measuredAt: now)!
    check(weekly.windows.map(\.kind) == ["seven_day"], "Codex: primary에 주간만 제공하는 계정")
    check(barText("Codex", limits: weekly, now: now, codex: true) == "Codex  5시간 — · 주간 4%", "Codex: 없는 5시간 창을 0%로 표시하지 않는다")
    check(barText("Claude", limits: nil, now: now) == "Claude  5시간 — · 주간 —", "두 창 모두 없을 때도 줄을 유지")
    let swapped = parseCodexLimits(json("""
    {"rateLimits":{"primary":{"usedPercent":40,"windowDurationMins":10080},"secondary":{"usedPercent":20,"windowDurationMins":300}}}
    """), measuredAt: now)
    check(barText("Codex", limits: swapped, now: now, codex: true) == "Codex  5시간 20% · 주간 40%", "Codex: 레거시 응답·창 순서가 바뀌어도 정상")
    check(parseCodexLimits(json(#"{"rateLimitsByLimitId":{"codex_other":{}},"rateLimits":{}}"#), measuredAt: now) == nil,
      "Codex: 다른 모델 버킷을 일반 한도로 쓰지 않는다")
    check(parseCodexLimits(json(#"{"rateLimits":{"limitId":"codex_other"}}"#), measuredAt: now) == nil,
      "Codex: 레거시 다른 버킷도 거른다")
    check(parseCodexLimits(json(#"{"rateLimits":{"primary":{"usedPercent":25,"windowDurationMins":15}}}"#), measuredAt: now)?.windows.isEmpty == true,
      "Codex: 15분 창을 5시간으로 표시하지 않는다")
    check(parseCodexLimits(json(#"{"rateLimits":{"primary":{"usedPercent":-1,"windowDurationMins":300}}}"#), measuredAt: now)?.windows.isEmpty == true,
      "Codex: 잘못된 비율은 없는 값으로 처리")
    let expired = Limits(windows: [UsageWindow(kind: "five_hour", percentUsed: 90, resetsAt: now)], measuredAt: now)
    check(barParts(expired, now: later, codex: true)[0].used == nil, "Codex: 리셋 뒤 새 조회 전에는 미확인")
    check(menuLines(weekly, now: now, codex: true).first?.text == "5시간 한도 없음 — 이 플랜은 주간 한도만 있습니다", "Codex: 플랜에 없는 창은 메뉴에서 설명")
    let emptyCodex = Limits(windows: [], measuredAt: now)
    check(menuLines(emptyCodex, now: now, codex: true).first?.text == "5시간·주간 한도 정보가 없습니다", "Codex: 창이 하나도 없으면 정보 없음")

    // 플랜 (2026-12-02 실제 값: Claude claude_team + team_tier_1, Codex prolite)
    check(claudePlan(["organizationType": "claude_team", "seatTier": "team_tier_1", "userRateLimitTier": "default_claude_max_5x"])
      == PlanInfo(name: "Team Premium", price: "월 $125 (연간 결제 시 $100)"), "플랜: Claude team_tier_1 = Team Premium 좌석")
    check(claudePlan(["organizationType": "claude_team", "seatTier": "team_standard"])?.name == "Team Standard", "플랜: Claude Team Standard 좌석")
    check(claudePlan(["organizationType": "claude_team", "seatTier": "team_new"]) == PlanInfo(name: "Team", price: nil), "플랜: 모르는 좌석은 가격 없이 Team")
    check(claudePlan(["organizationType": "claude_max", "userRateLimitTier": "default_claude_max_20x"])?.name == "Ultra"
      && claudePlan(["organizationType": "claude_max", "userRateLimitTier": "default_claude_max_5x"])?.name == "Max", "플랜: 개인 Max 5x = Max, 20x = Ultra")
    check(claudePlan(["organizationType": "claude_pro"])?.price == "월 $22 (연간 결제 시 $19)", "플랜: Claude Pro 가격")
    check(claudePlan(["organizationType": "claude_newplan"]) == PlanInfo(name: "newplan", price: nil) && claudePlan([:]) == nil,
      "플랜: 모르는 Claude 값은 이름만, 없으면 표시 안 함")
    check(codexPlan("prolite") == PlanInfo(name: "Pro 100", price: "월 ₩159,000") && codexPlan("pro")?.name == "Pro 200"
      && codexPlan("promax")?.name == "Pro 500", "플랜: Codex prolite·pro·promax = Pro 100·200·500")
    check(codexPlan("newplan") == PlanInfo(name: "newplan", price: nil) && codexPlan("unknown") == nil && codexPlan(nil) == nil,
      "플랜: 모르는 Codex 값은 이름만, unknown 이면 표시 안 함")
    check(providerTitle("Codex", plan: PlanInfo(name: "Pro 100", price: "월 ₩159,000")) == "Codex · Pro 100 · 월 ₩159,000"
      && providerTitle("Codex", plan: PlanInfo(name: "Pro 200", price: nil)) == "Codex · Pro 200"
      && providerTitle("Codex", plan: nil) == "Codex", "플랜: 메뉴 제목")
    let prolite = parseCodexLimits(json("""
    {"rateLimitsByLimitId":{"codex":{"limitId":"codex","primary":{"usedPercent":30,"windowDurationMins":10080,"resetsAt":1796372767},"secondary":null,"planType":"prolite"}}}
    """), measuredAt: now)
    check(prolite?.plan == "prolite" && prolite?.windows.map(\.kind) == ["seven_day"], "플랜: Codex 사용량 응답의 planType")

    // 메뉴를 연 채로 새로고침하므로 조회 중에도 줄 수가 같아야 아래 항목이 밀리지 않는다.
    for (name, held) in [("값 있음", both), ("값 없음", nil)] as [(String, Limits?)] {
      let idle = codexMenuLines(held, now: now, error: nil, refreshing: false)
      let busy = codexMenuLines(held, now: now, error: nil, refreshing: true)
      check(busy.count == idle.count && busy.last?.text == "사용량 조회 중…", "Codex 조회 중: 줄 수 유지 (\(name))")
      check(busy.dropLast().map(\.text) == idle.dropLast().map(\.text), "Codex 조회 중: 마지막 줄만 바꾼다 (\(name))")
    }
    let failedLines = codexMenuLines(both, now: now, error: .timedOut, refreshing: true)
    check(failedLines.contains { $0.text == CodexReadError.timedOut.description } && !failedLines.contains { $0.text == "사용량 조회 중…" },
      "Codex 조회 중: 오류가 있으면 오류를 표시")

    // 실제 파이프 통신 검증: 가짜 CLI는 initialize → initialized → account/rateLimits/read만 허용한다.
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("usagebar-tests-\(UUID().uuidString)")
    try! FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    // 끝의 exit() 는 defer 를 건너뛰므로 exit 직전에 지운다. 업데이트마다 test.sh 가 돌아 남으면 쌓인다.
    func server(_ name: String, _ script: String) -> URL {
      let url = directory.appendingPathComponent(name)
      try! ("#!/bin/sh\n" + script).write(to: url, atomically: true, encoding: .utf8)
      try! FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
      return url
    }
    let ok = server("ok", #"""
    IFS= read -r line
    case "$line" in *'"method":"initialize"'*) ;; *) exit 1 ;; esac
    printf '%s\n' '{"method":"notice","params":{}}' '{"id":1,"result":{}}'
    IFS= read -r line
    case "$line" in *'"method":"initialized"'*) ;; *) exit 2 ;; esac
    IFS= read -r line
    case "$line" in *'account\/rateLimits\/read'*|*'account/rateLimits/read'*) ;; *) exit 3 ;; esac
    printf '%s\n' '{"id":2,"result":{"rateLimits":{"primary":{"usedPercent":4,"windowDurationMins":10080}}}}'
    """#)
    switch readCodex(executable: ok, timeout: 3) {
    case .success(let result): check(result.windows.first?.percentUsed == 4, "Codex 파이프: 초기화·알림 무시·조회·종료")
    case .failure(let error): check(false, "Codex 파이프: \(error)")
    }
    let denied = server("denied", #"""
    IFS= read -r line
    printf '%s\n' '{"id":1,"error":{"code":-1,"message":"denied"}}'
    """#)
    if case .failure(.queryFailed) = readCodex(executable: denied) { check(true, "Codex 파이프: 서버 오류") }
    else { check(false, "Codex 파이프: 서버 오류") }
    let sleeping = server("timeout", "exec /bin/sleep 30\n")
    let start = ProcessInfo.processInfo.systemUptime
    if case .failure(.timedOut) = readCodex(executable: sleeping, timeout: 0.2) { check(true, "Codex 파이프: 응답 없는 서버 시간 제한") }
    else { check(false, "Codex 파이프: 시간 제한") }
    check(ProcessInfo.processInfo.systemUptime - start < 3, "Codex 파이프: 자식 프로세스 종료까지 제한")
    if case .failure(.cliNotFound) = readCodex(executable: nil) { check(true, "Codex CLI 없는 환경") }
    else { check(false, "Codex CLI 없는 환경") }

    // 업데이트 — 경로·설정·메뉴 글자
    check(repoRoot(ofApp: URL(fileURLWithPath: "/r/usage-pane/menubar/build/UsageBar.app"))?.path == "/r/usage-pane", "업데이트: 앱 위치로 저장소 찾기")
    check(repoRoot(ofApp: URL(fileURLWithPath: "/Applications/UsageBar.app")) == nil, "업데이트: 저장소 밖에 둔 앱은 업데이트하지 않는다")
    check(pluginDirs(settings: json(#"{"env":{"CLAUDE_CODE_PLUGIN_DIRS":"~/.claude/mods/usage-pane"}}"#), home: "/Users/u") == ["/Users/u/.claude/mods/usage-pane"],
      "업데이트: mod 경로의 ~ 를 펼친다")
    check(pluginDirs(settings: json(#"{"env":{"CLAUDE_CODE_PLUGIN_DIRS":"/a:/b"}}"#), home: "/h") == ["/a", "/b"], "업데이트: mod 경로 여러 개")
    check(pluginDirs(settings: json(#"{"env":{}}"#), home: "/h").isEmpty, "업데이트: mod 경로가 없으면 앱 저장소만")
    check(sameRemote("https://github.com/woongjo-private/usage-pane.git", "https://github.com/woongjo-private/usage-pane/"), "업데이트: 원격 주소의 .git·끝 / 무시")
    check(!sameRemote("https://github.com/a/b.git", "https://github.com/a/c.git") && !sameRemote("", ""), "업데이트: 다른 원격은 함께 올리지 않는다")
    let samplePlan = UpdatePlan(commits: ["def5678 b", "abc1234 a"], behind: [], rebuild: true, target: "def5678")
    let latestText = updateItemText(.latest, version: "6fbcf85abcdef")
    check(latestText.title == "버전 6fbcf85 · 최신" && !latestText.enabled, "업데이트 메뉴: 최신이면 버전만, 눌리지 않는다")
    let availableText = updateItemText(.available(samplePlan), version: "6fbcf85")
    check(availableText.title == "업데이트 설치 — 새 커밋 2개" && availableText.enabled, "업데이트 메뉴: 새 커밋이 있으면 눌린다")
    for state in [UpdateState.unknown, .checking, .unavailable("x"), .applying("빌드 중…")] {
      check(!updateItemText(state, version: nil).enabled, "업데이트 메뉴: 새 버전이 감지되지 않으면 눌리지 않는다 (\(state))")
    }
    check(updateItemText(.applyFailed(plan: samplePlan, reason: "테스트 실패"), version: nil).enabled, "업데이트 메뉴: 실패해도 받을 커밋이 남으면 다시 누를 수 있다")

    // 업데이트 — 임시 원격과 clone 두 개(앱·mod)로 실제 git 을 돌린다
    UPDATE_LOG = directory.appendingPathComponent("update.log")
    @discardableResult
    func g(_ dir: URL, _ args: String...) -> String {
      let r = git(["-c", "user.name=t", "-c", "user.email=t@example.invalid", "-c", "commit.gpgsign=false"] + args, in: dir)
      if !r.ok { print("     git \(args.joined(separator: " ")) 실패: \(r.output)") }
      return r.output.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    func put(_ dir: URL, _ path: String, _ text: String) {
      let url = dir.appendingPathComponent(path)
      try! FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
      try! text.write(to: url, atomically: true, encoding: .utf8)
    }
    let ran = directory.appendingPathComponent("ran")
    func ranSteps() -> [String] {
      ((try? String(contentsOf: ran, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
    }
    let origin = directory.appendingPathComponent("origin.git")
    let seed = directory.appendingPathComponent("seed")
    g(directory, "init", "-q", "--bare", "-b", "main", origin.path)
    g(directory, "init", "-q", "-b", "main", seed.path)
    g(seed, "remote", "add", "origin", origin.path)
    func push(_ path: String, _ text: String, _ message: String) {
      put(seed, path, text)
      g(seed, "add", path)
      g(seed, "commit", "-q", "-m", message)
      g(seed, "push", "-q", "origin", "main")
    }
    // 가짜 test.sh·build.sh 는 실행된 단계를 ran 에 적는다.
    put(seed, "menubar/build.sh", "echo build >> '\(ran.path)'\n")
    g(seed, "add", "menubar/build.sh")
    push("menubar/test.sh", "echo test >> '\(ran.path)'\n", "v1")
    let appClone = directory.appendingPathComponent("app")
    let modClone = directory.appendingPathComponent("mod")
    g(directory, "clone", "-q", origin.path, appClone.path)
    g(directory, "clone", "-q", origin.path, modClone.path)
    let v1 = g(appClone, "rev-parse", "HEAD")
    let pair = [appClone, modClone]

    // settings.json 의 mod 경로 중 같은 원격만 함께 올린다
    let other = directory.appendingPathComponent("other")
    g(directory, "init", "-q", "-b", "main", other.path)
    g(other, "remote", "add", "origin", "https://example.invalid/other.git")
    let settingsFile = directory.appendingPathComponent("settings.json")
    put(directory, "settings.json", #"{"env":{"CLAUDE_CODE_PLUGIN_DIRS":"\#(modClone.path):\#(other.path):\#(appClone.path)"}}"#)
    check(updateClones(appRepo: appClone, settingsFile: settingsFile, home: "/h").map(\.path) == pair.map(\.standardizedFileURL.path),
      "업데이트: 앱 저장소 + 같은 원격의 mod clone")

    check(checkForUpdate(appRepo: appClone, clones: pair, builtCommit: v1) == .latest, "업데이트 확인: 새 커밋이 없으면 최신")
    if case .available(let plan) = checkForUpdate(appRepo: appClone, clones: pair, builtCommit: nil) {
      check(plan.rebuild && plan.behind.isEmpty, "업데이트 확인: 빌드 커밋을 모르면 다시 빌드")
    } else { check(false, "업데이트 확인: 빌드 커밋을 모르면 다시 빌드") }

    // README 만 바뀌면 받기만 하고 빌드하지 않는다. 받지 않은 파일(untracked)은 막지 않는다.
    put(modClone, "tsconfig.json", "{}")
    push("README.md", "v2", "v2 README")
    if case .available(let plan) = checkForUpdate(appRepo: appClone, clones: pair, builtCommit: v1) {
      check(plan.commits.count == 1 && plan.behind == pair && !plan.rebuild, "업데이트 확인: README 변경은 받기만")
    } else { check(false, "업데이트 확인: README 변경 감지") }
    check(performUpdate(appRepo: appClone, clones: pair, builtCommit: v1) == .success(.pulled) && ranSteps().isEmpty,
      "업데이트 적용: README 변경은 빌드 없이 받기만")
    check(g(appClone, "rev-parse", "HEAD") == g(seed, "rev-parse", "HEAD") && g(modClone, "rev-parse", "HEAD") == g(seed, "rev-parse", "HEAD"),
      "업데이트 적용: 두 clone 모두 main 으로")

    // menubar/ 가 바뀌면 빌드한 커밋부터 센다
    push("menubar/UsageBar.swift", "v3", "v3 menubar")
    if case .available(let plan) = checkForUpdate(appRepo: appClone, clones: pair, builtCommit: v1) {
      check(plan.commits.count == 2 && plan.rebuild, "업데이트 확인: menubar 변경은 다시 빌드, 빌드 커밋 이후 커밋 수")
    } else { check(false, "업데이트 확인: menubar 변경 감지") }
    check(performUpdate(appRepo: appClone, clones: pair, builtCommit: v1) == .success(.rebuilt) && ranSteps() == ["test", "build"],
      "업데이트 적용: 받은 뒤 테스트 → 빌드")
    let v3 = g(appClone, "rev-parse", "HEAD")
    check(checkForUpdate(appRepo: appClone, clones: pair, builtCommit: v3) == .latest, "업데이트 확인: 빌드 뒤 최신")
    check(performUpdate(appRepo: appClone, clones: pair, builtCommit: v3) == .success(.alreadyLatest) && ranSteps() == ["test", "build"],
      "업데이트 적용: 최신이면 받지도 빌드하지도 않는다")

    // 로컬에서 앞서 빌드한 개발 버전은 업데이트로 보지 않는다
    put(appClone, "menubar/UsageBar.swift", "local")
    g(appClone, "commit", "-q", "-am", "local")
    check(checkForUpdate(appRepo: appClone, clones: pair, builtCommit: g(appClone, "rev-parse", "HEAD")) == .latest,
      "업데이트 확인: main 보다 앞선 로컬 빌드는 최신")
    g(appClone, "reset", "-q", "--hard", "origin/main")

    // 막히는 경우: 커밋 안 한 변경, main 이 아닌 브랜치
    push("README.md", "v4", "v4 README")
    put(modClone, "README.md", "dirty")
    if case .blocked(let reason) = checkForUpdate(appRepo: appClone, clones: pair, builtCommit: v3) {
      check(reason.contains("커밋 안 한 변경"), "업데이트 확인: 커밋 안 한 변경이 있으면 막는다")
    } else { check(false, "업데이트 확인: 커밋 안 한 변경이 있으면 막는다") }
    g(modClone, "checkout", "-q", "--", "README.md")
    g(modClone, "checkout", "-q", "-b", "work")
    if case .blocked(let reason) = checkForUpdate(appRepo: appClone, clones: pair, builtCommit: v3) {
      check(reason.contains("main 브랜치가 아닙니다"), "업데이트 확인: main 이 아니면 막는다")
    } else { check(false, "업데이트 확인: main 이 아니면 막는다") }
    g(modClone, "checkout", "-q", "main")

    // 테스트가 깨지면 빌드하지 않는다
    try? FileManager.default.removeItem(at: ran)
    push("menubar/test.sh", "echo test >> '\(ran.path)'\nexit 1\n", "v5 broken test")
    check(performUpdate(appRepo: appClone, clones: pair, builtCommit: v3) == .failure(UpdateFailure(step: "테스트", reason: "테스트 실패")) && ranSteps() == ["test"],
      "업데이트 적용: 테스트 실패면 빌드하지 않는다")

    // 원격에 닿지 않으면 확인 실패
    g(modClone, "remote", "set-url", "origin", directory.appendingPathComponent("missing.git").path)
    if case .failed = checkForUpdate(appRepo: appClone, clones: pair, builtCommit: v3) { check(true, "업데이트 확인: 원격에 닿지 않으면 실패") }
    else { check(false, "업데이트 확인: 원격에 닿지 않으면 실패") }

    // 다시 켜기: 앞 프로세스가 끝난 뒤에만 명령을 실행한다
    let sleeper = Process()
    sleeper.executableURL = URL(fileURLWithPath: "/bin/sleep")
    sleeper.arguments = ["0.6"]
    try! sleeper.run()
    let marker = directory.appendingPathComponent("relaunched")
    let relaunchArgs = waitThenRun(pid: sleeper.processIdentifier, command: ["/usr/bin/touch", marker.path])
    let waiter = Process()
    waiter.executableURL = URL(fileURLWithPath: relaunchArgs[0])
    waiter.arguments = Array(relaunchArgs.dropFirst())
    try! waiter.run()
    usleep(300_000)
    check(!FileManager.default.fileExists(atPath: marker.path), "다시 켜기: 앞 프로세스가 살아 있으면 기다린다")
    sleeper.waitUntilExit()
    waiter.waitUntilExit()
    check(FileManager.default.fileExists(atPath: marker.path), "다시 켜기: 앞 프로세스가 끝나면 실행한다")

    if CommandLine.arguments.contains("--preview") {
      _ = NSApplication.shared
      for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
        NSAppearance(named: appearance)!.performAsCurrentDrawingAppearance {
          let rows = [statusRow("Claude", limits: held, now: now), statusRow("Codex", limits: weekly, now: now, codex: true)]
          let width = ceil(rows.map { $0.size().width }.max()!) + 12
          let image = NSImage(size: NSSize(width: width, height: 22))
          image.lockFocusFlipped(true)
          let bounds = NSRect(x: 0, y: 0, width: width, height: 22)
          NSColor.windowBackgroundColor.setFill()
          bounds.fill()
          drawStatusRows(rows, in: bounds)
          image.unlockFocus()
          let bitmap = NSBitmapImageRep(data: image.tiffRepresentation!)!
          try! bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "build/preview-\(name).png"))
          check(rows.allSatisfy { $0.size().height <= 11 }, "두 줄 22pt 메뉴 막대 높이: \(name)")

          // 메뉴를 닫지 않는 새로고침 항목: 보통·강조 상태를 위아래로 그린다.
          let item = StayOpenMenuItemView(title: "지금 새로고침", key: "r") {}
          item.frame.size.width = 200
          // 셀은 view 의 외관으로 색을 정하므로 시스템 테마가 아니라 미리보기 테마를 준다.
          item.appearance = NSAppearance(named: appearance)
          let pair = NSImage(size: NSSize(width: 200, height: 48), flipped: true) { rect in
            NSColor.windowBackgroundColor.setFill()
            rect.fill()
            for (row, highlighted) in [false, true].enumerated() {
              NSGraphicsContext.saveGraphicsState()
              let shift = NSAffineTransform()
              shift.translateX(by: 0, yBy: CGFloat(row) * 24)
              shift.concat()
              item.drawContents(highlighted: highlighted)
              NSGraphicsContext.restoreGraphicsState()
            }
            return true
          }
          let pairBitmap = NSBitmapImageRep(data: pair.tiffRepresentation!)!
          try! pairBitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "build/preview-refresh-\(name).png"))
        }
      }
    }

    try? FileManager.default.removeItem(at: directory)
    print(failed == 0 ? "모두 통과" : "\(failed)개 실패")
    exit(failed == 0 ? 0 : 1)
  }
}

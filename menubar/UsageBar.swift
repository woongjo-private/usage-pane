// UsageBar — Claude와 Codex의 5시간·주간 사용 한도를 macOS 메뉴 막대 두 줄에 보여 준다.
// 채팅(데스크톱 앱 Chat 탭, 웹)에서 쓴 양도 같은 한도에 잡히므로 Claude Code 밖에서도 보이게 한다.
//
// 수치는 usage-pane mod 가 Claude Code 응답마다 남기는 마지막 측정값(~/.claude/plugins/store)을 읽는다.
// 채팅에서만 쓴 양은 다음에 Claude Code 세션이 응답을 받을 때 반영된다.

import AppKit

struct UsageWindow {
  let kind: String
  let percentUsed: Double
  let resetsAt: Date?
}

struct Limits {
  let windows: [UsageWindow]
  let measuredAt: Date
  // Codex 사용량 조회 응답의 planType (Claude 저장값에는 없다)
  var plan: String? = nil
}

let STORE_DIR = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/plugins/store")
// usage-pane 이 $.store 에 남기는 파일 이름 앞부분
let STORE_PREFIX = "usage-pane_"

// 저장값을 다시 읽는 주기(분). 메뉴 → 갱신 주기에서 고르거나 직접 입력하면 UserDefaults 에 남는다.
// 기본 1분은 usage-pane 이 다른 세션의 측정값을 가져오는 주기와 같다.
let INTERVAL_KEY = "refreshMinutes"
let DEFAULT_MINUTES = 1
// 분 단위로 받고, 하루보다 긴 주기는 쓸 일이 없어 막는다.
let MIN_MINUTES = 1
let MAX_MINUTES = 1440
let MINUTE_CHOICES = [1, 3, 5, 10, 30]
// 리셋 여부는 읽기 주기와 상관없이 1분마다 다시 계산한다.
let RENDER_INTERVAL: TimeInterval = 60

// 한국어 사용자를 위한 도구라 리셋 시각은 KST 로 고정해 보여 준다 (usage-pane 과 같다).
let KST = TimeZone(identifier: "Asia/Seoul")!
let DAYS = ["일", "월", "화", "수", "목", "금", "토"]
let LABELS = [
  "five_hour": "5시간 사용량",
  "seven_day": "주간 사용량",
  "spend_limit": "지출 한도 사용량",
]
// 메뉴 막대에는 이 두 창만 그린다.
let SHORT_LABELS = ["five_hour": "5시간", "seven_day": "주간"]
let ORDER = ["five_hour", "seven_day"]

// MARK: - 수치 읽기

func parseDate(_ s: String?) -> Date? {
  guard let s else { return nil }
  let f = ISO8601DateFormatter()
  f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
  if let d = f.date(from: s) { return d }
  f.formatOptions = [.withInternetDateTime]
  return f.date(from: s)
}

func number(_ v: Any?) -> Double? {
  (v as? NSNumber)?.doubleValue
}

// usage-pane 저장 파일 형식: { limits: { windows: [{ kind, percentUsed: 0~100, resetsAt: ISO }], measuredAt: ms } }
func parseStore(_ obj: [String: Any]) -> Limits? {
  guard let limits = obj["limits"] as? [String: Any],
        let at = number(limits["measuredAt"]),
        let windows = limits["windows"] as? [[String: Any]] else { return nil }
  let parsed = windows.compactMap { w -> UsageWindow? in
    guard let kind = w["kind"] as? String, let used = number(w["percentUsed"]) else { return nil }
    return UsageWindow(kind: kind, percentUsed: used, resetsAt: parseDate(w["resetsAt"] as? String))
  }
  return Limits(windows: parsed, measuredAt: Date(timeIntervalSince1970: at / 1000))
}

// usage-pane 저장 파일이 여럿이면(설치 경로가 바뀐 경우) 가장 최근 측정값을 쓴다.
func readStore() -> Limits? {
  guard let names = try? FileManager.default.contentsOfDirectory(atPath: STORE_DIR.path) else { return nil }
  var best: Limits?
  for name in names where name.hasPrefix(STORE_PREFIX) && name.hasSuffix(".json") {
    guard let data = FileManager.default.contents(atPath: STORE_DIR.appendingPathComponent(name).path),
          let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let held = parseStore(obj) else { continue }
    if best == nil || held.measuredAt > best!.measuredAt { best = held }
  }
  return best
}

// MARK: - 플랜

// Claude Code 가 ~/.claude.json 의 oauthAccount 에 남기는 계정 정보에서 플랜 필드만 읽는다(토큰은 이 파일에 없다).
let CLAUDE_CONFIG = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude.json")
let CLAUDE_PLAN_NAMES = ["pro": "Pro", "max": "Max", "team": "Team", "enterprise": "Enterprise"]

// organizationType(claude_team 등)과 userRateLimitTier(default_claude_max_5x 등)로 이름을 만든다.
// 2026-12-02 실제 값: Team 좌석 = claude_team + default_claude_max_5x → "Team (Max 5x)". 모르는 값은 원래 값을 그대로 보인다.
func claudePlanLabel(_ account: [String: Any]) -> String? {
  let org = (account["organizationType"] as? String).flatMap { value -> String? in
    let name = value.hasPrefix("claude_") ? String(value.dropFirst("claude_".count)) : value
    return name.isEmpty ? nil : name
  }
  let tier = (account["userRateLimitTier"] as? String).flatMap { value -> String? in
    guard let r = value.range(of: "claude_max_"), r.upperBound < value.endIndex else { return nil }
    return "Max \(value[r.upperBound...])"
  }
  switch (org, tier) {
  case ("max"?, let tier?): return tier
  case (let org?, let tier?): return "\(CLAUDE_PLAN_NAMES[org] ?? org) (\(tier))"
  case (let org?, nil): return CLAUDE_PLAN_NAMES[org] ?? org
  case (nil, let tier?): return tier
  case (nil, nil): return nil
  }
}

func readClaudePlan() -> String? {
  guard let data = FileManager.default.contents(atPath: CLAUDE_CONFIG.path),
        let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
        let account = obj["oauthAccount"] as? [String: Any] else { return nil }
  return claudePlanLabel(account)
}

// 2026-12-02 실제 값: "prolite". 모르는 값은 원래 값을 그대로 보인다.
let CODEX_PLAN_NAMES = ["free": "Free", "go": "Go", "plus": "Plus", "pro": "Pro", "prolite": "Pro Lite",
                        "team": "Team", "business": "Business", "enterprise": "Enterprise", "edu": "Edu"]

func codexPlanLabel(_ planType: String?) -> String? {
  guard let plan = planType, !plan.isEmpty, plan != "unknown" else { return nil }
  return CODEX_PLAN_NAMES[plan] ?? plan
}

func providerTitle(_ provider: String, plan: String?) -> String {
  plan.map { "\(provider) · \($0)" } ?? provider
}

// 저장값이 없거나(0) 범위를 벗어나면 기본값·경계값으로 맞춘다.
func clampMinutes(_ saved: Int) -> Int {
  saved > 0 ? min(MAX_MINUTES, max(MIN_MINUTES, saved)) : DEFAULT_MINUTES
}

func refreshMinutes() -> Int {
  clampMinutes(UserDefaults.standard.integer(forKey: INTERVAL_KEY))
}

// 직접 입력 값: "15", "15분" 은 받고 소수·범위 밖은 거른다.
func parseMinutes(_ input: String) -> Int? {
  var s = input.trimmingCharacters(in: .whitespaces)
  if s.hasSuffix("분") { s = String(s.dropLast()).trimmingCharacters(in: .whitespaces) }
  guard let m = Int(s), (MIN_MINUTES...MAX_MINUTES).contains(m) else { return nil }
  return m
}

// MARK: - 글자 만들기

func kstCalendar() -> Calendar {
  var c = Calendar(identifier: .gregorian)
  c.timeZone = KST
  return c
}

func clockText(_ d: Date) -> String {
  let c = kstCalendar().dateComponents([.hour, .minute], from: d)
  return String(format: "%02d:%02d", c.hour!, c.minute!)
}

func whenText(_ d: Date, now: Date) -> String {
  let cal = kstCalendar()
  if cal.isDate(d, inSameDayAs: now) { return clockText(d) }
  let c = cal.dateComponents([.month, .day, .weekday], from: d)
  return "\(c.month!)/\(c.day!)(\(DAYS[c.weekday! - 1])) \(clockText(d))"
}

func spanText(_ seconds: TimeInterval) -> String {
  let minutes = Int((seconds / 60).rounded(.up))
  let d = minutes / 1440
  let h = (minutes % 1440) / 60
  let m = minutes % 60
  return d > 0 ? "\(d)일 \(h)시간" : h > 0 ? "\(h)시간 \(m)분" : "\(m)분"
}

func minutesText(_ m: Int) -> String {
  spanText(Double(m) * 60)
}

// 리셋 시각이 지난 창은 새 측정 전까지 0% 로 본다.
func usedOf(_ w: UsageWindow, now: Date) -> Double {
  if let r = w.resetsAt, r <= now { return 0 }
  return w.percentUsed
}

func percentText(_ p: Double) -> String {
  "\(Int(p.rounded()))%"
}

func detailText(_ w: UsageWindow, now: Date) -> String? {
  guard let at = w.resetsAt else { return nil }
  if at <= now { return "\(whenText(at, now: now)) 리셋됨 · 다음 측정 뒤 갱신" }
  return "\(spanText(at.timeIntervalSince(now))) 후 리셋 · \(whenText(at, now: now))"
}

func agoText(_ at: Date, now: Date) -> String {
  let minutes = Int(now.timeIntervalSince(at) / 60)
  if minutes < 1 { return "\(whenText(at, now: now)) 측정" }
  return "\(whenText(at, now: now)) 측정 (\(spanText(Double(minutes) * 60)) 전)"
}

func sortWindows(_ windows: [UsageWindow]) -> [UsageWindow] {
  let rank = { (kind: String) in ORDER.firstIndex(of: kind) ?? ORDER.count }
  return windows.enumerated()
    .sorted { (rank($0.element.kind), $0.offset) < (rank($1.element.kind), $1.offset) }
    .map(\.element)
}

func toneColor(_ used: Double) -> NSColor? {
  if used >= 90 { return .systemRed }
  if used >= 70 { return .systemOrange }
  return nil
}

// 없는 창은 0%가 아니라 —. Codex는 리셋이 지난 값도 재조회 전까지 —로 표시한다.
func barParts(_ limits: Limits?, now: Date, codex: Bool = false) -> [(label: String, used: Double?)] {
  ORDER.map { kind in
    let window = limits?.windows.first { $0.kind == kind }
    let used = window.flatMap { w -> Double? in
      if codex, let reset = w.resetsAt, reset <= now { return nil }
      return usedOf(w, now: now)
    }
    return (SHORT_LABELS[kind]!, used)
  }
}

func barText(_ provider: String, limits: Limits?, now: Date, codex: Bool = false) -> String {
  provider + "  " + barParts(limits, now: now, codex: codex)
    .map { "\($0.label) \($0.used.map(percentText) ?? "—")" }.joined(separator: " · ")
}

struct MenuLine {
  let text: String
  let indent: Int
}

func menuLines(_ limits: Limits?, now: Date, codex: Bool = false) -> [MenuLine] {
  // Codex 는 조회는 됐는데 5시간·주간 창이 하나도 없을 수 있다(알 수 없는 창 길이 등).
  if codex, let limits, limits.windows.isEmpty {
    return [MenuLine(text: "5시간·주간 한도 정보가 없습니다", indent: 0), MenuLine(text: agoText(limits.measuredAt, now: now), indent: 0)]
  }
  guard let limits, !limits.windows.isEmpty else {
    return [
      MenuLine(text: "아직 측정한 한도 값이 없습니다", indent: 0),
      MenuLine(text: codex ? "Codex 사용량을 조회하면 표시됩니다" : "Claude Code 세션이 응답을 한 번 받으면 표시됩니다", indent: 1),
    ]
  }
  var lines: [MenuLine] = []
  if codex {
    // 플랜에 따라 창이 하나만 있다(예: Pro Lite 는 주간만). 0% 나 무제한으로 보이지 않게 없는 이유를 적는다.
    let present = ORDER.filter { kind in limits.windows.contains { $0.kind == kind } }
    let only = present.compactMap { SHORT_LABELS[$0] }.joined(separator: "·")
    for kind in ORDER where !present.contains(kind) {
      lines.append(MenuLine(text: "\(SHORT_LABELS[kind]!) 한도 없음 — 이 플랜은 \(only) 한도만 있습니다", indent: 0))
    }
  }
  for w in sortWindows(limits.windows) {
    let expired = codex && w.resetsAt.map { $0 <= now } == true
    lines.append(MenuLine(text: "\(LABELS[w.kind] ?? w.kind) \(expired ? "— (갱신 대기)" : percentText(usedOf(w, now: now)))", indent: 0))
    if let detail = detailText(w, now: now) { lines.append(MenuLine(text: detail, indent: 1)) }
  }
  lines.append(MenuLine(text: agoText(limits.measuredAt, now: now), indent: 0))
  return lines
}

// 조회 중 표시는 마지막 줄(측정 시각, 값이 없으면 안내) 자리에 넣어 줄 수를 그대로 둔다.
// 새로고침은 메뉴를 연 채로 하므로 줄 수가 바뀌면 아래 항목이 밀려 마우스 아래에 '갱신 주기'나 '종료'가 온다.
func codexMenuLines(_ limits: Limits?, now: Date, error: CodexReadError?, refreshing: Bool) -> [MenuLine] {
  var lines = menuLines(limits, now: now, codex: true)
  if let error {
    if limits == nil { lines = [] }
    lines.append(MenuLine(text: error.description, indent: 0))
    if limits != nil { lines.append(MenuLine(text: "마지막으로 조회한 값을 표시 중입니다", indent: 1)) }
  } else if refreshing {
    lines[lines.count - 1] = MenuLine(text: "사용량 조회 중…", indent: lines[lines.count - 1].indent)
  }
  return lines
}

// MARK: - 메뉴 막대

// NSStatusBarButton의 기본 제목은 한 줄 기준이므로, 클릭은 버튼에 전달하고 두 줄만 직접 그린다.
func drawStatusRows(_ rows: [NSAttributedString], in bounds: NSRect) {
  let lineHeight: CGFloat = 11
  let top = (bounds.height - lineHeight * CGFloat(rows.count)) / 2
  for (index, row) in rows.enumerated() {
    row.draw(at: NSPoint(x: 6, y: top + CGFloat(index) * lineHeight))
  }
}

final class UsageStatusView: NSView {
  var rows: [NSAttributedString] = [] { didSet { needsDisplay = true } }
  override var isFlipped: Bool { true }
  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  override func draw(_ dirtyRect: NSRect) {
    drawStatusRows(rows, in: bounds)
  }
}

func statusRow(_ provider: String, limits: Limits?, now: Date, codex: Bool = false, failed: Bool = false) -> NSAttributedString {
  let font = NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .regular)
  // 오래된 측정값도 흐리게 그리지 않는다. 측정 시각은 메뉴에서 본다.
  let plain = NSColor.labelColor
  let title = NSMutableAttributedString(string: provider.padding(toLength: 7, withPad: " ", startingAt: 0), attributes: [
    .font: NSFont.monospacedSystemFont(ofSize: 9, weight: .medium), .foregroundColor: plain,
  ])
  // 퍼센트는 정수로 표시하므로 가장 긴 100%에 맞춰 주간 열을 고정한다.
  let paragraph = NSMutableParagraphStyle()
  let firstColumnWidth = NSAttributedString(string: "5시간 100%", attributes: [.font: font]).size().width
  paragraph.tabStops = [NSTextTab(textAlignment: .left, location: ceil(title.size().width + firstColumnWidth) + 1)]
  for (index, part) in barParts(limits, now: now, codex: codex).enumerated() {
    if index > 0 { title.append(NSAttributedString(string: "\t· ", attributes: [.font: font, .foregroundColor: plain])) }
    title.append(NSAttributedString(string: "\(part.label) ", attributes: [.font: font, .foregroundColor: plain]))
    let color = part.used.flatMap(toneColor) ?? plain
    title.append(NSAttributedString(string: part.used.map(percentText) ?? "—", attributes: [.font: font, .foregroundColor: color]))
  }
  if failed { title.append(NSAttributedString(string: " !", attributes: [.font: font, .foregroundColor: NSColor.secondaryLabelColor])) }
  title.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0, length: title.length))
  return title
}

// MARK: - 메뉴

// 눌러도 메뉴를 닫지 않는 항목. 일반 NSMenuItem 은 누르는 순간 메뉴가 닫히므로 view 를 붙여 클릭을 직접 받는다.
// view 가 붙은 항목은 AppKit 이 제목·단축키·강조를 그리지 않아 일반 항목과 같은 모양으로 직접 그린다.
// 치수와 색은 macOS 27.2 의 일반 항목에서 잰 값이다: 줄 24pt, 제목 x 14pt·높이 16pt·메뉴 글꼴,
// 강조는 좌우 5pt 안쪽·모서리 7pt·강조색, 단축키는 오른쪽 13pt 여백에 ⌘(command 심벌 13×12)와 글자.
final class StayOpenMenuItemView: NSView {
  let onPress: () -> Void
  private let titleCell = NSTextFieldCell(textCell: "")
  private let commandCell = NSTextFieldCell(textCell: "")
  private let keyCell = NSTextFieldCell(textCell: "")

  init(title: String, key: String, onPress: @escaping () -> Void) {
    self.onPress = onPress
    let font = NSFont.menuFont(ofSize: 0)
    titleCell.stringValue = title
    titleCell.font = font
    titleCell.lineBreakMode = .byTruncatingMiddle
    keyCell.stringValue = key.uppercased()
    keyCell.font = font
    keyCell.alignment = .center
    // 메뉴 폭은 가장 넓은 항목에 맞춰지고, 이 view 는 그 폭으로 늘어난다.
    super.init(frame: NSRect(x: 0, y: 0, width: 14 + ceil(titleCell.cellSize.width) + 20 + 43, height: 24))
    autoresizingMask = [.width]
    setAccessibilityElement(true)
    setAccessibilityRole(.menuItem)
    setAccessibilityLabel(title)
  }

  required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

  override var isFlipped: Bool { true }

  override func draw(_ dirtyRect: NSRect) {
    drawContents(highlighted: enclosingMenuItem?.isHighlighted ?? false)
  }

  // 강조 여부를 받아 그린다. 미리보기(test.sh --preview)도 이 함수로 두 상태를 그린다.
  func drawContents(highlighted: Bool) {
    if highlighted {
      NSColor.controlAccentColor.setFill()
      NSBezierPath(roundedRect: bounds.insetBy(dx: 5, dy: 0), xRadius: 7, yRadius: 7).fill()
    }
    let shortcutColor: NSColor = highlighted ? .selectedMenuItemTextColor : .tertiaryLabelColor
    titleCell.textColor = highlighted ? .selectedMenuItemTextColor : .labelColor
    titleCell.draw(withFrame: NSRect(x: 14, y: 4, width: bounds.width - 14 - 47, height: 16), in: self)
    let symbol = NSImage(systemSymbolName: "command", accessibilityDescription: nil)?.withSymbolConfiguration(
      NSImage.SymbolConfiguration(pointSize: 13, weight: .regular, scale: .small)
        .applying(NSImage.SymbolConfiguration(paletteColors: [shortcutColor])))
    if let symbol {
      let attachment = NSTextAttachment()
      attachment.image = symbol
      attachment.bounds = NSRect(x: 0, y: -1, width: 13, height: 12)
      commandCell.attributedStringValue = NSAttributedString(attachment: attachment)
      commandCell.alignment = .center
      commandCell.draw(withFrame: NSRect(x: bounds.width - 43, y: 4, width: 21, height: 16), in: self)
    }
    keyCell.textColor = shortcutColor
    keyCell.draw(withFrame: NSRect(x: bounds.width - 30, y: 4, width: 17, height: 16), in: self)
  }

  override func mouseUp(with event: NSEvent) {
    guard bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
    onPress()
  }

  override func accessibilityPerformPress() -> Bool {
    onPress()
    return true
  }
}

@MainActor
final class UsageBar: NSObject, NSApplicationDelegate, NSMenuDelegate, NSMenuItemValidation {
  let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
  let statusView = UsageStatusView()
  var limits: Limits?
  var codexLimits: Limits?
  var codexError: CodexReadError?
  var codexRefreshing = false
  var menuOpen = false
  var readTimer: Timer?
  var renderTimer: Timer?
  // 메뉴 아래쪽(갱신 주기·새로고침·종료)은 한 번만 만들고, 사용량 줄은 footer 위에서만 다시 채운다.
  // 열린 메뉴에서 새로고침을 누른 뒤 줄을 다시 채워도 누른 항목은 그대로 남아 마우스 아래 강조가 유지된다.
  let footer = NSMenuItem.separator()
  let intervalItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
  let askItem = NSMenuItem(title: "", action: #selector(UsageBar.askInterval), keyEquivalent: "")
  // 업데이트: 새 커밋이 감지됐을 때만 눌린다. 앱이 선 저장소(<repo>/menubar/build/UsageBar.app)가 없으면 확인하지 않는다.
  let updateItem = NSMenuItem(title: "", action: #selector(UsageBar.installUpdate), keyEquivalent: "")
  let appRepo = repoRoot(ofApp: Bundle.main.bundleURL).flatMap { isGitRepo($0) ? $0 : nil }
  let builtCommit = Bundle.main.object(forInfoDictionaryKey: COMMIT_KEY) as? String
  var repoHead: String?
  var updateState: UpdateState = .unknown
  var lastUpdateCheck: Date?
  var updateTimer: Timer?

  func applicationDidFinishLaunching(_ notification: Notification) {
    item.menu = buildMenu()
    if let button = item.button {
      statusView.frame = button.bounds
      statusView.autoresizingMask = [.width, .height]
      button.addSubview(statusView)
    }
    refresh()
    schedule()
    renderTimer = Timer.scheduledTimer(withTimeInterval: RENDER_INTERVAL, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated { self?.render() }
    }
    // 잠자기에서 깨면 그동안 바뀐 값을 바로 가져온다.
    NSWorkspace.shared.notificationCenter.addObserver(
      self, selector: #selector(refresh), name: NSWorkspace.didWakeNotification, object: nil)
    NSWorkspace.shared.notificationCenter.addObserver(
      self, selector: #selector(checkUpdateAfterWake), name: NSWorkspace.didWakeNotification, object: nil)
    checkUpdate()
    updateTimer = Timer.scheduledTimer(withTimeInterval: UPDATE_CHECK_INTERVAL, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated { self?.checkUpdate() }
    }
  }

  // MARK: 업데이트

  // fetch 와 비교는 백그라운드에서 한다. 확인·설치 중에는 겹쳐 돌리지 않는다.
  func checkUpdate() {
    guard let repo = appRepo else {
      updateState = .unavailable("저장소 밖에서 실행 중이라 업데이트할 수 없습니다")
      refreshUpdateItem()
      return
    }
    switch updateState {
    case .checking, .applying: return
    default: break
    }
    let previous = updateState
    updateState = .checking
    lastUpdateCheck = Date()
    refreshUpdateItem()
    let built = builtCommit
    DispatchQueue.global(qos: .utility).async { [weak self] in
      let clones = updateClones(appRepo: repo, settingsFile: CLAUDE_SETTINGS, home: HOME_PATH)
      let result = checkForUpdate(appRepo: repo, clones: clones, builtCommit: built)
      let head = gitLine(["rev-parse", "HEAD"], in: repo)
      DispatchQueue.main.async {
        guard let self else { return }
        self.repoHead = head
        switch result {
        case .latest: self.updateState = .latest
        case .available(let plan):
          // 실패한 업데이트가 남아 있으면 실패 이유를 계속 보여 준다.
          if case .applyFailed(_, let reason) = previous { self.updateState = .applyFailed(plan: plan, reason: reason) }
          else { self.updateState = .available(plan) }
        case .blocked(let reason), .failed(let reason): self.updateState = .unavailable(reason)
        }
        self.refreshUpdateItem()
      }
    }
  }

  // 메뉴를 열거나 잠자기에서 깼을 때: 마지막 확인이 오래됐거나 확인하지 못한 상태면 다시 확인한다.
  func checkUpdateIfStale() {
    if case .unavailable = updateState { checkUpdate(); return }
    if let last = lastUpdateCheck, Date().timeIntervalSince(last) < UPDATE_RECHECK_ON_OPEN { return }
    checkUpdate()
  }

  @objc func checkUpdateAfterWake() { checkUpdateIfStale() }

  @objc func installUpdate() {
    let plan: UpdatePlan
    switch updateState {
    case .available(let p), .applyFailed(let p, _): plan = p
    default: return
    }
    guard let repo = appRepo else { return }
    updateState = .applying("받는 중…")
    refreshUpdateItem()
    let built = builtCommit
    DispatchQueue.global(qos: .userInitiated).async { [weak self] in
      let clones = updateClones(appRepo: repo, settingsFile: CLAUDE_SETTINGS, home: HOME_PATH)
      let result = performUpdate(appRepo: repo, clones: clones, builtCommit: built) { step in
        DispatchQueue.main.async {
          guard let self, case .applying = self.updateState else { return }
          self.updateState = .applying(step)
          self.refreshUpdateItem()
        }
      }
      DispatchQueue.main.async {
        guard let self else { return }
        switch result {
        case .success(.rebuilt):
          self.relaunch()
          return
        case .success(.pulled), .success(.alreadyLatest):
          // mod·README 만 바뀌었거나 그사이 다른 곳에서 이미 올린 경우: 앱은 그대로 둔다.
          self.updateState = .latest
          self.lastUpdateCheck = Date()
          self.repoHead = plan.target
        case .failure(let failure):
          appendUpdateLog("업데이트 실패(\(failure.step)): \(failure.reason)")
          self.updateState = .applyFailed(plan: plan, reason: failure.reason)
        }
        self.refreshUpdateItem()
      }
    }
  }

  // 새로 빌드한 앱으로 바꾼다. 같은 번들 ID 가 떠 있으면 open 이 새로 켜지 않으므로 이 프로세스가 끝난 뒤에 연다.
  func relaunch() {
    let args = waitThenRun(pid: getpid(), command: ["/usr/bin/open", "-n", Bundle.main.bundleURL.path])
    let process = Process()
    process.executableURL = URL(fileURLWithPath: args[0])
    process.arguments = Array(args.dropFirst())
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    do { try process.run() } catch {
      appendUpdateLog("다시 켜기 실패: \(error.localizedDescription)")
      updateState = .unavailable("새 버전을 설치했습니다 — 종료 후 다시 켜세요")
      refreshUpdateItem()
      return
    }
    appendUpdateLog("새 버전으로 다시 켭니다")
    NSApp.terminate(nil)
  }

  func refreshUpdateItem() {
    let text = updateItemText(updateState, version: repoHead ?? builtCommit)
    updateItem.title = text.title
    updateItem.toolTip = updateItemToolTip(updateState)
    // 메뉴는 항목을 자동으로 켜고 끄므로(autoenablesItems) validateMenuItem 이 이 값을 쓴다.
    updateItem.isEnabled = text.enabled
  }

  func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
    menuItem === updateItem ? updateItemText(updateState, version: nil).enabled : true
  }

  @objc func refresh() {
    limits = readStore()
    render()
    if !codexRefreshing {
      codexRefreshing = true
      DispatchQueue.global(qos: .utility).async { [weak self] in
        let result = readCodex()
        DispatchQueue.main.async {
          guard let self else { return }
          self.codexRefreshing = false
          switch result {
          case .success(let fresh): self.codexLimits = fresh; self.codexError = nil
          case .failure(let error): self.codexError = error
          }
          self.render()
          if self.menuOpen, let menu = self.item.menu { self.populateMenu(menu) }
        }
      }
    }
    // 메뉴에서 새로고침을 누르면 메뉴가 열린 채라, 다시 읽은 Claude 값과 Codex 조회 중 표시를 바로 채운다.
    if menuOpen, let menu = item.menu { populateMenu(menu) }
  }

  func schedule() {
    readTimer?.invalidate()
    readTimer = Timer.scheduledTimer(withTimeInterval: Double(refreshMinutes()) * 60, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated { self?.refresh() }
    }
  }

  // 주기를 바꾸면 바로 한 번 읽고 그 시점부터 새 주기로 센다.
  func setMinutes(_ minutes: Int) {
    UserDefaults.standard.set(minutes, forKey: INTERVAL_KEY)
    schedule()
    refresh()
  }

  @objc func chooseInterval(_ sender: NSMenuItem) {
    setMinutes(sender.tag)
  }

  @objc func askInterval() {
    let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 160, height: 24))
    field.stringValue = String(refreshMinutes())
    let alert = NSAlert()
    alert.messageText = "갱신 주기 (분)"
    alert.accessoryView = field
    alert.addButton(withTitle: "저장")
    alert.addButton(withTitle: "취소")
    alert.window.initialFirstResponder = field
    var hint = "\(MIN_MINUTES)~\(MAX_MINUTES) 사이의 정수를 입력하세요."
    // 메뉴 막대 앱은 앞으로 나와 있지 않아 입력 창이 뒤에 깔리지 않게 먼저 활성화한다.
    if #available(macOS 14, *) { NSApp.activate() } else { NSApp.activate(ignoringOtherApps: true) }
    while true {
      alert.informativeText = hint
      guard alert.runModal() == .alertFirstButtonReturn else { return }
      if let minutes = parseMinutes(field.stringValue) {
        setMinutes(minutes)
        return
      }
      hint = "'\(field.stringValue)' 은(는) 쓸 수 없습니다. \(MIN_MINUTES)~\(MAX_MINUTES) 사이의 정수를 입력하세요."
    }
  }

  func render() {
    let now = Date()
    guard let button = item.button else { return }
    let rows = [
      statusRow("Claude", limits: limits, now: now),
      statusRow("Codex", limits: codexLimits, now: now, codex: true, failed: codexError != nil),
    ]
    item.length = ceil(rows.map { $0.size().width }.max() ?? 170) + 12
    button.title = ""
    statusView.rows = rows
    let description = [barText("Claude Code", limits: limits, now: now),
      barText("Codex", limits: codexLimits, now: now, codex: true)].joined(separator: "\n")
    button.toolTip = description + "\n사용한 비율 · 클릭하면 리셋 시각과 측정 상태를 볼 수 있습니다"
    button.setAccessibilityLabel(description)
  }

  // 메뉴를 열 때마다 저장값을 다시 읽고 남은 시간을 새로 계산한다.
  func menuNeedsUpdate(_ menu: NSMenu) {
    refresh()
    checkUpdateIfStale()
    populateMenu(menu)
  }

  func menuWillOpen(_ menu: NSMenu) { menuOpen = true }
  func menuDidClose(_ menu: NSMenu) { menuOpen = false }

  func buildMenu() -> NSMenu {
    let menu = NSMenu()
    menu.delegate = self
    let intervals = NSMenu()
    for minutes in MINUTE_CHOICES {
      let choice = NSMenuItem(title: minutesText(minutes), action: #selector(chooseInterval(_:)), keyEquivalent: "")
      choice.target = self
      choice.tag = minutes
      intervals.addItem(choice)
    }
    intervals.addItem(.separator())
    askItem.target = self
    intervals.addItem(askItem)
    intervalItem.submenu = intervals
    // 마우스로 누르면 메뉴를 연 채로 갱신한다. ⌘R 은 이 항목의 action 으로 동작한다.
    let refreshNow = NSMenuItem(title: "지금 새로고침", action: #selector(refresh), keyEquivalent: "r")
    refreshNow.target = self
    refreshNow.view = StayOpenMenuItemView(title: refreshNow.title, key: refreshNow.keyEquivalent) { [weak self] in self?.refresh() }
    updateItem.target = self
    for entry in [footer, intervalItem, refreshNow, updateItem,
                  NSMenuItem(title: "종료", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")] {
      menu.addItem(entry)
    }
    return menu
  }

  func populateMenu(_ menu: NSMenu) {
    while let first = menu.items.first, first !== footer { menu.removeItem(first) }
    let now = Date()
    var index = 0
    func add(_ entry: NSMenuItem) {
      menu.insertItem(entry, at: index)
      index += 1
    }
    for (provider, lines) in [
      (providerTitle("Claude Code", plan: readClaudePlan()), menuLines(limits, now: now)),
      (providerTitle("Codex", plan: codexPlanLabel(codexLimits?.plan)),
       codexMenuLines(codexLimits, now: now, error: codexError, refreshing: codexRefreshing)),
    ] {
      if index > 0 { add(.separator()) }
      let header = NSMenuItem(title: provider, action: nil, keyEquivalent: "")
      header.isEnabled = false
      add(header)
      for line in lines {
        let entry = NSMenuItem(title: line.text, action: nil, keyEquivalent: "")
        entry.indentationLevel = line.indent + 1
        entry.isEnabled = false
        add(entry)
      }
    }
    let current = refreshMinutes()
    for choice in intervalItem.submenu?.items ?? [] where choice.action == #selector(chooseInterval(_:)) {
      choice.state = choice.tag == current ? .on : .off
    }
    let custom = !MINUTE_CHOICES.contains(current)
    askItem.title = custom ? "직접 입력… (지금 \(minutesText(current)))" : "직접 입력…"
    askItem.state = custom ? .on : .off
    intervalItem.title = "갱신 주기: \(minutesText(current))"
    refreshUpdateItem()
  }
}

// MARK: - 시작

// --once: 메뉴 막대를 띄우지 않고 한 번 읽어 메뉴 막대 글자와 메뉴 내용을 출력한다 (로컬 확인용).
func printOnce() {
  let now = Date()
  let limits = readStore()
  let codex = readCodex()
  let codexLimits = try? codex.get()
  print("[메뉴 막대]\n\(barText("Claude", limits: limits, now: now))\n\(barText("Codex", limits: codexLimits, now: now, codex: true))")
  print("[\(providerTitle("Claude Code", plan: readClaudePlan()))]")
  for line in menuLines(limits, now: now) {
    print(String(repeating: "  ", count: line.indent + 1) + line.text)
  }
  print("[\(providerTitle("Codex", plan: codexPlanLabel(codexLimits?.plan)))]")
  if case .failure(let error) = codex { print("  \(error.description)") }
  else {
    for line in menuLines(codexLimits, now: now, codex: true) {
      print(String(repeating: "  ", count: line.indent + 1) + line.text)
    }
  }
  print("[갱신 주기] \(minutesText(refreshMinutes()))")
}

// --check-update: 새 커밋을 확인만 한다. --update: 메뉴의 업데이트와 같이 받고 테스트·빌드한다(앱은 다시 켜지 않는다).
func runUpdateCommand(apply: Bool) -> Int32 {
  guard let repo = repoRoot(ofApp: Bundle.main.bundleURL), isGitRepo(repo) else {
    print("저장소 밖에서 실행 중입니다: \(Bundle.main.bundleURL.path)")
    return 1
  }
  let built = Bundle.main.object(forInfoDictionaryKey: COMMIT_KEY) as? String
  let clones = updateClones(appRepo: repo, settingsFile: CLAUDE_SETTINGS, home: HOME_PATH)
  print("[빌드 커밋] \(built ?? "없음")")
  print("[clone] \(clones.map { shortPath($0) }.joined(separator: ", "))")
  if apply {
    switch performUpdate(appRepo: repo, clones: clones, builtCommit: built, progress: { print("  \($0)") }) {
    case .success(.rebuilt): print("받고 다시 빌드했습니다 — 앱을 다시 켜세요"); return 0
    case .success(.pulled): print("받았습니다 — menubar/ 는 바뀌지 않아 앱은 그대로 둡니다 (mod 변경은 새 Claude Code 세션부터)"); return 0
    case .success(.alreadyLatest): print("최신입니다 — 받을 커밋이 없습니다"); return 0
    case .failure(let failure): print("실패(\(failure.step)): \(failure.reason) — 로그 \(shortPath(UPDATE_LOG))"); return 1
    }
  }
  switch checkForUpdate(appRepo: repo, clones: clones, builtCommit: built) {
  case .latest: print("최신입니다")
  case .available(let plan):
    print("새 커밋 \(plan.commits.count)개 · 받을 clone \(plan.behind.map { shortPath($0) }) · 다시 빌드 \(plan.rebuild ? "함" : "안 함")")
    for line in plan.commits { print("  \(line)") }
  case .blocked(let reason): print("업데이트 불가: \(reason)")
  case .failed(let reason): print(reason); return 1
  }
  return 0
}

// test.sh 는 Tests.swift 의 @main 으로 빌드한다.
#if !USAGEBAR_TESTS
@main
struct Main {
  static func main() {
    if CommandLine.arguments.contains("--check-update") { exit(runUpdateCommand(apply: false)) }
    if CommandLine.arguments.contains("--update") { exit(runUpdateCommand(apply: true)) }
    if CommandLine.arguments.contains("--once") {
      printOnce()
      return
    }

    MainActor.assumeIsolated {
      let app = NSApplication.shared
      let delegate = UsageBar()
      app.delegate = delegate
      // Dock 아이콘 없이 메뉴 막대에만 둔다.
      app.setActivationPolicy(.accessory)
      app.run()
    }
  }
}
#endif

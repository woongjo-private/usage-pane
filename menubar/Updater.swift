// UsageBar 를 GitHub main 의 새 커밋으로 올린다.
// 새 커밋이 감지되면 메뉴의 업데이트 항목이 눌리게 되고, 누르면 받아서(fast-forward) 테스트·빌드한 뒤 앱을 다시 켠다.
// 자동으로 적용하지 않는다 — 언제 올릴지는 사람이 메뉴에서 고른다.
import Foundation
import Darwin

let GIT = "/usr/bin/git"
let UPDATE_BRANCH = "main"
// build.sh 가 만든 앱의 Info.plist 에 빌드한 커밋을 넣는 키
let COMMIT_KEY = "UsageBarCommit"
// 테스트는 임시 파일로 바꿔 실제 로그를 건드리지 않는다.
var UPDATE_LOG = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/UsageBar-update.log")
// 새 커밋 확인 주기. 메뉴를 열 때도 마지막 확인이 이보다 오래됐으면 다시 확인한다.
let HOME_PATH = FileManager.default.homeDirectoryForCurrentUser.path
let CLAUDE_SETTINGS = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/settings.json")
let UPDATE_CHECK_INTERVAL: TimeInterval = 60 * 60
let UPDATE_RECHECK_ON_OPEN: TimeInterval = 5 * 60

// MARK: - 명령 실행

struct CommandResult {
  let status: Int32
  let output: String
  let timedOut: Bool
  var ok: Bool { status == 0 && !timedOut }
}

// 출력은 파이프가 아니라 임시 파일로 받는다. test.sh 가 띄운 자식이 파이프를 쥐고 있으면 끝을 못 읽어 멈추기 때문이다.
func runCommand(_ args: [String], in dir: URL, timeout: TimeInterval) -> CommandResult {
  let outFile = FileManager.default.temporaryDirectory.appendingPathComponent("usagebar-cmd-\(UUID().uuidString).log")
  FileManager.default.createFile(atPath: outFile.path, contents: nil)
  defer { try? FileManager.default.removeItem(at: outFile) }
  guard let out = try? FileHandle(forWritingTo: outFile) else {
    return CommandResult(status: -1, output: "임시 파일을 만들지 못했습니다", timedOut: false)
  }
  let process = Process()
  process.executableURL = URL(fileURLWithPath: args[0])
  process.arguments = Array(args.dropFirst())
  process.currentDirectoryURL = dir
  var env = ProcessInfo.processInfo.environment
  // 로그인 창을 띄우거나 입력을 기다리지 않게 한다.
  env["GIT_TERMINAL_PROMPT"] = "0"
  process.environment = env
  process.standardInput = FileHandle.nullDevice
  process.standardOutput = out
  process.standardError = out
  let started = ProcessInfo.processInfo.systemUptime
  do { try process.run() } catch {
    try? out.close()
    return CommandResult(status: -1, output: "\(args[0]) 실행 실패: \(error.localizedDescription)", timedOut: false)
  }
  let deadline = DispatchWorkItem {
    if process.isRunning { kill(process.processIdentifier, SIGKILL) }
  }
  DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout, execute: deadline)
  process.waitUntilExit()
  deadline.cancel()
  try? out.close()
  let output = (try? String(contentsOf: outFile, encoding: .utf8)) ?? ""
  let timedOut = process.terminationReason == .uncaughtSignal && ProcessInfo.processInfo.systemUptime - started >= timeout
  return CommandResult(status: process.terminationStatus, output: output, timedOut: timedOut)
}

func git(_ args: [String], in dir: URL, timeout: TimeInterval = 30) -> CommandResult {
  runCommand([GIT] + args, in: dir, timeout: timeout)
}

func gitLine(_ args: [String], in dir: URL) -> String? {
  let r = git(args, in: dir)
  return r.ok ? r.output.trimmingCharacters(in: .whitespacesAndNewlines) : nil
}

func lastLines(_ text: String, _ count: Int) -> String {
  text.split(separator: "\n", omittingEmptySubsequences: true).suffix(count).joined(separator: "\n")
}

// 로그는 1MB 를 넘으면 비우고 다시 쓴다.
func appendUpdateLog(_ text: String, file: URL = UPDATE_LOG) {
  let fm = FileManager.default
  try? fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
  if let size = (try? fm.attributesOfItem(atPath: file.path))?[.size] as? Int, size > 1_048_576 {
    try? fm.removeItem(at: file)
  }
  if !fm.fileExists(atPath: file.path) { fm.createFile(atPath: file.path, contents: nil) }
  guard let handle = try? FileHandle(forWritingTo: file) else { return }
  defer { try? handle.close() }
  _ = try? handle.seekToEnd()
  let stamp = ISO8601DateFormatter().string(from: Date())
  try? handle.write(contentsOf: Data("[\(stamp)] \(text)\n".utf8))
}

// MARK: - 업데이트할 clone 찾기

// 앱은 <repo>/menubar/build/UsageBar.app 에서 돈다. 그 밖에 복사해 둔 앱이면 업데이트할 저장소가 없다.
func repoRoot(ofApp bundle: URL) -> URL? {
  let build = bundle.deletingLastPathComponent()
  let menubar = build.deletingLastPathComponent()
  guard bundle.pathExtension == "app", build.lastPathComponent == "build", menubar.lastPathComponent == "menubar"
  else { return nil }
  return menubar.deletingLastPathComponent()
}

// usage-pane mod 는 ~/.claude/settings.json 의 env.CLAUDE_CODE_PLUGIN_DIRS 경로에서 로드된다.
// 메뉴 막대 앱과 다른 clone 이어도 함께 올려야 mod 와 앱이 같은 커밋을 쓴다. 여러 경로는 macOS 경로 구분자 ':' 로 나눈다.
func pluginDirs(settings: [String: Any], home: String) -> [String] {
  guard let env = settings["env"] as? [String: Any], let value = env["CLAUDE_CODE_PLUGIN_DIRS"] as? String else { return [] }
  return value.split(separator: ":").map { part in
    let path = part.trimmingCharacters(in: .whitespaces)
    return path.hasPrefix("~/") ? home + path.dropFirst(1) : path
  }.filter { $0.hasPrefix("/") }
}

// https://github.com/a/b.git 와 https://github.com/a/b/ 를 같은 저장소로 본다.
func sameRemote(_ a: String, _ b: String) -> Bool {
  func normalized(_ s: String) -> String {
    var t = s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    while t.hasSuffix("/") { t.removeLast() }
    if t.hasSuffix(".git") { t.removeLast(4) }
    return t
  }
  return !a.isEmpty && normalized(a) == normalized(b)
}

func isGitRepo(_ dir: URL) -> Bool {
  FileManager.default.fileExists(atPath: dir.appendingPathComponent(".git").path)
}

// 앱의 저장소를 맨 앞에 두고, 같은 원격을 가진 mod clone 을 뒤에 붙인다.
func updateClones(appRepo: URL, settingsFile: URL, home: String) -> [URL] {
  var clones = [appRepo.standardizedFileURL]
  guard let remote = gitLine(["config", "--get", "remote.origin.url"], in: appRepo),
        let data = FileManager.default.contents(atPath: settingsFile.path),
        let settings = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return clones }
  for path in pluginDirs(settings: settings, home: home) {
    let dir = URL(fileURLWithPath: path).standardizedFileURL
    guard !clones.contains(where: { $0.path == dir.path }), isGitRepo(dir),
          let other = gitLine(["config", "--get", "remote.origin.url"], in: dir), sameRemote(remote, other) else { continue }
    clones.append(dir)
  }
  return clones
}

// MARK: - 새 커밋 확인

struct UpdatePlan: Equatable {
  // 받을 커밋 (최신 순, "abc1234 제목")
  let commits: [String]
  // 받아야 하는 clone
  let behind: [URL]
  // 메뉴 막대 앱을 다시 빌드해야 하는지 (menubar/ 가 바뀌었는지)
  let rebuild: Bool
  let target: String
}

enum UpdateCheck: Equatable {
  case latest
  case available(UpdatePlan)
  case blocked(String)
  case failed(String)
}

func shortPath(_ dir: URL, home: String = FileManager.default.homeDirectoryForCurrentUser.path) -> String {
  dir.path.hasPrefix(home + "/") ? "~" + dir.path.dropFirst(home.count) : dir.path
}

// fetch 는 원격 추적 브랜치만 바꾸고 작업 트리는 건드리지 않는다.
func checkForUpdate(appRepo: URL, clones: [URL], builtCommit: String?) -> UpdateCheck {
  for clone in clones {
    let fetched = git(["fetch", "--quiet", "origin", UPDATE_BRANCH], in: clone, timeout: 60)
    if !fetched.ok {
      appendUpdateLog("fetch 실패 \(clone.path): \(lastLines(fetched.output, 5))")
      return .failed("새 버전 확인 실패 — 네트워크를 확인하세요")
    }
  }
  let upstream = "origin/\(UPDATE_BRANCH)"
  guard let target = gitLine(["rev-parse", upstream], in: appRepo) else { return .failed("새 버전 확인 실패 — \(upstream) 없음") }

  // 빌드한 커밋 이후 main 에 menubar/ 변경이 들어왔으면 다시 빌드한다. 빌드한 커밋이 main 보다 앞서 있으면(로컬 개발) 아니다.
  // 빌드한 커밋을 모르거나(옛 build.sh) 이 저장소에 없는 커밋이면 다시 빌드한다.
  var rebuild = true
  if let built = builtCommit, !built.isEmpty, let base = gitLine(["merge-base", built, target], in: appRepo) {
    rebuild = git(["diff", "--quiet", base, target, "--", "menubar"], in: appRepo).status != 0
  }

  var behind: [URL] = []
  var bases: [String] = []
  for clone in clones {
    guard let count = gitLine(["rev-list", "--count", "HEAD..\(upstream)"], in: clone).flatMap({ Int($0) }) else {
      return .failed("새 버전 확인 실패 — \(shortPath(clone)) 를 읽지 못했습니다")
    }
    if count > 0 {
      behind.append(clone)
      if let head = gitLine(["rev-parse", "HEAD"], in: clone) { bases.append(head) }
    }
  }
  if rebuild, let built = builtCommit, !built.isEmpty { bases.append(built) }
  if behind.isEmpty && !rebuild { return .latest }

  // 받거나 빌드할 clone 은 main 이고, 커밋 안 한 변경(추적 중인 파일)이 없어야 한다. 받지 않은 파일(untracked)은 두고 간다.
  let touched = clones.filter { behind.contains($0) || (rebuild && $0 == clones.first) }
  for clone in touched {
    if gitLine(["symbolic-ref", "--short", "HEAD"], in: clone) != UPDATE_BRANCH {
      return .blocked("\(shortPath(clone)) 이 \(UPDATE_BRANCH) 브랜치가 아닙니다")
    }
    let status = git(["status", "--porcelain", "--untracked-files=no"], in: clone)
    if !status.ok || !status.output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      return .blocked("\(shortPath(clone)) 에 커밋 안 한 변경이 있습니다")
    }
    if let ahead = gitLine(["rev-list", "--count", "\(upstream)..HEAD"], in: clone), ahead != "0" {
      return .blocked("\(shortPath(clone)) 에 푸시 안 한 커밋이 있습니다")
    }
  }

  // 받을 커밋 목록은 가장 오래된 기준(clone HEAD·빌드 커밋)부터 센다. 같은 main 이력이라 가장 긴 목록이 나머지를 포함한다.
  var commits: [String] = []
  for base in Set(bases) {
    guard let log = gitLine(["log", "--format=%h %s", "\(base)..\(target)"], in: appRepo) else { continue }
    let lines = log.split(separator: "\n").map(String.init)
    if lines.count > commits.count { commits = lines }
  }
  return .available(UpdatePlan(commits: commits, behind: behind, rebuild: rebuild, target: target))
}

// MARK: - 적용

enum UpdateOutcome: Equatable {
  // 받을 커밋도, 다시 빌드할 것도 없었다
  case alreadyLatest
  // 받기만 했다 (menubar/ 가 안 바뀌어 앱은 그대로)
  case pulled
  // 받고 다시 빌드했다 — 앱을 다시 켜야 한다
  case rebuilt
}

func performUpdate(appRepo: URL, clones: [URL], builtCommit: String?,
                   progress: (String) -> Void = { _ in }) -> Result<UpdateOutcome, UpdateFailure> {
  progress("새 버전 확인 중…")
  let plan: UpdatePlan
  switch checkForUpdate(appRepo: appRepo, clones: clones, builtCommit: builtCommit) {
  case .latest: return .success(.alreadyLatest)
  case .blocked(let reason), .failed(let reason): return .failure(UpdateFailure(step: "확인", reason: reason))
  case .available(let p): plan = p
  }
  appendUpdateLog("업데이트 시작 → \(plan.target.prefix(7)) (\(plan.commits.count)개 커밋, 빌드 \(plan.rebuild ? "함" : "안 함"))")

  progress("받는 중…")
  for clone in plan.behind {
    let merged = git(["merge", "--ff-only", "origin/\(UPDATE_BRANCH)"], in: clone)
    appendUpdateLog("merge \(clone.path): \(merged.output)")
    if !merged.ok { return .failure(UpdateFailure(step: "받기", reason: "\(shortPath(clone)) fast-forward 실패")) }
  }
  guard plan.rebuild else { return .success(.pulled) }

  // 받은 코드의 test.sh·build.sh 를 쓴다. 테스트가 깨지면 빌드하지 않아 지금 앱이 그대로 남는다.
  // build.sh 는 새 앱을 다 만든 뒤에 바꿔 넣으므로 빌드가 실패해도 지금 앱은 남는다.
  for (step, script, timeout) in [("테스트", "menubar/test.sh", 300.0), ("빌드", "menubar/build.sh", 600.0)] {
    progress("\(step) 중…")
    let result = runCommand(["/bin/bash", script], in: appRepo, timeout: timeout)
    appendUpdateLog("\(script) (종료 \(result.status)\(result.timedOut ? ", 시간 초과" : "")):\n\(lastLines(result.output, 40))")
    if !result.ok { return .failure(UpdateFailure(step: step, reason: result.timedOut ? "\(step) 시간 초과" : "\(step) 실패")) }
  }
  appendUpdateLog("업데이트 끝 → \(plan.target.prefix(7))")
  return .success(.rebuilt)
}

struct UpdateFailure: Error, Equatable {
  let step: String
  let reason: String
}

// 지금 프로세스가 끝나길 기다렸다가 command 를 실행하는 sh 명령. 같은 번들 ID 가 떠 있으면 open 이 새로 켜지 않으므로 기다린다.
func waitThenRun(pid: Int32, command: [String]) -> [String] {
  ["/bin/sh", "-c", "while /bin/kill -0 \(pid) 2>/dev/null; do /bin/sleep 0.2; done; exec \"$@\"", "usagebar-relaunch"] + command
}

// MARK: - 메뉴 항목

enum UpdateState: Equatable {
  case unknown
  case checking
  case latest
  case available(UpdatePlan)
  case unavailable(String)
  case applying(String)
  case applyFailed(plan: UpdatePlan, reason: String)
}

// 새 버전이 있을 때만 눌린다. 실패했어도 받을 커밋이 남아 있으면 다시 누를 수 있다.
func updateItemText(_ state: UpdateState, version: String?) -> (title: String, enabled: Bool) {
  let current = version.map { "버전 \($0.prefix(7))" } ?? "버전 정보 없음"
  switch state {
  case .unknown, .checking: return ("\(current) · 새 버전 확인 중…", false)
  case .latest: return ("\(current) · 최신", false)
  case .available(let plan): return ("업데이트 설치 — 새 커밋 \(max(plan.commits.count, 1))개", true)
  case .unavailable(let reason): return ("\(current) · \(reason)", false)
  case .applying(let step): return ("업데이트 \(step)", false)
  case .applyFailed(_, let reason): return ("업데이트 다시 시도 — \(reason)", true)
  }
}

func updateItemToolTip(_ state: UpdateState) -> String? {
  switch state {
  case .available(let plan), .applyFailed(let plan, _):
    var lines = Array(plan.commits.prefix(10))
    if plan.commits.count > 10 { lines.append("… 외 \(plan.commits.count - 10)개") }
    lines.append(plan.rebuild ? "누르면 받아서 테스트·빌드한 뒤 앱을 다시 켭니다" : "누르면 받습니다. mod 변경은 새 Claude Code 세션부터 반영됩니다")
    if case .applyFailed = state { lines.append("로그: \(shortPath(UPDATE_LOG))") }
    return lines.joined(separator: "\n")
  case .unavailable:
    return "로그: \(shortPath(UPDATE_LOG))"
  default:
    return nil
  }
}

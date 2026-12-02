// 메뉴 제목에 붙이는 플랜 이름과 정가.
// 가격은 어느 API 응답에도 없어 공식 페이지를 보고 손으로 적는다 — 가격이 바뀌면 이 파일만 고친다.
//
// 2026-12-02 확인 (한국에서 Chrome 으로 연 페이지)
// - Claude  https://claude.com/pricing
//   개인(Pro·Max·Ultra)은 "Prices include 10% VAT" 금액이 보인다(US 에서 받으면 $20·$100·$200).
//   Team 좌석은 US 와 같은 금액이다($25/$125, 연간 결제 시 $20/$100). Enterprise 는 좌석 $20 + 사용량(API 요금).
// - ChatGPT https://chatgpt.com/pricing
//   원화로 보인다. Pro 는 세 등급(Pro 100·200·500)인데 금액은 가장 낮은 등급의 "From ₩159,000" 만 있다.
//   Pro 200·500 은 금액이 페이지에 없어 비워 둔다.
import Foundation

struct PlanInfo: Equatable {
  let name: String
  let price: String?
}

// 메뉴 제목: "Claude Code · Team Premium · 월 $125 (연간 결제 시 $100)"
func providerTitle(_ provider: String, plan: PlanInfo?) -> String {
  guard let plan else { return provider }
  return ([provider, plan.name] + (plan.price.map { [$0] } ?? [])).joined(separator: " · ")
}

// MARK: - Claude

// Claude Code 가 ~/.claude.json 의 oauthAccount 에 남기는 계정 정보에서 플랜 필드만 읽는다(토큰은 이 파일에 없다).
let CLAUDE_CONFIG = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude.json")

// seatTier → 좌석 종류. Claude Code 2.1.331 이 쓰는 표를 그대로 옮겼다(번들 바이너리 안의 Map, anthropic.seat_type 값).
let CLAUDE_SEAT_TYPES: [String: String] = [
  "team_tier_1": "premium", "team_bendep_nonprofit_premium": "premium", "team_labs_premium": "premium",
  "enterprise_tier_1": "premium", "enterprise_bendep_premium": "premium",
  "team_standard": "standard", "team_bendep_nonprofit_standard": "standard", "team_labs_standard": "standard",
  "enterprise_standard": "standard", "enterprise_nonprofit": "standard", "enterprise_higher_ed": "standard",
  "enterprise_usage_based": "usage_based", "enterprise_usage_based_chat": "usage_based",
  "enterprise_hipaa_chat": "usage_based", "enterprise_hipaa_chat_and_code": "usage_based",
  "enterprise_lite": "other", "enterprise_bendep_global_access": "other",
]

let CLAUDE_PRICES: [String: String] = [
  "pro": "월 $22 (연간 결제 시 $19)",
  "max": "월 $110",
  "ultra": "월 $220",
  "team_standard": "월 $25 (연간 결제 시 $20)",
  "team_premium": "월 $125 (연간 결제 시 $100)",
  "enterprise": "좌석 월 $20 + 사용량",
]

// organizationType 은 claude_pro·claude_max·claude_team·claude_enterprise (Claude Code 와 같은 값).
// 개인 Max 는 userRateLimitTier 로 나뉜다: default_claude_max_5x = Max, default_claude_max_20x = Ultra
// (가격 페이지의 Ultra 신청 링크가 plan=max_20x, Claude Code 는 max_20x 를 "highest individual plan" 으로 본다).
// 모르는 값은 원래 값을 이름으로 보이고 가격은 비운다.
func claudePlan(_ account: [String: Any]) -> PlanInfo? {
  guard let type = account["organizationType"] as? String, !type.isEmpty else { return nil }
  let org = type.hasPrefix("claude_") ? String(type.dropFirst("claude_".count)) : type
  let tier = account["userRateLimitTier"] as? String
  switch org {
  case "pro": return PlanInfo(name: "Pro", price: CLAUDE_PRICES["pro"])
  case "max":
    if tier == "default_claude_max_20x" { return PlanInfo(name: "Ultra", price: CLAUDE_PRICES["ultra"]) }
    if tier == "default_claude_max_5x" { return PlanInfo(name: "Max", price: CLAUDE_PRICES["max"]) }
    return PlanInfo(name: "Max", price: nil)
  case "team":
    switch CLAUDE_SEAT_TYPES[account["seatTier"] as? String ?? ""] {
    case "premium": return PlanInfo(name: "Team Premium", price: CLAUDE_PRICES["team_premium"])
    case "standard": return PlanInfo(name: "Team Standard", price: CLAUDE_PRICES["team_standard"])
    default: return PlanInfo(name: "Team", price: nil)
    }
  case "enterprise": return PlanInfo(name: "Enterprise", price: CLAUDE_PRICES["enterprise"])
  default: return PlanInfo(name: org, price: nil)
  }
}

func readClaudePlan() -> PlanInfo? {
  guard let data = FileManager.default.contents(atPath: CLAUDE_CONFIG.path),
        let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
        let account = obj["oauthAccount"] as? [String: Any] else { return nil }
  return claudePlan(account)
}

// MARK: - Codex

// planType → 이름. Codex CLI 0.171.0 바이너리의 표시 이름 표(Free, Go, Plus, Pro 200, Pro 100, Pro 500, …)가
// planType 순서(free, go, plus, pro, prolite, promax, …)와 나란히 있다: pro = Pro 200, prolite = Pro 100, promax = Pro 500.
// 그 뒤 Business·Enterprise 쪽은 짝이 확실하지 않아 넣지 않았다(원래 값을 그대로 보인다).
let CODEX_PLANS: [String: PlanInfo] = [
  "free": PlanInfo(name: "Free", price: "무료"),
  "go": PlanInfo(name: "Go", price: "월 ₩13,000"),
  "plus": PlanInfo(name: "Plus", price: "월 ₩29,000"),
  "prolite": PlanInfo(name: "Pro 100", price: "월 ₩159,000"),
  "pro": PlanInfo(name: "Pro 200", price: nil),
  "promax": PlanInfo(name: "Pro 500", price: nil),
]

func codexPlan(_ planType: String?) -> PlanInfo? {
  guard let plan = planType, !plan.isEmpty, plan != "unknown" else { return nil }
  return CODEX_PLANS[plan] ?? PlanInfo(name: plan, price: nil)
}

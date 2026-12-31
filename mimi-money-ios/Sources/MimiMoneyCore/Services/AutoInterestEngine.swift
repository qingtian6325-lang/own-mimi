import Foundation

/// 自动利息纯计算引擎（无状态，方便单测）。
///
/// 规则（照 Ryt Bank 公开的计息方式，用户 2026-12-31 确认）：
/// - 每日利息 = 当天日终余额 × 年利率 ÷ 365
/// - 利息第二天才入账；四舍五入到分后满 RM0.01 才发
///   （Ryt 官方说明：rounded to the nearest two decimal places；
///   2026-12-31 用用户 11 月 statement 逐日验算，12 笔利息日期金额全对上）
/// - 零头（residual = 应计 − 已发）不丢掉，带到之后的日子；
///   四舍五入多发时零头为负，从之后利息里扣，长期金额才准
/// - 年利率由用户自己在账户设置里填（不做 bonus / 到期日 / 上限等设置）
/// 预计利息预览：下次入账的时间与金额（按当前余额估算）。
public struct AutoInterestPreview: Equatable, Sendable {
    /// 下次入账时刻（计息日次日的入账时间）。
    public var nextCreditDate: Date
    /// 预计下次真正入账金额（已含之前累积的零头，四舍五入到分）。
    public var nextCreditAmount: Double
    /// 按当前余额估算的每天利息（精确值，未取整）。
    public var dailyAccrualEstimate: Double

    public init(nextCreditDate: Date, nextCreditAmount: Double, dailyAccrualEstimate: Double) {
        self.nextCreditDate = nextCreditDate
        self.nextCreditAmount = nextCreditAmount
        self.dailyAccrualEstimate = dailyAccrualEstimate
    }
}

public enum AutoInterestEngine {
    /// 单日应计利息（未入账的精确值）。余额为负或利率非正时不计息。
    public static func dailyAccrual(endOfDayBalance: Double, ratePercent: Double) -> Double {
        guard endOfDayBalance > 0, ratePercent > 0 else { return 0 }
        return endOfDayBalance * ratePercent / 100.0 / 365.0
    }

    /// 累积应计利息里可入账的部分：四舍五入到分，不满半分时为 0。
    /// 例：应计 RM1.123287 → 入账 RM1.12，零头 RM0.003287 留待累积；
    /// 应计 RM0.0072 → 入账 RM0.01，零头 −RM0.0028 从之后利息里扣。
    public static func postedAmount(accrued: Double) -> Double {
        guard accrued >= 0.005 - 1e-9 else { return 0 }
        // 加微小 epsilon，避免浮点表示略小于半分时少发一分。
        return floor((accrued + 1e-9) * 100.0 + 0.5) / 100.0
    }

    /// 解析用户输入的年利率文本（如 "2.05"、"4"、"4.00%"）。
    /// 合法范围 (0, 100]；不合法返回 nil。
    public static func parseRatePercent(_ text: String) -> Double? {
        let cleaned = text
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "%", with: "")
            .replacingOccurrences(of: ",", with: ".")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let value = Double(cleaned), value > 0, value <= 100 else { return nil }
        return value
    }

    /// 利率显示：2.05 → "2.05"，4.00 → "4"，2.50 → "2.5"。
    public static func formatRatePercent(_ ratePercent: Double) -> String {
        if ratePercent == ratePercent.rounded() {
            return String(format: "%.0f", ratePercent)
        }
        var text = String(format: "%.4f", ratePercent)
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text
    }

    /// 金额显示（备注用）：固定两位小数。
    public static func formatAmount(_ amount: Double) -> String {
        String(format: "%.2f", amount)
    }

    /// 某个计息日的入账时刻：次日用户设置的入账时间（如银行下午 14:00 给利息）。
    public static func creditMoment(
        accrualDay: Date,
        creditHour: Int,
        creditMinute: Int,
        calendar: Calendar = MimiCalendar.gregorian
    ) -> Date {
        let creditDay = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: accrualDay))!
        return calendar.date(
            bySettingHour: min(max(creditHour, 0), 23),
            minute: min(max(creditMinute, 0), 59),
            second: 0,
            of: creditDay
        ) ?? creditDay
    }

    /// 现在已经到入账时间、可以入账的最后一个计息日（startOfDay）。
    /// 例：入账时间 14:00，今天 09:00 打开 App，昨天的利息银行还没给，
    /// 只能入账到前天的；今天 15:00 打开，昨天的就可以入账。
    public static func latestDueAccrualDay(
        now: Date,
        creditHour: Int,
        creditMinute: Int,
        calendar: Calendar = MimiCalendar.gregorian
    ) -> Date {
        let todayStart = calendar.startOfDay(for: now)
        let todayCredit = calendar.date(
            bySettingHour: min(max(creditHour, 0), 23),
            minute: min(max(creditMinute, 0), 59),
            second: 0,
            of: todayStart
        ) ?? todayStart
        let daysBack = now >= todayCredit ? 1 : 2
        return calendar.date(byAdding: .day, value: -daysBack, to: todayStart)!
    }

    /// 日期显示（备注用）：yyyy-MM-dd。
    public static func formatDay(_ date: Date, calendar: Calendar = MimiCalendar.gregorian) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
}

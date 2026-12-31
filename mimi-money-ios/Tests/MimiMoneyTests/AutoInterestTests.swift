import XCTest
@testable import MimiMoneyCore

@MainActor
final class AutoInterestTests: XCTestCase {
    private let cal = MimiCalendar.gregorian

    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 10) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: h))!
    }

    private func makeStore(balance: Double) -> MimiStore {
        let store = MimiStore(inMemory: true)
        store.resetToCleanEmpty()
        store.addAccount(AccountItem(
            id: "acc_ryt",
            name: "Ryt Bank",
            subtitle: "Main Account",
            iconName: "🏦",
            balance: balance
        ))
        return store
    }

    private func interestTxs(_ store: MimiStore) -> [TransactionItem] {
        store.transactions
            .filter { $0.autoInterestAccountId == "acc_ryt" }
            .sorted(by: { $0.date < $1.date })
    }

    // Ryt Bank 官方例子：RM20,000 × 2.05% ÷ 365 = RM1.123287…，
    // 次日入账 RM1.12，零头 RM0.003287… 留着累积。
    func testEngineMatchesRytBankExample() {
        let accrual = AutoInterestEngine.dailyAccrual(endOfDayBalance: 20_000, ratePercent: 2.05)
        XCTAssertEqual(accrual, 1.1232876712, accuracy: 0.0000001)
        let posted = AutoInterestEngine.postedAmount(accrued: accrual)
        XCTAssertEqual(posted, 1.12, accuracy: 0.000001)
        XCTAssertEqual(accrual - posted, 0.0032876712, accuracy: 0.0000001)
    }

    func testEnginePostedAmountRoundsToNearestSen() {
        // Ryt 官方：四舍五入到分。每天 RM0.0072 也发 RM0.01（用户 statement 实证）。
        XCTAssertEqual(AutoInterestEngine.postedAmount(accrued: 0.0049), 0, accuracy: 0.000001)
        XCTAssertEqual(AutoInterestEngine.postedAmount(accrued: 0.005), 0.01, accuracy: 0.000001)
        XCTAssertEqual(AutoInterestEngine.postedAmount(accrued: 0.0072), 0.01, accuracy: 0.000001)
        XCTAssertEqual(AutoInterestEngine.postedAmount(accrued: 0.0149), 0.01, accuracy: 0.000001)
        XCTAssertEqual(AutoInterestEngine.postedAmount(accrued: 0.015), 0.02, accuracy: 0.000001)
        XCTAssertEqual(AutoInterestEngine.postedAmount(accrued: 0.0369), 0.04, accuracy: 0.000001)
        XCTAssertEqual(AutoInterestEngine.postedAmount(accrued: -0.002), 0, accuracy: 0.000001)
        XCTAssertEqual(AutoInterestEngine.postedAmount(accrued: 0.29), 0.29, accuracy: 0.000001)
        XCTAssertEqual(AutoInterestEngine.dailyAccrual(endOfDayBalance: -100, ratePercent: 4), 0, accuracy: 0.000001)
        XCTAssertEqual(AutoInterestEngine.dailyAccrual(endOfDayBalance: 100, ratePercent: 0), 0, accuracy: 0.000001)
    }

    func testParseRatePercent() {
        XCTAssertEqual(AutoInterestEngine.parseRatePercent("2.05"), 2.05)
        XCTAssertEqual(AutoInterestEngine.parseRatePercent("4"), 4)
        XCTAssertEqual(AutoInterestEngine.parseRatePercent(" 4.00% "), 4)
        XCTAssertEqual(AutoInterestEngine.parseRatePercent("2,05"), 2.05)
        XCTAssertNil(AutoInterestEngine.parseRatePercent(""))
        XCTAssertNil(AutoInterestEngine.parseRatePercent("0"))
        XCTAssertNil(AutoInterestEngine.parseRatePercent("-1"))
        XCTAssertNil(AutoInterestEngine.parseRatePercent("abc"))
        XCTAssertNil(AutoInterestEngine.parseRatePercent("101"))
    }

    func testEnableStartsTodayAndCreditsNextDay() {
        let store = makeStore(balance: 20_000)
        store.setAutoInterest(accountId: "acc_ryt", enabled: true, ratePercent: 2.05, now: date(2026, 1, 1))
        // 开启当天不补记以前的利息，当天日终还没到也不入账。
        XCTAssertEqual(store.processAutoInterest(now: date(2026, 1, 1, 23)), 0)
        XCTAssertTrue(interestTxs(store).isEmpty)
        // 第二天早上还没到入账时间（默认下午 2 点），银行还没给，不提前入账。
        XCTAssertEqual(store.processAutoInterest(now: date(2026, 1, 2, 8)), 0)
        // 下午到点后：1/1 日终利息入账，记录时间记在 1/2 14:00，与银行对齐。
        XCTAssertEqual(store.processAutoInterest(now: date(2026, 1, 2, 15)), 1)
        let txs = interestTxs(store)
        XCTAssertEqual(txs.count, 1)
        XCTAssertEqual(txs[0].amount, 1.12, accuracy: 0.000001)
        XCTAssertEqual(txs[0].type, .income)
        XCTAssertEqual(txs[0].primaryCategoryId, "inc_invest")
        XCTAssertEqual(txs[0].subCategoryId, "inc_invest_interest")
        XCTAssertEqual(txs[0].date, date(2026, 1, 2, 14))
        XCTAssertEqual(txs[0].autoInterestAccrualDate, date(2026, 1, 1, 0))
        XCTAssertEqual(store.accounts.first(where: { $0.id == "acc_ryt" })!.balance, 20_001.12, accuracy: 0.000001)
    }

    func testCatchUpMultipleDaysAndIdempotent() {
        let store = makeStore(balance: 20_000)
        store.setAutoInterest(accountId: "acc_ryt", enabled: true, ratePercent: 2.05, now: date(2026, 1, 1))
        // 几天没开 App：1/4 打开，补算 1/1–1/3 三天（四舍五入后 1.12 / 1.13 / 1.12）。
        XCTAssertEqual(store.processAutoInterest(now: date(2026, 1, 4, 15)), 3)
        let txs = interestTxs(store)
        XCTAssertEqual(txs.map(\.amount), [1.12, 1.13, 1.12])
        XCTAssertEqual(store.accounts.first(where: { $0.id == "acc_ryt" })!.balance, 20_003.37, accuracy: 0.000001)
        // 重复补算不重复记。
        XCTAssertEqual(store.processAutoInterest(now: date(2026, 1, 4, 21)), 0)
        XCTAssertEqual(interestTxs(store).count, 3)
        XCTAssertEqual(store.accounts.first(where: { $0.id == "acc_ryt" })!.balance, 20_003.37, accuracy: 0.000001)
    }

    func testResidualAccumulatesAndCanGoNegative() {
        let store = makeStore(balance: 50)
        store.setAutoInterest(accountId: "acc_ryt", enabled: true, ratePercent: 2.05, now: date(2026, 1, 1))
        // 每天约 RM0.0028：第一天四舍五入不够半分不发，第二天累积 RM0.0056
        // 四舍五入发 RM0.01（1/3 入账），零头变负；第三天扣完负零头不够，不发。
        XCTAssertEqual(store.processAutoInterest(now: date(2026, 1, 4, 15)), 1)
        XCTAssertEqual(interestTxs(store).first?.amount ?? 0, 0.01, accuracy: 0.000001)
        XCTAssertEqual(interestTxs(store).first?.date, date(2026, 1, 3, 14))
        let residual = store.accounts.first(where: { $0.id == "acc_ryt" })!.autoInterestResidual
        XCTAssertEqual(residual, -0.0015753425, accuracy: 0.0000001)
        XCTAssertEqual(store.accounts.first(where: { $0.id == "acc_ryt" })!.balance, 50.01, accuracy: 0.000001)
        // 第四天应计仍不够半分，不入账。
        XCTAssertEqual(store.processAutoInterest(now: date(2026, 1, 5, 15)), 0)
        XCTAssertEqual(interestTxs(store).count, 1)
    }

    func testSmallDailyInterestRoundsUpEveryDay() {
        // 用户 Main 实况：余额约 RM128，每天约 RM0.0072，银行每天发 RM0.01。
        let store = makeStore(balance: 128.19)
        store.setAutoInterest(accountId: "acc_ryt", enabled: true, ratePercent: 2.05, now: date(2026, 1, 1))
        XCTAssertEqual(store.processAutoInterest(now: date(2026, 1, 2, 15)), 1)
        XCTAssertEqual(interestTxs(store).first?.amount ?? 0, 0.01, accuracy: 0.000001)
    }

    func testRateChangeSettlesPastDaysAtOldRate() {
        let store = makeStore(balance: 10_000)
        store.setAutoInterest(accountId: "acc_ryt", enabled: true, ratePercent: 2.05, now: date(2026, 1, 1))
        // 1/5 才打开并改利率：1/1–1/4 先按旧利率 2.05% 结算（四舍五入后
        // 0.56 / 0.56 / 0.56 / 0.57，零头累积）。
        store.setAutoInterest(accountId: "acc_ryt", enabled: true, ratePercent: 4, now: date(2026, 1, 5, 15))
        XCTAssertEqual(interestTxs(store).map(\.amount), [0.56, 0.56, 0.56, 0.57])
        // 1/5 日终按新利率 4% 计，扣负零头后 1/6 入账 RM1.09。
        XCTAssertEqual(store.processAutoInterest(now: date(2026, 1, 6, 15)), 1)
        XCTAssertEqual(interestTxs(store).last?.amount ?? 0, 1.09, accuracy: 0.000001)
    }

    func testEndOfDayBalanceIncludesThatDaysSpending() {
        let store = makeStore(balance: 1_000)
        store.setAutoInterest(accountId: "acc_ryt", enabled: true, ratePercent: 4, now: date(2026, 1, 1))
        store.addTransaction(TransactionItem(
            ledgerId: store.currentLedgerId,
            type: .expense,
            amount: 400,
            primaryCategoryId: "exp_food",
            accountId: "acc_ryt",
            date: date(2026, 1, 1, 15)
        ))
        // 1/1 日终余额 RM600，利息 600 × 4% ÷ 365 = RM0.0657…，四舍五入入账 RM0.07。
        XCTAssertEqual(store.processAutoInterest(now: date(2026, 1, 2, 15)), 1)
        XCTAssertEqual(interestTxs(store).first?.amount ?? 0, 0.07, accuracy: 0.000001)
        XCTAssertEqual(store.accounts.first(where: { $0.id == "acc_ryt" })!.balance, 600.07, accuracy: 0.000001)
    }

    func testDisableStopsAccrualAndReenableDoesNotBackfill() {
        let store = makeStore(balance: 20_000)
        store.setAutoInterest(accountId: "acc_ryt", enabled: true, ratePercent: 2.05, now: date(2026, 1, 1))
        XCTAssertEqual(store.processAutoInterest(now: date(2026, 1, 2, 15)), 1)
        store.setAutoInterest(accountId: "acc_ryt", enabled: false, ratePercent: 2.05, now: date(2026, 1, 2, 16))
        XCTAssertEqual(store.processAutoInterest(now: date(2026, 1, 10, 15)), 0)
        XCTAssertEqual(interestTxs(store).count, 1)
        // 重新开启从当天算起，关闭期间不补记。
        store.setAutoInterest(accountId: "acc_ryt", enabled: true, ratePercent: 2.05, now: date(2026, 1, 10, 10))
        XCTAssertEqual(store.processAutoInterest(now: date(2026, 1, 11, 15)), 1)
        XCTAssertEqual(interestTxs(store).count, 2)
        XCTAssertEqual(interestTxs(store).last?.autoInterestAccrualDate, date(2026, 1, 10, 0))
    }

    func testCustomCreditTimeMatchesBankAfternoon() {
        let store = makeStore(balance: 20_000)
        // 银行下午 3:30 给利息，就设 15:30。
        store.setAutoInterest(
            accountId: "acc_ryt", enabled: true, ratePercent: 2.05,
            creditHour: 15, creditMinute: 30, now: date(2026, 1, 1)
        )
        XCTAssertEqual(store.processAutoInterest(now: date(2026, 1, 2, 15)), 0)
        XCTAssertEqual(store.processAutoInterest(now: date(2026, 1, 2, 16)), 1)
        let tx = interestTxs(store).first
        XCTAssertEqual(tx?.date, cal.date(from: DateComponents(year: 2026, month: 1, day: 2, hour: 15, minute: 30)))
        // 引擎层：入账时刻与到期计息日。
        XCTAssertEqual(
            AutoInterestEngine.latestDueAccrualDay(now: date(2026, 1, 2, 9), creditHour: 14, creditMinute: 0),
            date(2025, 12, 31, 0)
        )
        XCTAssertEqual(
            AutoInterestEngine.latestDueAccrualDay(now: date(2026, 1, 2, 15), creditHour: 14, creditMinute: 0),
            date(2026, 1, 1, 0)
        )
    }

    func testPreviewShowsExpectedNextCredit() {
        let store = makeStore(balance: 20_000)
        // 尚未开启时也能预览：假设今天开启，明天下午 2 点预计入账 RM1.12。
        var preview = store.autoInterestPreview(
            accountId: "acc_ryt", ratePercent: 2.05, creditHour: 14, creditMinute: 0, now: date(2026, 1, 1)
        )
        XCTAssertEqual(preview?.nextCreditDate, date(2026, 1, 2, 14))
        XCTAssertEqual(preview?.nextCreditAmount ?? 0, 1.12, accuracy: 0.000001)
        XCTAssertEqual(preview?.dailyAccrualEstimate ?? 0, 1.1232876712, accuracy: 0.0000001)

        store.setAutoInterest(accountId: "acc_ryt", enabled: true, ratePercent: 2.05, now: date(2026, 1, 1))
        // 第二天早上还没到入账时间：预计今天下午入账 RM1.12。
        preview = store.autoInterestPreview(
            accountId: "acc_ryt", ratePercent: 2.05, creditHour: 14, creditMinute: 0, now: date(2026, 1, 2, 9)
        )
        XCTAssertEqual(preview?.nextCreditDate, date(2026, 1, 2, 14))
        XCTAssertEqual(preview?.nextCreditAmount ?? 0, 1.12, accuracy: 0.000001)
        // 入账后预览下一次：1/3 下午，预计 RM1.13（含累积零头四舍五入）。
        XCTAssertEqual(store.processAutoInterest(now: date(2026, 1, 2, 15)), 1)
        preview = store.autoInterestPreview(
            accountId: "acc_ryt", ratePercent: 2.05, creditHour: 14, creditMinute: 0, now: date(2026, 1, 2, 16)
        )
        XCTAssertEqual(preview?.nextCreditDate, date(2026, 1, 3, 14))
        XCTAssertEqual(preview?.nextCreditAmount ?? 0, 1.13, accuracy: 0.000001)
    }

    func testPreviewSmallBalanceShowsNextActualCredit() {
        let store = makeStore(balance: 50)
        store.setAutoInterest(accountId: "acc_ryt", enabled: true, ratePercent: 2.05, now: date(2026, 1, 1))
        let preview = store.autoInterestPreview(
            accountId: "acc_ryt", ratePercent: 2.05, creditHour: 14, creditMinute: 0, now: date(2026, 1, 2, 9)
        )
        // 明天不够半分不发，预计直接显示下次真正入账：1/3 下午 RM0.01，不显示 RM0.00。
        XCTAssertEqual(preview?.nextCreditDate, date(2026, 1, 3, 14))
        XCTAssertEqual(preview?.nextCreditAmount ?? -1, 0.01, accuracy: 0.000001)
        XCTAssertEqual(preview?.dailyAccrualEstimate ?? 0, 0.0028082192, accuracy: 0.0000001)
    }

    func testOldArchiveDecodesWithoutAutoInterestFields() throws {
        let accountJSON = """
        {"id":"acc_old","name":"Old Bank","subtitle":"储蓄卡","iconName":"🏦","balance":123.45}
        """
        let account = try JSONDecoder().decode(AccountItem.self, from: Data(accountJSON.utf8))
        XCTAssertFalse(account.autoInterestEnabled)
        XCTAssertEqual(account.autoInterestRatePercent, 0)
        XCTAssertEqual(account.autoInterestResidual, 0)
        XCTAssertNil(account.autoInterestLastAccrualDate)
        XCTAssertEqual(account.autoInterestCreditHour, 14)
        XCTAssertEqual(account.autoInterestCreditMinute, 0)

        let txJSON = """
        {"id":"00000000-0000-0000-0000-0000000000AA","ledgerId":"ledger_main","type":"收入",\
        "amount":10,"currency":"MYR","primaryCategoryId":"inc_invest","accountId":"acc_old",\
        "note":"旧账","counterparty":"","discountAmount":0,"refundAmount":0,\
        "includeInStats":true,"includeInBudget":true,"tags":[],"attachmentPaths":[],\
        "date":0,"createdAt":0,"isConfirmed":true}
        """
        let tx = try JSONDecoder().decode(TransactionItem.self, from: Data(txJSON.utf8))
        XCTAssertNil(tx.autoInterestAccrualDate)
        XCTAssertNil(tx.autoInterestAccountId)
    }
}

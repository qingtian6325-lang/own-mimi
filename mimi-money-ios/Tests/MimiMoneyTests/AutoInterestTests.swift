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

    func testEnginePostedAmountFloorsToSenAndRequiresOneSen() {
        XCTAssertEqual(AutoInterestEngine.postedAmount(accrued: 0.0099), 0, accuracy: 0.000001)
        XCTAssertEqual(AutoInterestEngine.postedAmount(accrued: 0.01), 0.01, accuracy: 0.000001)
        XCTAssertEqual(AutoInterestEngine.postedAmount(accrued: 0.0199), 0.01, accuracy: 0.000001)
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
        // 第二天：1/1 日终利息入账，日期记在 1/2。
        XCTAssertEqual(store.processAutoInterest(now: date(2026, 1, 2, 8)), 1)
        let txs = interestTxs(store)
        XCTAssertEqual(txs.count, 1)
        XCTAssertEqual(txs[0].amount, 1.12, accuracy: 0.000001)
        XCTAssertEqual(txs[0].type, .income)
        XCTAssertEqual(txs[0].primaryCategoryId, "inc_invest")
        XCTAssertEqual(txs[0].subCategoryId, "inc_invest_interest")
        XCTAssertEqual(cal.startOfDay(for: txs[0].date), date(2026, 1, 2, 0))
        XCTAssertEqual(txs[0].autoInterestAccrualDate, date(2026, 1, 1, 0))
        XCTAssertEqual(store.accounts.first(where: { $0.id == "acc_ryt" })!.balance, 20_001.12, accuracy: 0.000001)
    }

    func testCatchUpMultipleDaysAndIdempotent() {
        let store = makeStore(balance: 20_000)
        store.setAutoInterest(accountId: "acc_ryt", enabled: true, ratePercent: 2.05, now: date(2026, 1, 1))
        // 几天没开 App：1/4 打开，补算 1/1–1/3 三天（零头累积后第三天发 RM1.13）。
        XCTAssertEqual(store.processAutoInterest(now: date(2026, 1, 4, 9)), 3)
        let txs = interestTxs(store)
        XCTAssertEqual(txs.map(\.amount), [1.12, 1.12, 1.13])
        XCTAssertEqual(store.accounts.first(where: { $0.id == "acc_ryt" })!.balance, 20_003.37, accuracy: 0.000001)
        // 重复补算不重复记。
        XCTAssertEqual(store.processAutoInterest(now: date(2026, 1, 4, 21)), 0)
        XCTAssertEqual(interestTxs(store).count, 3)
        XCTAssertEqual(store.accounts.first(where: { $0.id == "acc_ryt" })!.balance, 20_003.37, accuracy: 0.000001)
    }

    func testResidualAccumulatesUntilOneSen() {
        let store = makeStore(balance: 50)
        store.setAutoInterest(accountId: "acc_ryt", enabled: true, ratePercent: 2.05, now: date(2026, 1, 1))
        // 每天约 RM0.0028，前三天不够一分不入账，零头留着。
        XCTAssertEqual(store.processAutoInterest(now: date(2026, 1, 4, 9)), 0)
        XCTAssertTrue(interestTxs(store).isEmpty)
        let residual = store.accounts.first(where: { $0.id == "acc_ryt" })!.autoInterestResidual
        XCTAssertEqual(residual, 0.0084246575, accuracy: 0.0000001)
        // 第四天累积够一分，入账 RM0.01。
        XCTAssertEqual(store.processAutoInterest(now: date(2026, 1, 5, 9)), 1)
        XCTAssertEqual(interestTxs(store).first?.amount ?? 0, 0.01, accuracy: 0.000001)
        XCTAssertEqual(store.accounts.first(where: { $0.id == "acc_ryt" })!.balance, 50.01, accuracy: 0.000001)
    }

    func testRateChangeSettlesPastDaysAtOldRate() {
        let store = makeStore(balance: 10_000)
        store.setAutoInterest(accountId: "acc_ryt", enabled: true, ratePercent: 2.05, now: date(2026, 1, 1))
        // 1/5 才打开并改利率：1/1–1/4 先按旧利率 2.05% 结算（每天 RM0.56）。
        store.setAutoInterest(accountId: "acc_ryt", enabled: true, ratePercent: 4, now: date(2026, 1, 5, 9))
        XCTAssertEqual(interestTxs(store).map(\.amount), [0.56, 0.56, 0.56, 0.56])
        // 1/5 日终按新利率 4% 计，1/6 入账 RM1.10。
        XCTAssertEqual(store.processAutoInterest(now: date(2026, 1, 6, 9)), 1)
        XCTAssertEqual(interestTxs(store).last?.amount ?? 0, 1.10, accuracy: 0.000001)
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
        // 1/1 日终余额 RM600，利息 600 × 4% ÷ 365 = RM0.0657…，入账 RM0.06。
        XCTAssertEqual(store.processAutoInterest(now: date(2026, 1, 2, 9)), 1)
        XCTAssertEqual(interestTxs(store).first?.amount ?? 0, 0.06, accuracy: 0.000001)
        XCTAssertEqual(store.accounts.first(where: { $0.id == "acc_ryt" })!.balance, 600.06, accuracy: 0.000001)
    }

    func testDisableStopsAccrualAndReenableDoesNotBackfill() {
        let store = makeStore(balance: 20_000)
        store.setAutoInterest(accountId: "acc_ryt", enabled: true, ratePercent: 2.05, now: date(2026, 1, 1))
        XCTAssertEqual(store.processAutoInterest(now: date(2026, 1, 2, 9)), 1)
        store.setAutoInterest(accountId: "acc_ryt", enabled: false, ratePercent: 2.05, now: date(2026, 1, 2, 10))
        XCTAssertEqual(store.processAutoInterest(now: date(2026, 1, 10, 9)), 0)
        XCTAssertEqual(interestTxs(store).count, 1)
        // 重新开启从当天算起，关闭期间不补记。
        store.setAutoInterest(accountId: "acc_ryt", enabled: true, ratePercent: 2.05, now: date(2026, 1, 10, 10))
        XCTAssertEqual(store.processAutoInterest(now: date(2026, 1, 11, 9)), 1)
        XCTAssertEqual(interestTxs(store).count, 2)
        XCTAssertEqual(interestTxs(store).last?.autoInterestAccrualDate, date(2026, 1, 10, 0))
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

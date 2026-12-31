import SwiftUI

/// Gold「编辑账户」：名称 / 图标 / 备注 + 计入总资产 / 特别关注 / 默认收支账户。
public struct EditAccountView: View {
    @ObservedObject public var store: MimiStore
    public var accountId: String
    public var onDismiss: () -> Void
    public var onDeleted: () -> Void

    @State private var nameText: String = ""
    @State private var noteText: String = ""
    @State private var iconName: String = "💳"
    @State private var includeInAssets: Bool = true
    @State private var isSpecialFocus: Bool = false
    @State private var isDefaultAccount: Bool = false
    @State private var autoInterestEnabled: Bool = false
    @State private var autoInterestRateText: String = ""
    @State private var autoInterestCreditTime: Date = MimiCalendar.gregorian.date(
        bySettingHour: 14, minute: 0, second: 0, of: Date()
    ) ?? Date()
    @State private var showIconPicker: Bool = false
    @State private var showDeleteConfirm: Bool = false

    public init(
        store: MimiStore,
        accountId: String,
        onDismiss: @escaping () -> Void,
        onDeleted: @escaping () -> Void = {}
    ) {
        self.store = store
        self.accountId = accountId
        self.onDismiss = onDismiss
        self.onDeleted = onDeleted
    }

    private var account: AccountItem? {
        store.accounts.first(where: { $0.id == accountId })
    }

    private var autoInterestPreview: AutoInterestPreview? {
        guard autoInterestEnabled,
              let rate = AutoInterestEngine.parseRatePercent(autoInterestRateText) else { return nil }
        let comps = MimiCalendar.gregorian.dateComponents([.hour, .minute], from: autoInterestCreditTime)
        return store.autoInterestPreview(
            accountId: accountId,
            ratePercent: rate,
            creditHour: comps.hour ?? 14,
            creditMinute: comps.minute ?? 0
        )
    }

    static func formatPreviewMoment(_ date: Date) -> String {
        let c = MimiCalendar.gregorian.dateComponents([.month, .day, .hour, .minute], from: date)
        return String(format: "%d月%d日 %02d:%02d", c.month ?? 0, c.day ?? 0, c.hour ?? 0, c.minute ?? 0)
    }

    private var canSave: Bool {
        guard !nameText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        if autoInterestEnabled {
            return AutoInterestEngine.parseRatePercent(autoInterestRateText) != nil
        }
        return true
    }

    private var stickerIcons: [String] {
        var seen = Set<String>()
        var result: [String] = []
        for section in MimiStickerIconView.stickerGalleryItems {
            for icon in section.icons where seen.insert(icon).inserted {
                result.append(icon)
            }
        }
        if result.isEmpty {
            result = DefaultCatalog.stickerIconLibrary()
        }
        return result
    }

    public var body: some View {
        NavigationStack {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 14) {
                    VStack(spacing: 0) {
                        editRow(title: "账户名称") {
                            HStack(spacing: 8) {
                                TextField("账户名称", text: $nameText)
                                    .mimiFont(15, weight: .medium)
                                    .foregroundColor(MimiTheme.textPrimary)
                                    .multilineTextAlignment(.trailing)
                                Image(systemName: "pencil")
                                    .mimiFont(12, weight: .medium)
                                    .foregroundColor(MimiTheme.iconInactive)
                            }
                        }
                        Divider().padding(.leading, 16)
                        Button {
                            showIconPicker = true
                        } label: {
                            editRow(title: "账户图标") {
                                HStack(spacing: 8) {
                                    MimiStickerIconView(
                                        iconName: iconName,
                                        categoryName: nameText.isEmpty ? "账户" : nameText,
                                        transactionType: .income,
                                        size: 32
                                    )
                                    Image(systemName: "chevron.right")
                                        .mimiFont(12, weight: .semibold)
                                        .foregroundColor(MimiTheme.iconInactive)
                                }
                            }
                        }
                        .mimiPressable()
                        .accessibilityLabel(MimiL10n.string("账户图标"))
                        .accessibilityHint(MimiL10n.string("点按选择图标"))
                        Divider().padding(.leading, 16)
                        editRow(title: "备注") {
                            HStack(spacing: 8) {
                                TextField("备注", text: $noteText)
                                    .mimiFont(15, weight: .medium)
                                    .foregroundColor(MimiTheme.textPrimary)
                                    .multilineTextAlignment(.trailing)
                                Image(systemName: "pencil")
                                    .mimiFont(12, weight: .medium)
                                    .foregroundColor(MimiTheme.iconInactive)
                            }
                        }
                    }
                    .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(MimiTheme.cardBackground))

                    VStack(spacing: 0) {
                        toggleRow(
                            title: "计入总资产",
                            subtitle: "关闭后不计入净资产与资产合计",
                            isOn: $includeInAssets
                        )
                        Divider().padding(.leading, 16)
                        toggleRow(
                            title: "设为特别关注账户",
                            subtitle: "特别关注的账户可在资金账户列表顶部查看",
                            isOn: $isSpecialFocus
                        )
                        Divider().padding(.leading, 16)
                        toggleRow(
                            title: "设为默认收支账户",
                            subtitle: "记账时若未指定账户，将默认使用此账户",
                            isOn: $isDefaultAccount
                        )
                    }
                    .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(MimiTheme.cardBackground))

                    VStack(spacing: 0) {
                        toggleRow(
                            title: "自动利息",
                            subtitle: "按日终余额 × 年利率 ÷ 365 每天计息，次日记一笔利息收入",
                            isOn: $autoInterestEnabled
                        )
                        if autoInterestEnabled {
                            Divider().padding(.leading, 16)
                            editRow(title: "年利率") {
                                HStack(spacing: 6) {
                                    TextField("2.05", text: $autoInterestRateText)
                                        #if os(iOS)
                                        .keyboardType(.decimalPad)
                                        #endif
                                        .mimiFont(15, weight: .medium)
                                        .foregroundColor(MimiTheme.textPrimary)
                                        .multilineTextAlignment(.trailing)
                                        .frame(width: 80)
                                    Text("% p.a.")
                                        .mimiFont(13)
                                        .foregroundColor(MimiTheme.textMuted)
                                }
                            }
                            Divider().padding(.leading, 16)
                            editRow(title: "入账时间") {
                                DatePicker(
                                    "",
                                    selection: $autoInterestCreditTime,
                                    displayedComponents: .hourAndMinute
                                )
                                .labelsHidden()
                            }
                            if let preview = autoInterestPreview {
                                Divider().padding(.leading, 16)
                                editRow(title: "预计下次入账") {
                                    VStack(alignment: .trailing, spacing: 2) {
                                        Text("RM\(AutoInterestEngine.formatAmount(preview.nextCreditAmount))")
                                            .mimiFont(15, weight: .bold)
                                            .foregroundColor(MimiTheme.textPrimary)
                                        Text(Self.formatPreviewMoment(preview.nextCreditDate))
                                            .mimiFont(12)
                                            .foregroundColor(MimiTheme.textMuted)
                                    }
                                }
                                Text(String(
                                    format: MimiL10n.string("按当前余额每天约 RM%@，四舍五入到分入账，零头带到明天。"),
                                    String(format: "%.4f", preview.dailyAccrualEstimate)
                                ))
                                .mimiFont(12)
                                .foregroundColor(MimiTheme.textMuted)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 16)
                                .padding(.bottom, 10)
                            }
                            Text(MimiL10n.string("自己填利率，例如 Main Account 填 2.05、Save Pocket 填 4.00。入账时间设银行给利息的时间（例如下午 2 点），到那个时间才入账，记录与银行对得上，方便对账。第一次开启请先校准余额与银行一致，从今天开始算，不补记以前的利息。"))
                                .mimiFont(12)
                                .foregroundColor(MimiTheme.textMuted)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 16)
                                .padding(.bottom, 14)
                        }
                    }
                    .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(MimiTheme.cardBackground))
                }
                .padding(16)
                .padding(.bottom, 88)
            }
            .background(MimiTheme.background.ignoresSafeArea())
            .safeAreaInset(edge: .bottom) {
                Button(action: save) {
                    Text("保存", bundle: .mimiModule)
                        .mimiFont(16, weight: .bold)
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: MimiHIG.minTouch)
                        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(MimiTheme.expenseBlue))
                }
                .mimiPressable()
                .disabled(!canSave)
                .opacity(canSave ? 1 : 0.5)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(MimiTheme.background.ignoresSafeArea(edges: .bottom))
                .accessibilityLabel(MimiL10n.string("保存"))
            }
            .navigationTitle(MimiL10n.string("编辑账户"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(action: onDismiss) {
                        Image(systemName: "chevron.left")
                            .mimiFont(15, weight: .semibold)
                            .foregroundColor(MimiTheme.textPrimary)
                    }
                    .accessibilityLabel(MimiL10n.string("返回"))
                }
                ToolbarItem(placement: .destructiveAction) {
                    Button {
                        showDeleteConfirm = true
                    } label: {
                        Image(systemName: "trash")
                            .mimiFont(15, weight: .semibold)
                            .foregroundColor(MimiTheme.dangerRed)
                    }
                    .accessibilityLabel(MimiL10n.string("删除账户"))
                    .disabled(store.accounts.count <= 1)
                }
            }
            .onAppear(perform: loadFromAccount)
            .alert(MimiL10n.string("删除账户？"), isPresented: $showDeleteConfirm) {
                Button(MimiL10n.string("删除"), role: .destructive) {
                    store.deleteAccount(accountId: accountId)
                    onDeleted()
                    onDismiss()
                }
                Button(MimiL10n.string("取消"), role: .cancel) {}
            } message: {
                Text("删除后不可恢复。相关账单仍会保留，但不再关联此账户余额。", bundle: .mimiModule)
            }
            .sheet(isPresented: $showIconPicker) {
                iconPickerSheet
                    .mimiInteractiveSheet(detents: [.medium, .large])
            }
        }
    }

    private func loadFromAccount() {
        guard let account else { return }
        nameText = account.name
        noteText = account.subtitle
        iconName = account.iconName
        includeInAssets = account.includeInAssets
        isSpecialFocus = account.isSpecialFocus
        isDefaultAccount = account.isDefaultAccount
        autoInterestEnabled = account.autoInterestEnabled
        autoInterestRateText = account.autoInterestRatePercent > 0
            ? AutoInterestEngine.formatRatePercent(account.autoInterestRatePercent)
            : ""
        autoInterestCreditTime = MimiCalendar.gregorian.date(
            bySettingHour: account.autoInterestCreditHour,
            minute: account.autoInterestCreditMinute,
            second: 0,
            of: Date()
        ) ?? Date()
    }

    private func save() {
        guard var account = account else { return }
        let trimmed = nameText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        account.name = trimmed
        account.subtitle = noteText.trimmingCharacters(in: .whitespacesAndNewlines)
        account.iconName = iconName
        account.includeInAssets = includeInAssets
        account.isSpecialFocus = isSpecialFocus
        account.isDefaultAccount = isDefaultAccount
        store.updateAccount(account)
        let creditComps = MimiCalendar.gregorian.dateComponents([.hour, .minute], from: autoInterestCreditTime)
        store.setAutoInterest(
            accountId: accountId,
            enabled: autoInterestEnabled,
            ratePercent: AutoInterestEngine.parseRatePercent(autoInterestRateText) ?? 0,
            creditHour: creditComps.hour ?? 14,
            creditMinute: creditComps.minute ?? 0
        )
        onDismiss()
    }

    private func editRow<Content: View>(title: String, @ViewBuilder trailing: () -> Content) -> some View {
        HStack(spacing: 12) {
            Text(MimiL10n.string(title))
                .mimiFont(15, weight: .medium)
                .foregroundColor(MimiTheme.textPrimary)
            Spacer(minLength: 8)
            trailing()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(minHeight: MimiHIG.minTouch)
    }

    private func toggleRow(title: String, subtitle: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 4) {
                Text(MimiL10n.string(title))
                    .mimiFont(15, weight: .medium)
                    .foregroundColor(MimiTheme.textPrimary)
                Text(MimiL10n.string(subtitle))
                    .mimiFont(12)
                    .foregroundColor(MimiTheme.textMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .tint(MimiTheme.expenseBlue)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(minHeight: MimiHIG.minTouch)
    }

    private var iconPickerSheet: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 5), spacing: 12) {
                    ForEach(stickerIcons, id: \.self) { icon in
                        Button {
                            iconName = icon
                            showIconPicker = false
                        } label: {
                            MimiStickerIconView(
                                iconName: icon,
                                categoryName: nameText.isEmpty ? "账户" : nameText,
                                transactionType: .income,
                                size: 44
                            )
                            .padding(6)
                            .background(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(icon == iconName ? MimiTheme.tintBlueChip : MimiTheme.fillSubtle)
                            )
                        }
                        .mimiPressable()
                        .accessibilityLabel("图标 \(icon)")
                    }
                }
                .padding(16)
            }
            .background(MimiTheme.background.ignoresSafeArea())
            .navigationTitle(MimiL10n.string("选择图标"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(MimiL10n.string("关闭")) { showIconPicker = false }
                }
            }
        }
    }
}

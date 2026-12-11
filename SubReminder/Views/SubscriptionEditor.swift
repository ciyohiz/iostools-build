import SwiftUI

struct SubscriptionEditor: View {

    @Environment(\.presentationMode) private var presentationMode

    let original: Subscription?
    var onSave: (Subscription) -> Void

    @State private var name: String
    @State private var amountText: String
    @State private var currency: String
    @State private var cycle: BillingCycle
    @State private var interval: Int
    @State private var date: Date
    @State private var autoRenew: Bool
    @State private var remark: String

    private let currencies = ["¥", "$", "€", "£", "HK$", "MOP$"]

    init(original: Subscription?, onSave: @escaping (Subscription) -> Void) {
        self.original = original
        self.onSave = onSave
        _name = State(initialValue: original?.name ?? "")
        _amountText = State(initialValue: original.map { Money.text($0.amount) } ?? "")
        _currency = State(initialValue: original?.currencySymbol ?? "¥")
        _cycle = State(initialValue: original?.cycle ?? .monthly)
        _interval = State(initialValue: original?.customDays ?? 1)
        _date = State(initialValue: original?.date ?? CycleMath.startOfDay(Date()))
        _autoRenew = State(initialValue: original?.isAutoRenew ?? false)
        _remark = State(initialValue: original?.remark ?? "")
    }

    var body: some View {
        NavigationView {
            Form {
                Section {
                    TextField("如：Netflix / 阿里云盘", text: $name)
                        .disableAutocorrection(true)
                } header: {
                    Text("服务名称")
                }

                Section {
                    HStack(spacing: 10) {
                        Menu {
                            ForEach(currencies, id: \.self) { symbol in
                                Button(symbol) { currency = symbol }
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Text(currency)
                                    .font(.system(size: 17, weight: .semibold))
                                    .foregroundColor(Theme.accent)
                                Image(systemName: "chevron.up.chevron.down")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundColor(Theme.accent.opacity(0.6))
                            }
                        }

                        Divider().frame(height: 22)

                        TextField("金额，如 99", text: $amountText)
                            .keyboardType(.decimalPad)
                    }
                } header: {
                    Text("金额")
                }

                Section {
                    Picker("周期", selection: $cycle) {
                        ForEach(BillingCycle.allCases) { item in
                            Text(item.rawValue).tag(item)
                        }
                    }
                    .pickerStyle(SegmentedPickerStyle())

                    Stepper(value: intervalBinding, in: cycle.intervalRange) {
                        HStack {
                            Text(cycle.intervalTitle)
                            Spacer()
                            Text("\(interval)")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundColor(Theme.accent)
                        }
                    }

                    DatePicker("扣费日期", selection: $date, displayedComponents: .date)
                        .environment(\.locale, Locale(identifier: "zh_CN"))

                    Toggle(isOn: $autoRenew) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("自动续费")
                            Text("到期后自动顺延到最近的未来扣费日")
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                        }
                    }
                } header: {
                    Text("扣费周期")
                }

                Section {
                    TextField("可选，如：家庭共享 / 年付优惠", text: $remark)
                        .disableAutocorrection(true)
                } header: {
                    Text("备注")
                }
            }
            .navigationTitle(original == nil ? "添加订阅" : "修改订阅")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        presentationMode.wrappedValue.dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        save()
                    }
                    .disabled(!canSave)
                }
            }
        }
        .accentColor(Theme.accent)
        .onChange(of: cycle) { newValue in
            interval = newValue.defaultInterval
        }
    }

    private var intervalBinding: Binding<Int> {
        Binding(get: {
            let range = cycle.intervalRange
            return min(max(interval, range.lowerBound), range.upperBound)
        }, set: { newValue in
            interval = newValue
        })
    }

    private var parsedAmount: Double? {
        let cleaned = amountText
            .replacingOccurrences(of: "，", with: ".")
            .replacingOccurrences(of: ",", with: ".")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.isEmpty { return 0 }
        return Double(cleaned)
    }

    private var canSave: Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty && parsedAmount != nil
    }

    private func save() {
        guard let amount = parsedAmount else { return }
        var item = original ?? Subscription(name: name)
        item.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        item.amount = max(0, amount)
        item.currencySymbol = currency
        item.cycle = cycle
        item.customDays = max(1, interval)
        item.date = CycleMath.startOfDay(date)
        item.isAutoRenew = autoRenew
        item.remark = remark.trimmingCharacters(in: .whitespacesAndNewlines)
        onSave(item)
        presentationMode.wrappedValue.dismiss()
    }
}

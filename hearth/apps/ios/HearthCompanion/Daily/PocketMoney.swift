import SwiftUI

enum Money {
    static func string(_ cents: Int?, currency: String) -> String {
        guard let cents else { return "—" }
        return (Decimal(cents) / 100).formatted(.currency(code: currency))
    }
    static func parse(_ input: String) -> Int? {
        let clean = input.trimmed.replacingOccurrences(of: ",", with: ".")
        guard clean.wholeMatch(of: /[0-9]{1,4}(\.[0-9]{1,2})?/) != nil,
            let decimal = Decimal(string: clean, locale: Locale(identifier: "en_US_POSIX"))
        else { return nil }
        return NSDecimalNumber(decimal: decimal * 100).intValue
    }
    static func input(_ cents: Int?) -> String {
        guard let cents else { return "" }
        return "\(cents / 100)." + HomeClock.padded(cents % 100)
    }
}

struct PocketMoneyPage: View {
    @Environment(Household.self) private var home
    @State private var start: String?
    private var week: String { start ?? home.clock.weekStart }
    private var asOf: String { min(home.clock.today, home.clock.adding(6, to: week)) }
    var body: some View {
        Remote(Wire.PocketMoneyOverview.self, "/pocket-money?weekStart=\(week)&asOf=\(asOf)") { overview in
            HomePage {
                IntervalBar(title: overview.displayRange, unit: "week") { step in
                    start = min(home.clock.weekStart, home.clock.adding(7 * step, to: week))
                }
                if week != home.clock.weekStart { Button("This week") { start = nil } }
                if overview.children.isEmpty { Quiet("Add a child in Household & people.", icon: "person") }
                ForEach(overview.children, id: \.member.id) { child in
                    PocketMoneyCard(child: child, overview: overview)
                }
                if !overview.recentPayments.isEmpty {
                    Heading("Recent payments")
                    ForEach(overview.recentPayments) { payment in
                        let currency =
                            overview.children.first { $0.member.id == payment.memberId }?.currency ?? "AUD"
                        PaymentRow(payment: payment, currency: currency, asOf: overview.asOfDate)
                    }
                }
            }
        }
    }
}

private struct PocketMoneyCard: View {
    @Environment(Household.self) private var home
    let child: Wire.PocketMoneyChildSummary
    let overview: Wire.PocketMoneyOverview
    @State private var settings = false
    @State private var paying = false
    private func money(_ amount: Int?) -> String { Money.string(amount, currency: child.currency) }

    var body: some View {
        Panel {
            HStack {
                Avatar(child.member)
                Heading(child.member.displayName, child.status.readable)
            }
            ProgressView(value: Double(child.completionPercentage), total: 100) {
                Text(
                    "\(child.completedCount) of \(child.scheduledCount) chores · \(child.completionPercentage)%"
                ).font(.callout)
            }
            if child.weeklyAmountCents != nil {
                LabeledContent(child.payday?.readable ?? "Weekly", value: money(child.weeklyAmountCents))
                LabeledContent("Earned", value: money(child.earnedAmountCents))
                LabeledContent("Paid", value: money(child.paidAmountCents))
                LabeledContent("Remaining", value: money(child.remainingAmountCents)).font(.headline)
                if (child.remainingAmountCents ?? 0) > 0 {
                    Button("Record payment") { paying = true }.buttonStyle(.borderedProminent)
                }
            }
            if overview.weekStart == home.clock.weekStart {
                Button(child.weeklyAmountCents == nil ? "Set up pocket money" : "Change amount or payday") {
                    settings = true
                }
            }
        }.sheet(isPresented: $settings) { PocketMoneyForm(child: child, week: overview, paying: false) }
            .sheet(isPresented: $paying) { PocketMoneyForm(child: child, week: overview, paying: true) }
    }
}

private struct PocketMoneyForm: View {
    @Environment(Household.self) private var home
    let child: Wire.PocketMoneyChildSummary
    let week: Wire.PocketMoneyOverview
    let paying: Bool
    @State private var value = ""
    @State private var note = ""
    @State private var payday = ""
    private var cents: Int { Money.parse(value) ?? 0 }
    var body: some View {
        SheetFrame(title: paying ? "Record payment" : "Weekly pocket money") {
            Form {
                Section(child.member.displayName) {
                    TextField("Amount in \(child.currency)", text: $value).keyboardType(.decimalPad)
                    if paying {
                        TextField("Note", text: $note, axis: .vertical)
                        Quiet(
                            "Only record money already paid. Hearth won’t transfer any funds.",
                            icon: "info.circle")
                    } else {
                        Picker("Payday", selection: $payday) {
                            ForEach(Weekdays.labels, id: \.self) { Text($0).tag($0.lowercased()) }
                        }
                    }
                }
                Section {
                    if paying {
                        CommandButton(
                            "Record payment", prominent: true, closes: true,
                            confirm:
                                "Record \(Money.string(cents, currency: child.currency)) paid to \(child.member.displayName)?"
                        ) { id in
                            try await home.save(
                                "/pocket-money-payments",
                                Wire.RecordPocketMoneyPaymentRequest(
                                    requestId: id, memberId: child.member.id, weekStart: week.weekStart,
                                    asOfDate: week.asOfDate, amountCents: cents, note: note.orNil))
                        }.disabled(cents < 1 || cents > (child.remainingAmountCents ?? 0) || note.count > 240)
                            .id([value, note])
                    } else {
                        CommandButton("Save settings", prominent: true, closes: true) { id in
                            try await home.save(
                                "/members/\(child.member.id)/pocket-money-settings",
                                Wire.UpdatePocketMoneySettingsRequest(
                                    requestId: id, weeklyAmountCents: cents,
                                    payday: payday, weekStart: week.weekStart, asOfDate: week.asOfDate),
                                method: "PUT")
                        }.disabled(!(100...100000).contains(cents)).id([value, payday])
                    }
                }
            }.onAppear {
                value = Money.input(paying ? child.remainingAmountCents : child.weeklyAmountCents)
                payday = child.payday ?? "sunday"
            }
        }
    }
}

private struct PaymentRow: View {
    @Environment(Household.self) private var home
    let payment: Wire.PocketMoneyPayment
    let currency: String
    let asOf: String
    @State private var reason = ""
    var body: some View {
        Panel {
            LabeledContent(
                home.member(payment.memberId)?.displayName ?? "Past member",
                value: Money.string(payment.amountCents, currency: currency))
            Text(home.clock.stamp(payment.paidAt)).font(.caption).foregroundStyle(.secondary)
            if let note = payment.note { Text(note) }
            if let record = payment.void {
                Quiet("Voided · \(record.reason)", icon: "arrow.uturn.left")
            } else {
                DisclosureGroup("Void payment") {
                    TextField("Reason", text: $reason)
                    CommandButton(
                        "Void payment", destructive: true,
                        confirm: "Void this payment and retain its history?"
                    ) { id in
                        try await home.save(
                            "/pocket-money-payments/\(payment.id)/voids",
                            Wire.VoidPocketMoneyPaymentRequest(
                                requestId: id, asOfDate: asOf, reason: reason.trimmed))
                    }.disabled(!(3...240).contains(reason.trimmed.count)).id(reason)
                }
            }
        }
    }
}

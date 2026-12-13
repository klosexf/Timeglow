import SwiftUI
import Charts
import AppKit
import UniformTypeIdentifiers

enum UsageText {
    static func percent(_ value: Double, rounded: Bool = false) -> String {
        if value > 0, value < 1 { return "<1%" }
        return "\(Int(rounded ? value.rounded() : value.rounded(.down)))%"
    }
    static func time(_ seconds: Double) -> String {
        let s = Int(max(0, seconds)), m = s / 60
        if s == 0 { return "0 分钟" }
        if m == 0 { return "\(s) 秒" }
        if m < 60 { return "\(m) 分钟" }
        return m % 60 == 0 ? "\(m / 60) 小时" : "\(m / 60) 时 \(m % 60) 分"
    }
    static func day(_ date: Date) -> String { date.formatted(.dateTime.year().month().day().locale(Locale(identifier: "zh_CN"))) }
    static func range(_ interval: DateInterval, period: ReportPeriod) -> String {
        let first = interval.start, last = period == .all ? interval.end : interval.end.addingTimeInterval(-1)
        let calendar = Calendar.current
        if calendar.isDate(first, inSameDayAs: last) { return day(first) }
        let tail = calendar.isDate(first, equalTo: last, toGranularity: .month) ? "\(calendar.component(.day, from: last))日" : day(last)
        return day(first) + " – " + tail
    }
}

private struct StatisticsCard: ViewModifier {
    let compact: Bool
    var height: CGFloat = 0

    func body(content: Content) -> some View {
        content.frame(maxWidth: .infinity, minHeight: height, alignment: .topLeading)
            .padding(compact ? 14 : 20)
            .groupSurface()
    }
}

private func cardHeading(_ title: String, _ note: String = "") -> some View {
    HStack(alignment: .firstTextBaseline) {
        Text(title).font(Graphite.section)
        Spacer(minLength: 4)
        if !note.isEmpty { Text(note).font(.system(size: 12)).foregroundStyle(Graphite.muted) }
    }
}

private struct TimeMetric: View {
    let label: String
    let value: Double?
    let note: String
    let size: CGFloat
    var color = Graphite.ink
    var dot: Color?

    var body: some View {
        let reading = value.map(UsageText.time) ?? "—"
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                if let dot { Circle().fill(dot).frame(width: 8, height: 8) }
                Text(label).font(.system(size: 12, weight: .medium)).foregroundStyle(Graphite.muted)
            }
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                ForEach(Array(reading.split(separator: " ").enumerated()), id: \.offset) { _, part in
                    let unit = Int(part) == nil && part != "—"
                    Text(part).font(.system(size: unit ? 15 : size, weight: unit ? .medium : .semibold, design: .rounded))
                        .monospacedDigit().foregroundStyle(color.opacity(unit ? 0.82 : 1))
                }
            }
            .frame(height: size * 1.25, alignment: .leading)
            .lineLimit(1).minimumScaleFactor(0.62)
            Text(note).font(.system(size: 11)).foregroundStyle(Graphite.muted)
                .lineLimit(1).minimumScaleFactor(0.9)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label)，\(reading)，\(note)")
    }
}

private struct ReportDestination: Equatable {
    var period: ReportPeriod
    var anchor: Date
    var page: Int
}

struct StatisticsView: View {
    let monitor: MonitoringController
    @ObservedObject var navigation: WorkspaceNavigation
    @State private var report: UsageReport?
    @State private var loadedKey: ReportRefreshKey?
    @State private var failedKey: ReportRefreshKey?
    @State private var reportError = ""
    @State private var retry = 0
    @State private var exportError: String?
    @State private var parent: ReportDestination?
    @State private var showAll = false
    @State private var page = 0
    @State private var hoveredDay: Date?
    private var period: ReportPeriod { navigation.period }
    private var anchor: Date { navigation.anchor }
    private var key: ReportRefreshKey { monitor.reportRefreshKey(period: period, anchor: anchor) }
    private var displayed: UsageReport? {
        guard let loadedKey, loadedKey.period == key.period, loadedKey.anchor == key.anchor,
              loadedKey.scope == key.scope, loadedKey.today == key.today, failedKey != key else { return nil }
        return report
    }
    private var interval: DateInterval { displayed?.interval ?? period.interval(anchor: anchor, firstRecord: nil) }
    private var canAdvance: Bool { period != .all && interval.start < period.interval(anchor: Date(), firstRecord: nil).start }

    var body: some View {
        GeometryReader { geometry in
            let compact = geometry.size.width <= 900
            let inset: CGFloat = compact ? 18 : 26
            let gap: CGFloat = compact ? 11 : WorkspaceStyle.cardGap
            let width = max(0, geometry.size.width - 2 * inset - gap)
            ScrollView {
                VStack(alignment: .leading, spacing: gap) {
                    header(compact: compact)
                    if let report = displayed {
                        HStack(alignment: .top, spacing: gap) {
                            VStack(spacing: gap) {
                                VStack(alignment: .leading, spacing: compact ? 10 : 18) {
                                    metrics(report, compact: compact)
                                    Divider().opacity(0.55)
                                    TrendCard(report: report, period: period, compact: compact)
                                }.modifier(StatisticsCard(compact: compact, height: compact ? 228 : 306))
                                rankings(report, compact: compact)
                            }.frame(width: width * (compact ? 0.56 : 0.57))
                            VStack(spacing: gap) {
                                CategoryCard(categories: report.categories, compact: compact)
                                    .modifier(StatisticsCard(compact: compact, height: compact ? 228 : 306))
                                quotas(report, compact: compact)
                            }.frame(maxWidth: .infinity)
                        }
                    } else if failedKey == key {
                        ContentUnavailableView {
                            Label("未能读取统计", systemImage: "exclamationmark.triangle")
                        } description: { Text(reportError) } actions: {
                            Button("重新读取") { retry += 1 }
                        }.modifier(StatisticsCard(compact: compact))
                    } else {
                        ProgressView("正在读取统计…").controlSize(.small)
                            .frame(maxWidth: .infinity, minHeight: 220)
                    }
                }
                .padding(.horizontal, inset).padding(.top, compact ? 10 : 16).padding(.bottom, compact ? 12 : 22)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .task(id: navigation.section == "statistics" ? ReadRequest(key: key, retry: retry) : nil) {
            if navigation.section == "statistics" { await reload() }
        }
        .onChange(of: navigation.todayRequest) { parent = nil; page = 0; showAll = false }
        .alert("未能导出", isPresented: Binding(get: { exportError != nil }, set: { if !$0 { exportError = nil } })) { Button("好") { exportError = nil } } message: { Text(exportError ?? "") }
    }
    private struct ReadRequest: Hashable { var key: ReportRefreshKey; var retry: Int }
    private func reload() async {
        let requested = key
        failedKey = nil
        do {
            let result = try await monitor.report(period: requested.period, anchor: anchor)
            try Task.checkCancellation()
            guard requested == key else { return }
            report = result; loadedKey = requested
        } catch is CancellationError { }
        catch {
            guard !Task.isCancelled, requested == key else { return }
            reportError = error.localizedDescription; failedKey = requested
        }
    }

    private func goBack(_ previous: ReportDestination) {
        navigation.anchor = previous.anchor; navigation.period = previous.period; page = previous.page; parent = nil; showAll = false
    }
    private func move(_ amount: Int) {
        if let date = Calendar.current.date(byAdding: .day, value: amount * (period == .week ? 7 : 1), to: anchor) { navigation.anchor = date; page = 0; showAll = false }
    }
    private func arrow(_ name: String, direction: Int, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: direction < 0 ? "chevron.left" : "chevron.right").frame(width: 25, height: 28).contentShape(Rectangle()) }
            .buttonStyle(.plain).accessibilityLabel(name).help(name)
    }

    private func header(compact: Bool) -> some View {
        HStack(spacing: compact ? 9 : 15) {
            if let parent {
                let name = parent.period == .all ? "返回累计" : "返回周统计"
                Button { goBack(parent) } label: { Label(name, systemImage: "chevron.left") }
                    .labelStyle(.iconOnly).buttonStyle(.glass).help(name)
            }
            Text("使用统计").font(Graphite.heading).fixedSize()
            PeriodControl(period: Binding(get: { period }, set: { destination in
                parent = nil; showAll = false; page = 0; navigation.period = destination
            }), overview: false).frame(width: compact ? 154 : 172)

            Spacer(minLength: 0)
            if canAdvance {
                Button(period == .week ? "回到本周" : "回到今天") { navigation.anchor = Date(); page = 0 }
                    .buttonStyle(.plain).foregroundStyle(Graphite.link)
            }
            HStack(spacing: 4) {
                if period != .all {
                    arrow("上一周期", direction: -1) { move(-1) }
                        .disabled(interval.start <= Calendar.current.startOfDay(for: displayed?.firstRecord ?? report?.firstRecord ?? Date()))
                }
                Text(period == .all && displayed == nil ? "累计" : UsageText.range(interval, period: period))
                    .fontWeight(.medium).monospacedDigit().fixedSize()
                if period != .all { arrow("下一周期", direction: 1) { move(1) }.disabled(!canAdvance) }
            }
            Button(action: exportCSV) {
                if compact {
                    Label("导出 CSV", systemImage: "square.and.arrow.up").labelStyle(.iconOnly)
                } else {
                    Label("导出 CSV", systemImage: "square.and.arrow.up")
                }
            }
            .buttonStyle(.glass).controlSize(.large).help("导出当前周期的 CSV")
            .disabled(loadedKey != key || displayed?.days.contains(where: \.hasRecord) != true)
        }
        .font(.system(size: compact ? 12 : 13)).frame(minHeight: 38)
    }

    private func metrics(_ report: UsageReport, compact: Bool) -> some View {
        let count = report.days.filter(\.hasRecord).count
        let total = report.summary.totalSeconds
        let part = total > 0 ? UsageText.percent(report.summary.scopedSeconds / total * 100, rounded: true) : "—"
        let size: CGFloat = compact ? 26 : 33
        return HStack(spacing: compact ? 10 : 16) {
            TimeMetric(label: "全部应用用时", value: count > 0 ? total : nil,
                       note: count > 0 ? "网站已计入浏览器" : "此期间暂无记录", size: size, dot: Graphite.total)
            TimeMetric(label: "其中计入额度", value: count > 0 ? report.summary.scopedSeconds : nil,
                       note: "占全部用时 " + part, size: size, color: Graphite.safe, dot: Graphite.safe)
            if period != .day {
                TimeMetric(label: "日均使用", value: count > 0 ? report.averageSeconds : nil,
                           note: "按有记录的 \(count) 天计算", size: size)
            }
        }
    }

    private func rankings(_ report: UsageReport, compact: Bool) -> some View {
        let apps = report.summary.applications
        return VStack(alignment: .leading, spacing: compact ? 6 : 12) {
            HStack {
                cardHeading("应用与网站排行")
                if apps.count > 4 {
                    Button { showAll.toggle() } label: {
                        HStack(spacing: 4) {
                            Text(showAll ? "收起排行" : "查看全部 \(apps.count) 个应用")
                            Image(systemName: showAll ? "chevron.up" : "chevron.down").imageScale(.small)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(Graphite.link)
                }
            }
            if apps.isEmpty {
                Label("此期间暂无应用记录", systemImage: "square.grid.2x2")
                    .foregroundStyle(Graphite.muted).frame(maxWidth: .infinity, minHeight: 145)
            } else {
                UsageRows(applications: showAll ? apps : Array(apps.prefix(4)), dense: compact,
                          selectedApps: monitor.preferences.selectedApps,
                          websiteRules: monitor.preferences.websites,
                          addApplication: { monitor.addApplications([.init(bundleID: $0.id, name: $0.name)]) },
                          addWebsite: monitor.addWebsite)
            }
        }.modifier(StatisticsCard(compact: compact, height: compact ? 184 : 236))
    }

    private func quotas(_ report: UsageReport, compact: Bool) -> some View {
        let days = report.days
        let pageSize = 14
        let maxPage = max(0,(days.count-1)/pageSize)
        let end = max(0, days.count - min(page, maxPage)*pageSize)
        let visible = Array(days[max(0,end-pageSize)..<end])
        let recorded = days.filter(\.hasRecord)
        let reached = recorded.filter { $0.percent >= 100 }.count
        let limit = days.last?.quotaMinutes ?? monitor.preferences.quotaMinutes
        let varyingLimits = days.contains { $0.quotaMinutes != limit }
        return VStack(alignment: .leading, spacing: compact ? 10 : 16) {
            HStack(spacing: 5) {
                cardHeading("每日额度", varyingLimits ? "按当日限额" : "每日 " + UsageText.time(Double(limit*60)))
                if period == .all && maxPage > 0 {
                    arrow("更早的额度记录", direction: -1) { page = min(maxPage, page+1) }.disabled(page >= maxPage)
                    arrow("较新的额度记录", direction: 1) { page = max(0,page-1) }.disabled(page == 0)
                }
            }
            if period == .day, let day = days.first {
                dailyReading(day, compact: compact)
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text(recorded.isEmpty ? "—" : "\(reached)")
                        .font(.system(size: compact ? 26 : 32, weight: .semibold, design: .rounded))
                    Text("天达到限额").font(.system(size: 13, weight: .medium))
                    Spacer()
                    Text(recorded.isEmpty ? "暂无记录" : "共记录 \(recorded.count) 天")
                        .font(.system(size: 12)).foregroundStyle(Graphite.muted)
                }.accessibilityElement(children: .combine)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 7), spacing: 8) {
                    ForEach(visible) { day in quotaTile(day, compact: compact) }
                }
                Divider().opacity(0.6)
                if let day = visible.first(where: { $0.date == hoveredDay && $0.hasRecord }) ?? visible.last(where: \.hasRecord) {
                    HStack {
                        Text(day.date, format: .dateTime.month().day())
                        Text("已用 " + UsageText.time(day.scoped))
                        Spacer(minLength: 0)
                        Text(balance(day))
                            .foregroundStyle(Graphite.state(percent: day.percent, preferences: monitor.preferences).1)
                    }.font(.system(size: 12)).monospacedDigit().foregroundStyle(Graphite.muted)
                } else {
                    Text("此期间暂无额度记录").font(.system(size: 12)).foregroundStyle(Graphite.muted)
                }
            }
        }.modifier(StatisticsCard(compact: compact, height: compact ? 184 : 236))
    }

    private func balance(_ day: DailyUsage) -> String {
        let delta = Double(day.quotaMinutes * 60) - day.scoped
        if delta == 0 { return "额度已用尽" }
        return (delta > 0 ? "剩余 " : "超出 ") + UsageText.time(abs(delta))
    }

    private func dailyReading(_ day: DailyUsage, compact: Bool) -> some View {
        let state = Graphite.state(percent: day.percent, preferences: monitor.preferences)
        let diameter: CGFloat = compact ? 106 : 134
        return HStack(spacing: compact ? 16 : 26) {
            QuotaRing(fraction: day.percent / 100, color: day.hasRecord ? state.1 : Graphite.muted, stroke: 12)
                .frame(width: diameter, height: diameter)
                .overlay {
                    Text(day.hasRecord ? UsageText.percent(day.percent) : "—")
                        .font(.system(size: compact ? 23 : 29, weight: .semibold, design: .rounded))
                        .lineLimit(1).minimumScaleFactor(0.55).frame(width: diameter - 32)
                }
            VStack(alignment: .leading, spacing: 8) {
                Text(day.hasRecord ? state.0 : "暂无记录").foregroundStyle(day.hasRecord ? state.1 : Graphite.muted)
                if day.hasRecord {
                    Text(balance(day)).font(.system(size: compact ? 17 : 21, weight: .semibold))
                        .lineLimit(1).minimumScaleFactor(0.75)
                    Text("已用 " + UsageText.time(day.scoped)).foregroundStyle(Graphite.muted)
                }
            }.monospacedDigit()
        }.frame(maxWidth: .infinity, minHeight: compact ? 149 : 190)
    }

    private func quotaTile(_ day: DailyUsage, compact: Bool) -> some View {
        let status = day.date > Date() ? "尚未到" : "无记录"
        let value = day.hasRecord ? UsageText.percent(day.percent) : "—"
        let state = Graphite.state(percent: day.percent, preferences: monitor.preferences)
        let color = day.hasRecord ? state.1 : Graphite.muted
        let diameter: CGFloat = compact ? 27 : 34
        return Button {
            parent = .init(period: period, anchor: anchor, page: page)
            navigation.period = .day; navigation.anchor = day.date; page = 0; showAll = false
        } label: {
            VStack(spacing: compact ? 5 : 7) {
                Text(day.date, format: .dateTime.month(.twoDigits).day(.twoDigits)).font(.system(size: 11)).foregroundStyle(Graphite.muted)
                QuotaRing(fraction: day.percent/100, color: color, stroke: compact ? 4 : 5)
                    .frame(width: diameter, height: diameter)
                Text(value).font(.system(size: 12, weight: .semibold, design: .rounded)).foregroundStyle(color)
            }
            .monospacedDigit().lineLimit(1).minimumScaleFactor(0.68)
            .frame(maxWidth: .infinity).padding(.vertical, 5)
            .background(.white.opacity(hoveredDay == day.date ? 0.085 : 0), in: RoundedRectangle(cornerRadius: 10))
            .contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(!day.hasRecord)
            .onDisappear { if hoveredDay == day.date { hoveredDay = nil } }
            .onHover { inside in
                if inside && day.hasRecord { hoveredDay = day.date } else if hoveredDay == day.date { hoveredDay = nil }
            }
            .help(day.hasRecord ? UsageText.time(day.scoped) + " / " + UsageText.time(Double(day.quotaMinutes*60)) + "，查看当日统计" : status)
            .accessibilityLabel(UsageText.day(day.date) + "，" + (day.hasRecord ? "\(value)，\(state.0)，\(balance(day))" : status))
    }

    private func exportCSV() {
        guard loadedKey == key, let report = displayed, report.days.contains(where: \.hasRecord) else { return }
        let dates = report.days.map { ReminderContext.dayKey(at: $0.date) }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "Timeglow_\(dates.first ?? "")_\(dates.last ?? "").csv"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        var rows = [["日期", "应用", "使用分钟"]]
        for day in report.days where day.hasRecord {
            rows += (report.timesByDay[day.date] ?? []).map { [ReminderContext.dayKey(at: day.date), $0.name, String(format: "%.2f", $0.seconds / 60)] }
        }
        let csv = "\u{feff}" + rows.map { row in row.map { value in
            let safe = value.first.map { "=+-@".contains($0) } == true ? "'" + value : value
            return "\"" + safe.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }.joined(separator: ",") }.joined(separator: "\r\n")
        do { try csv.write(to: url, atomically: true, encoding: .utf8) } catch { exportError = error.localizedDescription }
    }
}

private struct CategoryCard: View {
    let categories: [UsageCategory]
    let compact: Bool
    @State private var highlighted: String?

    var body: some View {
        let diameter: CGFloat = compact ? 94 : 142
        let total = categories.reduce(0) { $0 + $1.seconds }
        let featured = categories.first(where: { $0.name == highlighted }) ?? categories.first
        VStack(alignment: .leading, spacing: compact ? 7 : 12) {
            cardHeading("用途分类", "按应用归类")
            ZStack {
                if let featured {
                    Chart(categories) { category in
                        SectorMark(angle: .value("用时", category.seconds), innerRadius: .ratio(0.77),
                                   angularInset: categories.count > 1 ? min(1.1, diameter * .pi * category.seconds / max(total, 1) * 0.18) : 0)
                            .cornerRadius(3)
                            .foregroundStyle(Graphite.categoryColor(category.name).gradient)
                            .opacity(highlighted == nil || featured.id == category.id ? 1 : 0.46)
                    }.accessibilityHidden(true)
                    VStack(spacing: 2) {
                        Text(UsageText.percent(featured.seconds / max(total,1) * 100, rounded: true))
                            .font(.system(size: compact ? 20 : 28, weight: .semibold, design: .rounded))
                        Text(featured.name).font(.system(size: compact ? 11 : 12)).foregroundStyle(Graphite.muted)
                    }.accessibilityHidden(true)
                } else {
                    Circle().strokeBorder(Graphite.line, lineWidth: 12)
                    Text("无记录").foregroundStyle(Graphite.muted)
                }
            }.frame(width: diameter, height: diameter).frame(maxWidth: .infinity)
            if categories.isEmpty {
                Text("有记录后显示各类占比").foregroundStyle(Graphite.muted).frame(maxWidth: .infinity)
            }
            VStack(spacing: 0) {
                ForEach(categories) { category in
                    HStack(spacing: 8) {
                        Circle().fill(Graphite.categoryColor(category.name)).frame(width: 8, height: 8)
                        Text(category.name)
                        Spacer(minLength: 0)
                        Text(UsageText.time(category.seconds)).foregroundStyle(Graphite.muted)
                        Text(UsageText.percent(category.seconds / max(total,1) * 100, rounded: true))
                            .fontWeight(.medium).frame(width: 46, alignment: .trailing)
                    }
                    .font(.system(size: compact ? 12 : 13)).monospacedDigit()
                    .frame(height: compact ? 20 : 24).contentShape(Rectangle())
                    .accessibilityElement(children: .combine)
                    .onHover { inside in
                        if inside { highlighted = category.id } else if highlighted == category.id { highlighted = nil }
                    }
                }
            }
        }.onChange(of: categories.map(\.id)) { highlighted = nil }
    }
}

private struct TrendCard: View {
    let report: UsageReport
    let period: ReportPeriod
    let compact: Bool
    @State private var selected: Date?
    private var monthly: Bool { period == .all && report.days.count > 45 }
    private var points: [UsageTrendPoint] {
        guard monthly else { return report.trend }
        return Dictionary(grouping: report.trend) { Calendar.current.dateInterval(of: .month, for: $0.date)!.start }
            .map { start, group in UsageTrendPoint(date: start, total: group.reduce(0) { $0 + $1.total }, scoped: group.reduce(0) { $0 + $1.scoped }, hasRecord: group.contains(where: \.hasRecord)) }
            .sorted { $0.date < $1.date }
    }
    private func label(_ date: Date, axis: Bool) -> String {
        let c = Calendar.current
        if period == .day { return String(format: axis ? "%d时" : "%02d:00", c.component(.hour, from: date)) }
        if monthly { return date.formatted(.dateTime.year().month().locale(Locale(identifier: "zh_CN"))) }
        if axis && period == .week { return ["周日","周一","周二","周三","周四","周五","周六"][c.component(.weekday, from: date)-1] }
        return axis ? date.formatted(.dateTime.month(.twoDigits).day(.twoDigits)) : UsageText.day(date)
    }
    private func detail(_ point: UsageTrendPoint) -> String {
        if point.date > Date() { return "尚未到" }
        return point.hasRecord ? "全部 " + UsageText.time(point.total) + " · 计入额度 " + UsageText.time(point.scoped) : "无记录"
    }
    var body: some View {
        let buckets = points, slots = buckets.indices.map { String($0) }
        let latest = buckets.lastIndex(where: { $0.date <= Date() && $0.hasRecord }) ?? 0
        let current = buckets.firstIndex(where: { $0.date == selected }) ?? latest
        let divisor: Double = period != .day && (buckets.map(\.total).max() ?? 0) >= 7200 ? 3600 : 60
        let stride = period == .day ? 4 : max(1, Int(ceil(Double(slots.count) / (monthly ? (compact ? 3 : 4) : 7))))
        let peak = (buckets.map(\.total).max() ?? 0) / divisor
        VStack(alignment: .leading, spacing: compact ? 6 : 9) {
            cardHeading("用时趋势", divisor == 3600 ? "小时" : "分钟")
            Chart(Array(buckets.enumerated()), id: \.element.id) { index, point in
                BarMark(x: .value("时段", String(index)), yStart: .value("起点",0), yEnd: .value("全部", point.total / divisor), width: .ratio(period == .week ? 0.48 : 0.68))
                    .cornerRadius(period == .week ? 5 : 2)
                    .foregroundStyle(Graphite.total.gradient)
                    .opacity(index == current ? 1 : 0.70)
                    .accessibilityLabel(label(point.date, axis: false))
                    .accessibilityValue(detail(point))
                BarMark(x: .value("时段", String(index)), yStart: .value("起点",0), yEnd: .value("计入额度",point.scoped / divisor), width: .ratio(period == .week ? 0.48 : 0.68))
                    .cornerRadius(period == .week ? 4 : 2)
                    .foregroundStyle(Graphite.safe.gradient)
                    .accessibilityHidden(true)
            }
                .chartYScale(domain: 0...max(1, ceil(peak)))
                .chartXScale(domain: slots, range: .plotDimension(startPadding: period == .week ? 0 : monthly ? 32 : 14,
                                                               endPadding: period == .week ? 0 : monthly ? 32 : 14))
                .chartXAxis {
                    AxisMarks(values: slots.indices.compactMap { $0.isMultiple(of: stride) ? slots[$0] : nil }) { value in
                        if let key = value.as(String.self), let i = Int(key), buckets.indices.contains(i) {
                            AxisValueLabel(collisionResolution: .disabled) {
                                Text(label(buckets[i].date, axis: true))
                                    .font(.system(size: 11)).fixedSize()
                                    .foregroundStyle(i == current ? Graphite.ink : Graphite.muted)
                            }
                        }
                    }
                }.chartYAxis {
                    AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) {
                        AxisGridLine(stroke: StrokeStyle(lineWidth: 0.75, dash: [3, 3])).foregroundStyle(.white.opacity(0.15))
                        AxisValueLabel().font(.system(size: 11)).foregroundStyle(Graphite.muted)
                    }
                }
                .chartOverlay { proxy in GeometryReader { geometry in
                    Rectangle().fill(.clear).contentShape(Rectangle())
                        .onContinuousHover { phase in
                            if case .active(let p) = phase { select(p, proxy, geometry, buckets) }
                        }.onTapGesture { p in select(p, proxy, geometry, buckets) }
                } }
                .frame(height: compact ? 91 : 128)
                .focusable().onMoveCommand { direction in
                    guard !buckets.isEmpty, direction == .left || direction == .right else { return }
                    selected = buckets[max(0,min(buckets.count-1,current + (direction == .left ? -1 : 1)))].date
                }.accessibilityLabel("用时趋势，左右方向键选择时段")
            if buckets.indices.contains(current) {
                let p = buckets[current]
                HStack(spacing: 8) {
                    Text(label(p.date, axis: false)).fontWeight(.semibold)
                    Text(detail(p)).foregroundStyle(Graphite.muted)
                }
                .font(.system(size: compact ? 11 : 12)).monospacedDigit().fixedSize(horizontal: false, vertical: true)
                .accessibilityElement(children: .combine)
            }
        }
    }
    private func select(_ p: CGPoint, _ proxy: ChartProxy, _ geometry: GeometryProxy, _ points: [UsageTrendPoint]) {
        guard let frame = proxy.plotFrame, geometry[frame].contains(p),
              let key = proxy.value(atX: p.x - geometry[frame].minX, as: String.self),
              let i = Int(key), points.indices.contains(i) else { return }
        selected = points[i].date
    }
}

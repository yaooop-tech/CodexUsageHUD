import Foundation

struct TokenChartViewport: Equatable {
    static let secondsPerDay: TimeInterval = 86_400

    let firstDate: Date
    let lastDate: Date
    let maximumDays: Double
    let calendar: Calendar
    var leadingDate: Date
    var visibleDays: Double

    init(
        trend: TokenUsageTrend,
        selectedRange: TokenChartRange? = .sevenDays,
        previous: TokenChartViewport? = nil
    ) {
        let first = trend.points.first?.date ?? Date()
        let last = trend.points.last?.date ?? first
        firstDate = first
        lastDate = last
        maximumDays = max(1, Double(trend.points.count))
        calendar = trend.calendar
        visibleDays = maximumDays
        leadingDate = first
        if selectedRange == nil, let previous {
            // Manual exploration stays on the same dates when a refresh adds a day.
            visibleDays = min(previous.visibleDays, maximumDays)
            leadingDate = previous.leadingDate
            clamp()
        } else {
            select(selectedRange ?? .sevenDays)
        }
    }

    var domainLength: TimeInterval {
        if visibleDays == maximumDays { return lastDate.timeIntervalSince(firstDate) }
        // Presets cover whole local days, including 23- and 25-hour days.
        if visibleDays.rounded() == visibleDays,
           let start = calendar.date(byAdding: .day, value: 1 - Int(visibleDays), to: lastDate) {
            return lastDate.timeIntervalSince(start)
        }
        return min(lastDate.timeIntervalSince(firstDate), (visibleDays - 1) * Self.secondsPerDay)
    }

    var plotDomain: ClosedRange<Date> {
        if visibleDays <= 1 {
            return leadingDate.addingTimeInterval(-Self.secondsPerDay / 2)
                ... leadingDate.addingTimeInterval(Self.secondsPerDay / 2)
        }
        return leadingDate ... trailingDate
    }

    var trailingDate: Date {
        leadingDate.addingTimeInterval(domainLength)
    }

    var middleDate: Date {
        leadingDate.addingTimeInterval(domainLength / 2)
    }

    var isDefault: Bool {
        matches(.sevenDays)
    }

    mutating func reset() {
        select(.sevenDays)
    }

    mutating func select(_ range: TokenChartRange) {
        visibleDays = range.visibleDays(
            maximumDays: maximumDays,
            lastDate: lastDate,
            calendar: calendar)
        leadingDate = lastDate.addingTimeInterval(-domainLength)
        clamp()
    }

    func matches(_ range: TokenChartRange) -> Bool {
        abs(visibleDays - range.visibleDays(
            maximumDays: maximumDays,
            lastDate: lastDate,
            calendar: calendar)) < 0.02
            && abs(trailingDate.timeIntervalSince(lastDate)) < 120
    }

    mutating func zoom(scale: Double, anchorFraction: Double) {
        let anchor = min(1, max(0, anchorFraction))
        let anchorDate = leadingDate.addingTimeInterval(domainLength * anchor)
        visibleDays = min(maximumDays, max(min(3, visibleDays), visibleDays / max(scale, 0.01)))
        leadingDate = anchorDate.addingTimeInterval(-domainLength * anchor)
        clamp()
    }

    mutating func pan(from start: Date, translation: CGFloat, plotWidth: CGFloat) {
        guard plotWidth > 1 else { return }
        let seconds = Double(translation / plotWidth) * domainLength
        leadingDate = start.addingTimeInterval(-seconds)
        clamp()
    }

    mutating func pan(by translation: CGFloat, plotWidth: CGFloat) {
        pan(from: leadingDate, translation: translation, plotWidth: plotWidth)
    }

    mutating func clamp() {
        visibleDays = min(maximumDays, max(1, visibleDays))
        let latestLeading = lastDate.addingTimeInterval(-domainLength)
        if leadingDate < firstDate {
            leadingDate = firstDate
        }
        if leadingDate > latestLeading {
            leadingDate = max(firstDate, latestLeading)
        }
    }
}

enum TokenChartRange: String, CaseIterable, Identifiable, Equatable {
    case all
    case yearToDate
    case sixMonths
    case oneMonth
    case sevenDays

    static let displayOrder: [TokenChartRange] = [
        .all,
        .yearToDate,
        .sixMonths,
        .oneMonth,
        .sevenDays,
    ]

    var id: String { rawValue }

    func visibleDays(
        maximumDays: Double,
        lastDate: Date,
        calendar: Calendar
    ) -> Double {
        let requestedDays: Double
        switch self {
        case .all: requestedDays = maximumDays
        case .yearToDate:
            requestedDays = yearToDateDayCount(
                endingAt: lastDate,
                calendar: calendar)
        case .sixMonths:
            requestedDays = calendarMonthDayCount(
                months: 6,
                endingAt: lastDate,
                calendar: calendar)
        case .oneMonth:
            requestedDays = calendarMonthDayCount(
                months: 1,
                endingAt: lastDate,
                calendar: calendar)
        case .sevenDays: requestedDays = 7
        }
        return min(maximumDays, requestedDays)
    }

    private func yearToDateDayCount(
        endingAt lastDate: Date,
        calendar: Calendar
    ) -> Double {
        let year = calendar.component(.year, from: lastDate)
        guard let firstDay = calendar.date(
            from: DateComponents(year: year, month: 1, day: 1))
        else {
            return 365
        }
        let days = calendar.dateComponents(
            [.day],
            from: firstDay,
            to: lastDate).day ?? 364
        return Double(max(1, days + 1))
    }

    private func calendarMonthDayCount(
        months: Int,
        endingAt lastDate: Date,
        calendar: Calendar
    ) -> Double {
        guard let leadingDate = calendar.date(
            byAdding: .month,
            value: -months,
            to: lastDate)
        else {
            return Double(months * 30)
        }
        let days = calendar.dateComponents(
            [.day],
            from: leadingDate,
            to: lastDate).day ?? months * 30
        return Double(max(3, days + 1))
    }

    func label(language: AppLanguage) -> String {
        switch (self, language) {
        case (.all, .english): return "All"
        case (.yearToDate, .english): return "YTD"
        case (.sixMonths, .english): return "6M"
        case (.oneMonth, .english): return "1M"
        case (.sevenDays, .english): return "7D"
        case (.all, .chinese): return "全部"
        case (.yearToDate, .chinese): return "YTD"
        case (.sixMonths, .chinese): return "半年"
        case (.oneMonth, .chinese): return "1月"
        case (.sevenDays, .chinese): return "7日"
        }
    }

    func accessibilityLabel(language: AppLanguage) -> String {
        switch (self, language) {
        case (.all, .english): return "Show all token history"
        case (.yearToDate, .english): return "Show token history from the start of this year"
        case (.sixMonths, .english): return "Show the latest six months"
        case (.oneMonth, .english): return "Show the latest month"
        case (.sevenDays, .english): return "Show the latest seven days"
        case (.all, .chinese): return "显示全部 Token 历史"
        case (.yearToDate, .chinese): return "显示今年年初至今"
        case (.sixMonths, .chinese): return "显示最近半年"
        case (.oneMonth, .chinese): return "显示最近一个月"
        case (.sevenDays, .chinese): return "显示最近七日"
        }
    }
}

struct TokenChartRenderWindow: Equatable {
    typealias Point = TokenUsageTrend.Point

    let points: [Point]
    let selectablePoints: [Point]
    let yDomain: ClosedRange<Double>
    let statistics: TokenUsageTrend.Statistics

    /// TokenUsageTrend already orders the daily buckets. Slice only the visible
    /// interval, without sorting or walking the full history for each gesture.
    init(
        points source: [Point],
        leadingDate: Date,
        trailingDate: Date,
        hasSourceData: Bool = true
    ) {
        let first = Self.lowerBound(in: source, date: leadingDate)
        let after = Self.lowerBound(in: source, date: trailingDate, includingEqual: true)
        let visible = Array(source[first ..< max(first, after)])
        selectablePoints = visible
        statistics = .init(points: visible, hasSourceData: hasSourceData)

        var rendered = visible
        if leadingDate < trailingDate {
            if let leading = Self.boundaryPoint(in: source, before: first, at: leadingDate) {
                rendered.insert(leading, at: 0)
            }
            if let trailing = Self.boundaryPoint(in: source, before: after, at: trailingDate) {
                rendered.append(trailing)
            }
        }
        points = rendered
        let peak = max(Double(rendered.lazy.map(\.tokens).max() ?? 0), 1)
        yDomain = (-peak * 0.035) ... (peak * 1.08)
    }

    func nearestPoint(to date: Date) -> Point? {
        let index = Self.lowerBound(in: selectablePoints, date: date)
        if index == 0 { return selectablePoints.first }
        if index == selectablePoints.count { return selectablePoints.last }
        let before = selectablePoints[index - 1]
        let after = selectablePoints[index]
        return date.timeIntervalSince(before.date) <= after.date.timeIntervalSince(date) ? before : after
    }

    func step(from date: Date?, by offset: Int) -> Point? {
        guard statistics.total != nil, !selectablePoints.isEmpty else { return nil }
        guard let date else { return offset > 0 ? selectablePoints.first : selectablePoints.last }
        let current = Self.lowerBound(in: selectablePoints, date: date)
        return selectablePoints[min(selectablePoints.count - 1, max(0, current + offset))]
    }

    private static func lowerBound(in points: [Point], date: Date, includingEqual: Bool = false) -> Int {
        var lower = 0, upper = points.count
        while lower < upper {
            let mid = (lower + upper) / 2
            let candidate = points[mid].date
            if candidate < date || (includingEqual && candidate == date) {
                lower = mid + 1
            } else {
                upper = mid
            }
        }
        return lower
    }

    private static func boundaryPoint(in points: [Point], before index: Int, at date: Date) -> Point? {
        guard index > 0, index < points.count else { return nil }
        let previous = points[index - 1]
        let next = points[index]
        guard previous.date < date, date < next.date else { return nil }
        let progress = date.timeIntervalSince(previous.date) / next.date.timeIntervalSince(previous.date)
        let interpolated = Double(previous.tokens)
            + (Double(next.tokens) - Double(previous.tokens)) * progress
        return Point(
            sourceDate: "viewport-\(date.timeIntervalSince1970)",
            date: date,
            tokens: Int64(interpolated.rounded()))
    }
}

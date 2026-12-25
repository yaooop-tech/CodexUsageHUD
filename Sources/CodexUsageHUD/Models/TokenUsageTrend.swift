import Foundation

struct TokenUsageTrend: Equatable, Sendable {
    struct Point: Identifiable, Equatable, Sendable {
        let sourceDate: String
        let date: Date
        let tokens: Int64

        var id: String { sourceDate }

        var shortDateLabel: String {
            let parts = sourceDate.split(separator: "-")
            guard parts.count == 3, let month = Int(parts[1]), let day = Int(parts[2]) else {
                return sourceDate
            }
            return "\(month)/\(day)"
        }
    }

    /// Only whole calendar days count. Interpolated chart endpoints are
    /// drawing aids and must never contribute to usage, peaks or averages.
    struct Statistics: Equatable, Sendable {
        let first: Point?
        let last: Point?
        let dayCount: Int
        let total: Int64?
        let dailyAverage: Int64?
        let peakPoint: Point?

        init(points: [Point], hasSourceData: Bool) {
            first = points.first
            last = points.last
            dayCount = points.count
            guard hasSourceData, !points.isEmpty else {
                total = nil
                dailyAverage = nil
                peakPoint = nil
                return
            }
            let sum = points.reduce(Int64(0)) { $0 + $1.tokens }
            total = sum
            dailyAverage = Int64((Double(sum) / Double(points.count)).rounded())
            peakPoint = points.max { $0.tokens < $1.tokens }
        }

        func dateLabel(_ point: Point) -> String {
            if first?.sourceDate.prefix(4) != last?.sourceDate.prefix(4) {
                return point.sourceDate
            }
            return point.shortDateLabel
        }

        var rangeLabel: String {
            guard let first, let last else { return "" }
            if first == last { return dateLabel(first) }
            return "\(dateLabel(first))–\(dateLabel(last))"
        }

        func totalLabel(language: AppLanguage) -> String {
            if total == nil { return language == .chinese ? "总量" : "Total" }
            return language == .chinese ? "\(dayCount) 日总量" : "\(dayCount)D total"
        }

        func accessibilityDescription(language: AppLanguage) -> String {
            guard let total, let dailyAverage, let peakPoint else {
                return L10n.text(.tokenUnavailable, language: language)
            }
            switch language {
            case .english:
                let days = dayCount == 1 ? "1 day" : "\(dayCount) days"
                return "Token usage \(rangeLabel), \(days), total \(total), daily average \(dailyAverage), daily peak \(peakPoint.tokens) on \(dateLabel(peakPoint))"
            case .chinese:
                return "Token 使用量 \(rangeLabel)，共 \(dayCount) 日，总量 \(total)，日均 \(dailyAverage)，单日峰值 \(peakPoint.tokens)，日期 \(dateLabel(peakPoint))"
            }
        }
    }

    let points: [Point]
    let hasSourceData: Bool
    let calendar: Calendar

    init(
        buckets: [AccountTokenUsageDailyBucket]?,
        referenceDate: Date = Date(),
        calendar: Calendar = Calendar(identifier: .gregorian)
    ) {
        self.calendar = calendar

        // Plain dates are local days. A UTC-midnight conversion used to move
        // a date-only bucket back one day west of Greenwich.
        let dayStyle = Date.ISO8601FormatStyle(timeZone: calendar.timeZone).year().month().day()
        let normalized = (buckets ?? []).compactMap { bucket -> (Date, Int64)? in
            guard let parsedDate = Self.parseDate(bucket.startDate, dayStyle: dayStyle) else { return nil }
            return (calendar.startOfDay(for: parsedDate), max(0, bucket.tokens))
        }
        hasSourceData = buckets?.isEmpty == true || !normalized.isEmpty
        let usageByDate = Dictionary(grouping: normalized, by: \.0)
            .mapValues { values in values.reduce(Int64(0)) { $0 + $1.1 } }

        let today = calendar.startOfDay(for: referenceDate)
        let yesterday = calendar.date(byAdding: .day, value: -1, to: today) ?? today
        let latestBucketDate = normalized.map(\.0).max()
        let endDate = max(yesterday, latestBucketDate ?? yesterday)
        let fallbackStart = calendar.date(byAdding: .day, value: -6, to: endDate) ?? endDate
        let startDate = min(normalized.map(\.0).min() ?? fallbackStart, fallbackStart)
        let dayCount = max(
            7,
            (calendar.dateComponents([.day], from: startDate, to: endDate).day ?? 6) + 1)

        points = (0 ..< dayCount).compactMap { offset in
            guard let date = calendar.date(byAdding: .day, value: offset, to: startDate) else {
                return nil
            }
            return Point(
                sourceDate: dayStyle.format(date),
                date: date,
                tokens: usageByDate[date] ?? 0)
        }
    }

    var recentPoints: [Point] { Array(points.suffix(7)) }
    private var recent: Statistics { Statistics(points: recentPoints, hasSourceData: hasSourceData) }
    var total: Int64? { recent.total }
    var dailyAverage: Int64? { recent.dailyAverage }
    var peakPoint: Point? { recent.peakPoint }
    var rangeLabel: String { recent.rangeLabel }
    var canDrawChart: Bool { points.count >= 7 }

    func accessibilityDescription(language: AppLanguage) -> String {
        recent.accessibilityDescription(language: language)
    }

    private static func parseDate(_ value: String, dayStyle: Date.ISO8601FormatStyle) -> Date? {
        if value.count > 10 {
            if let date = try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(value) {
                return date
            }
            if let date = try? Date.ISO8601FormatStyle().parse(value) {
                return date
            }
        }
        return try? dayStyle.parse(String(value.prefix(10)))
    }
}

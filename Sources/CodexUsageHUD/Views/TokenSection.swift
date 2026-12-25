import Charts
import SwiftUI

struct TokenSection: View {
    let trend: TokenUsageTrend
    let summary: AccountTokenUsageSummary?
    let language: AppLanguage
    @Binding var selectedRange: TokenChartRange?
    @Binding var isInteracting: Bool
    @Binding var customViewport: TokenChartViewport?
    @Environment(\.colorScheme) private var colorScheme
    @HUDState private var isDragging = false
    @HUDState private var dragViewport: TokenChartViewport?

    // Both the highlighted button and the curve use the parent's selection.
    // No independent 7-day default can override it on reopen or refresh.
    private var range: TokenChartRange? {
        if dragViewport != nil { return nil }
        return selectedRange ?? (customViewport == nil ? .sevenDays : nil)
    }

    private var viewport: TokenChartViewport {
        TokenChartViewport(trend: trend, selectedRange: range, previous: dragViewport ?? customViewport)
    }

    private var rangeTitle: String {
        if range == nil { return language == .chinese ? "自选范围" : "Custom range" }
        return language == .chinese ? "时间范围" : "Date range"
    }

    var body: some View {
        let current = viewport
        let window = TokenChartRenderWindow(
            points: trend.points, leadingDate: current.leadingDate,
            trailingDate: current.trailingDate, hasSourceData: trend.hasSourceData)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 3) {
                Text(rangeTitle)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color.primary.opacity(0.74))
                    .lineLimit(1)
                Spacer(minLength: 4)
                ForEach(TokenChartRange.displayOrder) { option in
                    TokenRangeButton(range: option, language: language, isSelected: range == option) {
                        selectedRange = option
                        customViewport = nil
                        dragViewport = nil
                    }
                    .disabled(!trend.hasSourceData)
                }
            }
            .frame(height: 24)

            metrics(for: window.statistics)
                .frame(height: 42)

            if trend.hasSourceData {
                TokenTrendChart(
                    viewport: current, window: window,
                    accent: ActivityVisualTheme.thinking.ringColors(light: colorScheme == .light),
                    language: language,
                    isInteracting: $isInteracting,
                    isDragging: Binding(
                        get: { isDragging },
                        set: { active in
                            isDragging = active
                            if !active { commitDrag() }
                        }),
                    onPan: { amount, width in
                        adjust { $0.pan(by: amount, plotWidth: width) }
                    },
                    onZoom: { scale, anchor in
                        adjust { $0.zoom(scale: scale, anchorFraction: anchor) }
                    })
                    .frame(height: 114)
            } else {
                Text(L10n.text(.tokenUnavailable, language: language))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color.primary.opacity(0.74))
                    .frame(maxWidth: .infinity, minHeight: 114)
            }
        }
        .frame(height: 196)
        .onDisappear { commitDrag() }
    }

    private func metrics(for stats: TokenUsageTrend.Statistics) -> some View {
        HStack(spacing: 0) {
            TokenKPI(title: stats.totalLabel(language: language), tokens: stats.total)
            TokenKPI(title: L10n.text(.dailyAverage, language: language), tokens: stats.dailyAverage)
            TokenKPI(
                title: language == .chinese ? "单日峰值" : "Daily peak",
                tokens: stats.peakPoint?.tokens,
                detail: stats.peakPoint.map { stats.dateLabel($0) })
            Divider().padding(.vertical, 7)
            TokenKPI(
                title: language == .chinese ? "历史累计" : "Lifetime",
                tokens: summary?.lifetimeTokens)
        }
        .background(.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    private func adjust(_ change: (inout TokenChartViewport) -> Void) {
        // Read the latest state, even for several native events within one frame.
        let original = viewport
        var next = original
        change(&next)
        guard next != original else { return }
        withTransaction(Transaction(animation: nil)) {
            // Keep high-frequency changes inside the chart. The enclosing
            // NSHostingView only needs the final viewport after a gesture.
            if isDragging {
                dragViewport = next
            } else {
                customViewport = next
                selectedRange = nil
            }
        }
    }

    private func commitDrag() {
        guard let dragViewport else { return }
        customViewport = dragViewport
        selectedRange = nil
        self.dragViewport = nil
    }
}

private struct TokenKPI: View {
    let title: String
    let tokens: Int64?
    var detail: String?

    private var exact: String {
        [tokens?.formatted() ?? "—", detail].compactMap { $0 }.joined(separator: " · ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(Color.primary.opacity(0.74))
            Text(HUDFormatters.tokenCount(tokens))
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .minimumScaleFactor(0.8)
        }
        .lineLimit(1)
        .padding(.horizontal, 7)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .help("\(title) · \(exact)")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(exact)
    }
}

private struct TokenRangeButton: View {
    let range: TokenChartRange
    let language: AppLanguage
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(range.label(language: language))
                .font(.system(size: 10.5, weight: .semibold))
                .monospacedDigit()
                .frame(width: 35, height: 24)
                .foregroundStyle(Color.primary.opacity(isSelected ? 1 : 0.74))
                .background(.primary.opacity(isSelected ? 0.13 : 0.035), in: Capsule())
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(range.accessibilityLabel(language: language))
        .accessibilityLabel(range.accessibilityLabel(language: language))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct TokenTrendChart: View {
    let viewport: TokenChartViewport
    let window: TokenChartRenderWindow
    let accent: IndicatorGradient
    let language: AppLanguage
    @Binding var isInteracting: Bool
    @Binding var isDragging: Bool
    let onPan: (CGFloat, CGFloat) -> Void
    let onZoom: (Double, Double) -> Void

    @HUDState private var selectedDate: Date?
    @HUDState private var hasFocus = false
    @HUDState private var isReading = false

    private var selectedPoint: TokenUsageTrend.Point? {
        guard !isDragging, let selectedDate,
              let point = window.nearestPoint(to: selectedDate),
              point.date == selectedDate else { return nil }
        return point
    }

    private var hint: String {
        language == .chinese
            ? "拖动平移 · 双指缩放 · 左右键逐日查看"
            : "Drag to pan · Pinch to zoom · ← → by day"
    }

    private var dayReading: String {
        guard let point = selectedPoint else { return "" }
        return "\(window.statistics.dateLabel(point)) · \(point.tokens.formatted()) tokens"
    }

    var body: some View {
        VStack(spacing: 4) {
            HStack(spacing: 6) {
                if selectedPoint != nil {
                    Text(dayReading).fontWeight(.semibold)
                    Spacer(minLength: 0)
                    Text(language == .chinese ? "← → 逐日" : "← → by day")
                        .foregroundStyle(Color.primary.opacity(0.74))
                } else if isDragging {
                    Text(window.statistics.rangeLabel).fontWeight(.semibold)
                    Spacer(minLength: 0)
                    Text(window.statistics.totalLabel(language: language))
                        .foregroundStyle(Color.primary.opacity(0.74))
                } else {
                    Text(hint).foregroundStyle(Color.primary.opacity(0.74))
                }
            }
            .frame(maxWidth: .infinity, minHeight: 18, maxHeight: 18, alignment: .leading)
            .lineLimit(1)

            TokenPlot(window: window, domain: viewport.plotDomain, accent: accent)
                .equatable()
                .overlay {
                    if let point = selectedPoint { cursor(at: point) }
                }
                .overlay {
                    TokenChartInputBridge(
                        onPan: { amount, width in
                            clearReading()
                            onPan(amount, width)
                        },
                        onZoom: { scale, anchor in
                            clearReading()
                            onZoom(scale, anchor)
                        },
                        onHover: hover,
                        onDraggingChanged: { active in
                            isDragging = active
                            if active { clearReading() }
                            if isInteracting != active { isInteracting = active }
                        },
                        onStep: step,
                        onFocusChanged: { focused in
                            hasFocus = focused
                            if !focused && isReading { clearReading() }
                        })
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .padding(5)
                .frame(height: 74)
                .overlay {
                    if hasFocus {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(.tint.opacity(0.72), lineWidth: 1.5)
                            .allowsHitTesting(false)
                    }
                }

            axisLabels.frame(height: 14)
        }
        .font(.system(size: 10.5, weight: .medium))
        .monospacedDigit()
        .onChange(of: viewport) { _, _ in clearReading() }
        .onDisappear {
            if isDragging { isDragging = false }
            if isInteracting { isInteracting = false }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(window.statistics.accessibilityDescription(language: language))
        .accessibilityValue(dayReading)
        .accessibilityHint(language == .chinese ? "调整以逐日查看用量" : "Adjust to inspect each day")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: step(1)
            case .decrement: step(-1)
            @unknown default: break
            }
        }
    }

    private var axisLabels: some View {
        let stats = window.statistics
        return HStack(spacing: 0) {
            if let first = stats.first {
                Text(stats.dateLabel(first))
                    .frame(maxWidth: .infinity, alignment: stats.dayCount == 1 ? .center : .leading)
            }
            if stats.dayCount > 2, let middle = window.nearestPoint(to: viewport.middleDate) {
                Text(stats.dateLabel(middle)).frame(maxWidth: .infinity)
            }
            if stats.dayCount > 1, let last = stats.last {
                Text(stats.dateLabel(last)).frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .lineLimit(1)
        .foregroundStyle(Color.primary.opacity(0.74))
        .padding(.horizontal, 5)
    }

    private func cursor(at point: TokenUsageTrend.Point) -> some View {
        let domain = viewport.plotDomain
        let x = point.date.timeIntervalSince(domain.lowerBound) / domain.upperBound.timeIntervalSince(domain.lowerBound)
        let y = (window.yDomain.upperBound - Double(point.tokens)) / (window.yDomain.upperBound - window.yDomain.lowerBound)
        return GeometryReader { geometry in
            let width = geometry.size.width, height = geometry.size.height
            Rectangle()
                .fill(.primary.opacity(0.28))
                .frame(width: 1, height: height)
                .position(x: x * width, y: height / 2)
            Circle()
                .fill(accent.linear)
                .overlay(Circle().strokeBorder(.primary, lineWidth: 1.5))
                .frame(width: 8, height: 8)
                .position(x: x * width, y: y * height)
        }
        .allowsHitTesting(false)
    }

    private func hover(_ fraction: Double?) {
        guard !isDragging else { return }
        if isReading { clearReading() }
        let date = fraction.flatMap {
            window.nearestPoint(to: viewport.leadingDate.addingTimeInterval(viewport.domainLength * $0))?.date
        }
        if selectedDate != date { selectedDate = date }
    }

    private func step(_ offset: Int) {
        guard !isDragging, let point = window.step(from: selectedDate, by: offset) else { return }
        isReading = true
        if hasFocus && !isInteracting { isInteracting = true }
        selectedDate = point.date
    }

    private func clearReading() {
        if selectedDate != nil { selectedDate = nil }
        if isReading {
            isReading = false
            if !isDragging && isInteracting { isInteracting = false }
        }
    }
}

/// The cursor and readout are separate from the expensive Swift Charts marks.
/// Hovering and keyboard navigation do not rebuild the curve or area.
private struct TokenPlot: View, Equatable {
    let window: TokenChartRenderWindow
    let domain: ClosedRange<Date>
    let accent: IndicatorGradient

    var body: some View {
        let area = LinearGradient(
            colors: [Color(cgColor: accent.head).opacity(0.20), Color(cgColor: accent.trail).opacity(0.02)],
            startPoint: .top, endPoint: .bottom)
        Chart {
            ForEach(window.points) { point in
                if window.points.count == 1 {
                    PointMark(x: .value("Date", point.date), y: .value("Tokens", Double(point.tokens)))
                        .foregroundStyle(accent.linear)
                        .symbolSize(28)
                } else {
                    AreaMark(x: .value("Date", point.date), y: .value("Tokens", Double(point.tokens)))
                        .interpolationMethod(.monotone)
                        .foregroundStyle(area)
                    LineMark(x: .value("Date", point.date), y: .value("Tokens", Double(point.tokens)))
                        .interpolationMethod(.monotone)
                        .foregroundStyle(accent.linear)
                        .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                }
            }
        }
        .chartLegend(.hidden)
        .chartYAxis(.hidden)
        .chartXAxis(.hidden)
        .chartXScale(domain: domain, range: .plotDimension(startPadding: 0, endPadding: 0))
        .chartYScale(domain: window.yDomain, range: .plotDimension(startPadding: 0, endPadding: 0))
        .transaction { $0.animation = nil }
    }
}

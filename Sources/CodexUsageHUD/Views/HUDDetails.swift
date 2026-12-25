import AppKit
import SwiftUI

struct HUDDetails: View {
    @ObservedObject var viewModel: UsageViewModel
    let model: HUDDetailModel
    let edge: HUDSnapEdge
    @Binding var pinned: Bool
    @Binding var showTokens: Bool
    @Binding var showAccount: Bool
    @Binding var selectedRange: TokenChartRange?
    @Binding var customViewport: TokenChartViewport?
    @Binding var chartActive: Bool
    let settings: () -> Void
    let collapse: () -> Void
    @HUDState private var desktop: CodexDesktop?
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var cn: Bool { model.language == .chinese }
    private var light: Bool { scheme == .light }
    private var snapshot: UsageSnapshot? { viewModel.snapshot }
    private var muted: Color { .primary.opacity(0.71) }
    private var failed: Bool { viewModel.lastError != nil }
    private var synced: String {
        guard let date = snapshot?.sourceUpdatedAt else {
            if viewModel.isRefreshing { return cn ? "正在同步…" : "Syncing…" }
            return cn ? "等待同步" : "Awaiting sync"
        }
        let timestamp = Calendar.current.isDateInToday(date)
            ? HUDFormatters.railTime.string(from: date) : HUDFormatters.fullResetText(date)
        return cn ? "上次同步 \(timestamp)" : "Synced \(timestamp)"
    }

    var body: some View {
        VStack(spacing: 0) {
            header.padding(.top, 8).padding(.bottom, 8)
            if model.size.height < model.naturalHeight {
                ScrollView { content }.scrollIndicators(.hidden)
            } else {
                content
            }
        }
        .padding(.horizontal, 14)
        .frame(width: 360, height: model.size.height, alignment: .top)
        .font(.system(size: 12))
        .foregroundStyle(RailAppearance.ink(light: light))
        .onAppear { desktop = CodexDesktop.installed() }
    }

    private var content: some View {
        VStack(spacing: 0) {
            if model.showsTasks { tasks }
            if model.rail.stale { staleWarning }
            VStack(spacing: 0) {
                ForEach(model.quotas) { item in
                    quota(item, last: item.id == model.rail.items.last?.id)
                }
            }
            .padding(.top, 5)
            if model.hasTokenHistory {
                disclosure(title: text(.tokenUsage), value: tokenSummary, open: model.tokensOpen,
                           cached: snapshot?.tokenIsCached == true || failed) {
                    chartActive = false
                    showTokens.toggle()
                }
                if model.tokensOpen {
                    TokenSection(trend: viewModel.codexTokenTrend, summary: snapshot?.tokenUsage?.summary,
                                 language: model.language, selectedRange: $selectedRange, isInteracting: $chartActive,
                                 customViewport: $customViewport)
                        .frame(height: 196).padding(.bottom, 8)
                        .onDisappear { chartActive = false }
                }
            }
            if let email = model.accountEmail {
                disclosure(title: cn ? "账户" : "Account", value: model.rail.stale ? "" : synced,
                           open: model.accountOpen, cached: snapshot?.accountIsCached == true || failed) {
                    showAccount.toggle()
                }
                if model.accountOpen {
                    HStack {
                        Text(cn ? "邮箱" : "Email").foregroundStyle(muted)
                        Spacer()
                        Text(verbatim: email).truncationMode(.middle).textSelection(.enabled)
                    }
                    .lineLimit(1).font(.system(size: 11))
                    .frame(height: HUDDetailModel.emailHeight, alignment: .top)
                }
            } else if !model.rail.stale {
                Text(synced).font(.system(size: 11)).monospacedDigit().foregroundStyle(muted)
                    .frame(maxWidth: .infinity, minHeight: HUDDetailModel.syncHeight, alignment: .trailing)
                    .overlay(alignment: .top) { Rectangle().fill(Color.primary.opacity(0.12)).frame(height: 0.5) }
            }
        }
        .padding(.bottom, 8)
    }

    private var header: some View {
        HStack(spacing: 1) {
            HStack(spacing: 6) {
                ProviderMark(provider: .codex).fill(style: FillStyle(eoFill: true)).frame(width: 18, height: 18)
                Text("Codex").font(.system(size: 14, weight: .semibold))
                if let plan = snapshot?.planLabel, !plan.isEmpty, plan.lowercased() != "unknown" {
                    Text(plan.replacingOccurrences(of: "_", with: " ").capitalized)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(muted).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
            .contentShape(Rectangle())
            .overlay(HUDDragHandle())
            .help(cn ? "拖动到屏幕任一边缘" : "Drag to any screen edge")
            .accessibilityElement(children: .combine)
            if viewModel.isRefreshing && !reduceMotion && viewModel.permitsActiveWork {
                ProgressView().controlSize(.small).frame(width: 30, height: 30)
                    .accessibilityLabel(cn ? "正在刷新" : "Refreshing")
            } else {
                iconButton("arrow.clockwise", text(.refreshNow), action: viewModel.refreshNow)
                    .disabled(viewModel.isRefreshing)
            }
            iconButton(pinned ? "pin.fill" : "pin",
                       pinned ? (cn ? "取消固定" : "Unpin") : (cn ? "固定详情" : "Keep details open")) {
                pinned.toggle()
            }
            .foregroundStyle(pinned ? Color.accentColor : Color.primary)
            Menu {
                Button(cn ? "设置…" : "Settings…", systemImage: "gearshape", action: settings)
                    .keyboardShortcut(",", modifiers: .command)
                Divider()
                Button(text(.quit) + " Codex Usage HUD", action: { NSApp.terminate(nil) })
                    .keyboardShortcut("q", modifiers: .command)
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 14, weight: .bold))
                    .frame(width: 28, height: 28).contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .frame(width: 30, height: 30)
            .accessibilityLabel(cn ? "更多操作" : "More actions")
            .help(cn ? "更多操作" : "More actions")
            iconButton(edge.collapseSymbol, text(.collapse) + "  Esc", action: collapse)
        }
        .frame(height: 30)
    }

    private func iconButton(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 13, weight: .semibold))
                .frame(width: 30, height: 30).contentShape(Rectangle())
        }
        .buttonStyle(HUDButtonStyle())
        .accessibilityLabel(label)
        .help(label)
    }

    @ViewBuilder private var tasks: some View {
        if let desktop, model.rail.missingQuota != .signIn {
            let open = cn ? "打开 \(desktop.name)" : "Open \(desktop.name)"
            Button(action: desktop.open) { taskSummary(open: open) }
                .buttonStyle(HUDButtonStyle(radius: 11))
                .accessibilityLabel(viewModel.activitySummary.description(language: model.language))
                .accessibilityHint(open)
                .help(open)
        } else {
            taskSummary(open: nil).accessibilityElement(children: .combine)
        }
    }

    private func taskSummary(open: String?) -> some View {
        HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(model.statuses) { status in
                    HStack(spacing: 8) {
                        if let theme = ActivityVisualTheme(state: status.id) {
                            Image(systemName: status.symbol)
                                .foregroundStyle(theme.ringColors(light: light).linear)
                                .font(.system(size: 14, weight: .bold)).frame(width: 16)
                        } else {
                            Image(systemName: status.symbol).foregroundStyle(muted).frame(width: 16)
                        }
                        Text(status.label).fontWeight(.medium).lineLimit(1)
                    }
                    .frame(height: 22)
                }
            }
            Spacer(minLength: 2)
            if let open {
                Label(open, systemImage: "arrow.up.right")
                    .labelStyle(.titleAndIcon).font(.system(size: 11, weight: .medium)).foregroundStyle(muted)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 10).frame(height: model.taskHeight)
        .background(Color.primary.opacity(light ? 0.045 : 0.066), in: RoundedRectangle(cornerRadius: 11))
        .contentShape(Rectangle())
    }

    private var staleWarning: some View {
        let signIn = model.rail.missingQuota == .signIn
        let canOpen = signIn && desktop != nil
        let cached = model.rail.missingQuota == nil
        return Button {
            if canOpen { desktop?.open() } else { viewModel.refreshNow() }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: signIn ? "person.crop.circle" : "clock.badge.exclamationmark")
                    .foregroundStyle(UsageTint.low.gradient(light: light).linear)
                if signIn {
                    Text(cn ? "请登录 Codex" : "Sign in to Codex")
                } else if cached {
                    Text(cn ? "额度未更新" : "Cached quota")
                    Text(synced).foregroundStyle(muted)
                } else {
                    Text(cn ? "无法获取额度，请检查登录和网络" : "Quota unavailable. Check sign-in and network.")
                }
                Spacer(minLength: 1)
                if let desktop, canOpen {
                    Label(cn ? "打开 \(desktop.name)" : "Open \(desktop.name)", systemImage: "arrow.up.right")
                        .fontWeight(.semibold)
                } else {
                    Text(cn ? "重试" : "Retry").fontWeight(.semibold)
                }
            }
            .font(.system(size: 11, weight: .medium)).lineLimit(1)
            .padding(.horizontal, signIn ? 10 : 0)
            .frame(height: model.warningHeight)
            .background(Color.primary.opacity(signIn ? 0.06 : 0), in: RoundedRectangle(cornerRadius: 11))
            .contentShape(Rectangle())
        }
        .buttonStyle(HUDButtonStyle())
        .disabled(viewModel.isRefreshing && !canOpen)
    }

    private func quota(_ item: HUDRailModel.Item, last: Bool) -> some View {
        let fill = QuotaFill(remaining: item.window?.remainingPercent, light: light)
        let label = item.kind == .fiveHour ? (cn ? "5 小时额度" : "5-hour limit") : (cn ? "周额度" : "Weekly limit")
        let remaining = cn ? "剩余 \(item.percent)" : "\(item.percent) left"
        let date = item.window?.resetsAt
        let reset = date.map { cn ? "\(HUDFormatters.fullResetText($0)) 重置" : "Resets \(HUDFormatters.fullResetText($0))" } ?? "—"
        return VStack(spacing: 5) {
            HStack {
                Text(label).fontWeight(.semibold)
                Spacer()
                Text(item.window == nil ? "—" : remaining).fontWeight(.bold).monospacedDigit()
            }.frame(height: 16)
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(RailAppearance.track(light: light))
                    if fill.fraction > 0 {
                        Capsule().fill(fill.colors.linear).frame(width: max(2, proxy.size.width * fill.fraction))
                    }
                }
                .opacity(model.rail.stale ? 0.55 : 1)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.24), value: fill.fraction)
            }
            .frame(height: 6)
            .accessibilityHidden(true)
            HStack {
                Text(reset).foregroundStyle(RailAppearance.timestampInk(light: light)).monospacedDigit()
                Spacer(minLength: 2)
                if last, model.rail.resetCredits != nil { resetCount }
            }.font(.system(size: 11)).lineLimit(1).frame(height: 20)
        }
        .frame(height: 68)
    }

    private var resetCount: some View {
        let count = model.rail.creditText
        return HStack(spacing: 4) {
            Image(systemName: "arrow.counterclockwise")
            Text(cn ? "可重置 \(count) 次" : "Reset credits  \(count)").monospacedDigit()
            if model.rail.creditsCached { Text(cn ? "缓存" : "Cached").foregroundStyle(muted) }
        }
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(RailAppearance.labelInk(light: light))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(model.rail.creditDescription(language: model.language))
    }

    private var tokenSummary: String {
        guard !showTokens else { return "" }
        guard viewModel.codexTokenTrend.hasSourceData else { return cn ? "暂无记录" : "No data" }
        let trend = viewModel.codexTokenTrend
        let viewport = TokenChartViewport(trend: trend, selectedRange: selectedRange, previous: customViewport)
        let window = TokenChartRenderWindow(points: trend.points, leadingDate: viewport.leadingDate,
                                            trailingDate: viewport.trailingDate, hasSourceData: trend.hasSourceData)
        let range = selectedRange?.label(language: model.language) ?? window.statistics.rangeLabel
        return range + "  ·  " + HUDFormatters.tokenCount(window.statistics.total)
    }

    private func disclosure(title: String, value: String, open: Bool, cached: Bool,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(title).fontWeight(.medium)
                if cached {
                    Text(cn ? "缓存" : "Cached")
                        .font(.system(size: 10, weight: .medium)).foregroundStyle(muted)
                        .padding(.horizontal, 5).padding(.vertical, 2)
                        .background(Color.primary.opacity(0.07), in: Capsule())
                }
                Spacer(minLength: 2)
                Text(value).font(.system(size: 11)).monospacedDigit().foregroundStyle(muted)
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(muted).rotationEffect(.degrees(open ? 90 : 0))
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: open)
            }
            .lineLimit(1)
            .frame(height: 34).contentShape(Rectangle())
            .overlay(alignment: .top) { Rectangle().fill(Color.primary.opacity(0.12)).frame(height: 0.5) }
        }
        .buttonStyle(HUDButtonStyle())
        .accessibilityValue(open ? text(.expanded) : text(.collapsed))
    }

    private func text(_ key: L10n.Key) -> String { L10n.text(key, language: model.language) }
}

private struct HUDButtonStyle: ButtonStyle {
    var radius: CGFloat = 7
    @HUDState private var hovering = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(Color.primary.opacity(configuration.isPressed ? 0.13 : (hovering ? 0.068 : 0)),
                        in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .onHover { hovering = $0 }
    }
}

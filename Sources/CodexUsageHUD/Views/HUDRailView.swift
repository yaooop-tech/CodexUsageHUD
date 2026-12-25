import SwiftUI

/// A task can change state without moving the quota or either timestamp.
struct HUDRailView: View, Equatable {
    let model: HUDRailModel
    let horizontal: Bool
    let activity: AgentActivitySummary
    let language: AppLanguage
    let light: Bool
    let permitsActiveWork: Bool
    let lowPower: Bool
    let reducesMotion: Bool
    let onExpand: () -> Void

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.model == rhs.model && lhs.horizontal == rhs.horizontal
            && lhs.activity == rhs.activity && lhs.language == rhs.language
            && lhs.light == rhs.light && lhs.permitsActiveWork == rhs.permitsActiveWork
            && lhs.lowPower == rhs.lowPower && lhs.reducesMotion == rhs.reducesMotion
    }

    private var ink: Color { RailAppearance.ink(light: light) }
    private typealias Horizontal = HUDRailModel.Horizontal

    // Switch axes without replacing the live activity ring or rotating the text.
    private var stack: AnyLayout {
        horizontal ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
    }

    private var description: String {
        let summaries = activity.activeProviderSummaries.map {
            "\($0.provider.displayName)  ·  \($0.description(language: language))"
        }
        let status = summaries.isEmpty ? [activity.description(language: language)] : summaries
        return ([model.provider.displayName, model.description(language: language, includeCredits: false)] + status).joined(separator: "\n")
    }

    var body: some View {
        let size = horizontal ? model.horizontalContentSize : model.contentSize
        Group {
            if let missing = model.missingQuota, let first = model.items.first {
                stack {
                    indicator(item: first, status: activity)
                    Text(missing.label(language: language))
                        .padding(horizontal ? .leading : .top, 10)
                }
                .frame(width: size.width, height: size.height)
                .modifier(ExpansionTarget(description: description, language: language, action: onExpand))
            } else {
                readouts(size: size)
            }
        }
        .font(RailAppearance.font)
        .foregroundStyle(ink)
        .multilineTextAlignment(.center)
        .frame(width: size.width, height: size.height)
        .accessibilityElement(children: .contain)
    }

    private func readouts(size: CGSize) -> some View {
        stack {
            stack {
                ForEach(model.items) { item in
                    if item.id != model.items.first?.id {
                        Capsule()
                            .fill(ink.opacity(0.16))
                            .frame(width: horizontal ? 1 : 20, height: horizontal ? 20 : 1)
                            .frame(width: horizontal ? Horizontal.separator : nil, height: horizontal ? nil : 23)
                    }
                    readout(item)
                }
            }
            .padding(.leading, horizontal ? Horizontal.margin : 0)
            .padding(.top, horizontal ? 0 : 23.5)
            .frame(width: horizontal ? nil : size.width, height: horizontal ? size.height : nil)
            .modifier(ExpansionTarget(description: description, language: language, action: onExpand))

            RailResetCount(model: model, horizontal: horizontal, language: language, light: light)
                .frame(width: horizontal ? Horizontal.credits : 48, alignment: horizontal ? .trailing : .center)
                .padding(.trailing, horizontal ? Horizontal.margin : 0)
                .padding(.bottom, horizontal ? 0 : 23.5)
        }
    }

    private struct ExpansionTarget: ViewModifier {
        let description: String
        let language: AppLanguage
        let action: () -> Void

        func body(content: Content) -> some View {
            content
                .overlay(HUDDragHandle(onClick: action))
                .help(description)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(description)
                .accessibilityAddTraits(.isButton)
                .accessibilityHint(L10n.text(.expand, language: language))
                .accessibilityAction { action() }
        }
    }

    private func indicator(item: HUDRailModel.Item, status: AgentActivitySummary) -> some View {
        ActivityProviderIcon(
            provider: model.provider, theme: ActivityVisualTheme(state: status.primaryState),
            hasRunningTask: status.thinkingCount > 0, size: HUDRailModel.ringDiameter,
            permitsActiveWork: permitsActiveWork, lowPower: lowPower, reducesMotion: reducesMotion,
            quota: item, unreadCount: status.unreadCompletionCount, stale: model.stale)
    }

    private func readout(_ item: HUDRailModel.Item) -> some View {
        let status = model.activity(for: item, summary: activity)
        let parts = HUDFormatters.railResetParts(item.window?.resetsAt)
        return stack {
            VStack(spacing: 2) {
                Text(item.title(language: language))
                    .foregroundStyle(RailAppearance.labelInk(light: light))
                    .frame(height: 13)
                RailPercentage(remaining: item.window?.remainingPercent)
                    .frame(height: 13)
                    .overlay(alignment: .bottom) {
                        if model.stale && status.primaryState != .idle {
                            HStack(spacing: 2) {
                                ForEach(0..<4, id: \.self) { _ in Circle().frame(width: 1.5, height: 1.5) }
                            }
                            .opacity(0.65).offset(y: 2)
                        }
                    }
            }
            .frame(width: horizontal ? Horizontal.label : nil)
            indicator(item: item, status: status)
                .padding(horizontal ? .horizontal : .vertical, horizontal ? Horizontal.gap : 9)
            VStack(spacing: 2) {
                if item.kind != .fiveHour {
                    Text(parts.date).frame(height: 13)
                }
                Text(parts.time).frame(height: 13)
            }
            .foregroundStyle(RailAppearance.timestampInk(light: light))
            .monospacedDigit()
            .frame(width: horizontal ? Horizontal.timestamp : nil)
        }
        .lineLimit(1)
        .fixedSize()
    }
}

struct RailCreditsLabel: View {
    let text: String
    let horizontal: Bool

    var body: some View {
        HStack(spacing: horizontal ? 2 : 3) {
            Image(systemName: "arrow.counterclockwise")
            Text(text).monospacedDigit()
        }
        .lineLimit(1)
        .padding(.horizontal, horizontal ? 3 : 5)
        .frame(height: 18)
    }
}

private struct RailResetCount: View {
    let model: HUDRailModel
    let horizontal: Bool
    let language: AppLanguage
    let light: Bool

    var body: some View {
        let label = model.creditDescription(language: language)
        RailCreditsLabel(text: model.visibleCredits, horizontal: horizontal)
            .foregroundStyle(RailAppearance.labelInk(light: light))
            .overlay(alignment: .bottom) {
                if model.creditsCached {
                    HStack(spacing: 2) {
                        ForEach(0..<4, id: \.self) { _ in Circle().frame(width: 1.5, height: 1.5) }
                    }
                    .opacity(0.65)
                }
            }
            .frame(width: horizontal ? 40 : 46, height: horizontal ? 40 : 27)
            // The count is passive. Dragging here still moves the entire HUD.
            .overlay(HUDDragHandle())
            .help(label)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
    }
}

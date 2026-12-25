import SwiftUI

struct ActivityProviderIcon: View {
    let provider: UsageProvider
    let theme: ActivityVisualTheme?
    let hasRunningTask: Bool
    let size: CGFloat
    let permitsActiveWork: Bool
    let lowPower: Bool
    let reducesMotion: Bool
    // Detail headers always show the service mark. The floating rail also
    // supplies a quota, so that the same circle can become a status indicator.
    var quota: HUDRailModel.Item?
    var unreadCount = 0
    var stale = false
    @Environment(\.colorScheme) private var colorScheme
    @HUDState private var visible = true

    private var isLight: Bool { colorScheme == .light }
    private var animatesChanges: Bool { visible && permitsActiveWork && !reducesMotion }
    private var presentation: RailActivityPresentation {
        .init(theme: quota == nil ? nil : theme, unread: quota == nil ? 0 : unreadCount)
    }
    private var isComplete: Bool { quota != nil && theme == .completion && !hasRunningTask }
    private var ink: Color { RailAppearance.ink(light: isLight) }
    private var contrastInk: Color { .black }

    var body: some View {
        ZStack {
            if let quota {
                QuotaRing(remaining: quota.window?.remainingPercent, size: size,
                          light: isLight, animates: animatesChanges && theme == nil, stale: stale)
                    .opacity(theme == nil ? 1 : 0)
                    .animation(animatesChanges ? .easeInOut(duration: 0.18) : nil, value: theme == nil)
            }
            ZStack {
                if let theme {
                    ActivityRing(
                        theme: theme,
                        isVisible: visible && permitsActiveWork,
                        isLowPowerModeEnabled: lowPower,
                        reducesMotion: reducesMotion,
                        hasRunningTask: hasRunningTask,
                        fillsCompletion: isComplete, light: isLight)
                }
            }
            .frame(width: size, height: size)
            .opacity(theme == nil ? 0 : 1)
            .animation(animatesChanges ? .easeInOut(duration: 0.18) : nil, value: theme == nil)
            center
        }
        .frame(width: size, height: size)
        .overlay(alignment: .bottomTrailing) {
            if let badge = presentation.badge {
                HStack(spacing: 1) {
                    Image(systemName: "checkmark").font(.system(size: 7, weight: .heavy))
                    Text(badge).font(RailAppearance.font.bold().monospacedDigit())
                }
                    .foregroundStyle(contrastInk)
                    .padding(.horizontal, 3)
                    .frame(minWidth: 17, minHeight: 13)
                    .fixedSize()
                    .background(ActivityVisualTheme.completion.ringColors(light: isLight).linear, in: Capsule())
                    .padding(1.25)
                    .background(Color(nsColor: HUDPanelConfiguration.fill(light: isLight)), in: Capsule())
                    .offset(x: 6, y: 6)
                    .transition(.scale(scale: 0.85, anchor: .bottomTrailing).combined(with: .opacity))
            }
        }
        .animation(animatesChanges ? .easeOut(duration: 0.16) : nil, value: presentation.badge)
        .background {
            WindowVisibilityReader(isVisible: $visible)
                .allowsHitTesting(false)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    @ViewBuilder private var center: some View {
        switch presentation.center {
        case .mark, .completed:
            let diameter = size * (quota != nil ? 0.52 : (theme == nil ? 0.74 : 0.60))
            let showsCount = presentation.centerCount != nil
            ProviderMark(provider: provider)
                .fill(ink, style: FillStyle(eoFill: true))
                .frame(width: diameter, height: diameter)
                .offset(y: presentation.badge == nil ? 0 : -1)
                .opacity(showsCount ? 0 : 1)
                .animation(animatesChanges ? .easeOut(duration: 0.15) : nil, value: showsCount)
            if quota != nil {
                // Persistent opacity layers survive AppKit hosting updates.
                ZStack {
                    if let count = presentation.centerCount {
                        Text(count)
                            .font(RailAppearance.font.bold().monospacedDigit())
                            .foregroundStyle(isComplete ? contrastInk : ink)
                            .lineLimit(1)
                            .contentTransition(.numericText())
                            .animation(animatesChanges ? .easeOut(duration: 0.16) : nil, value: count)
                            .animation(animatesChanges ? .easeInOut(duration: 0.15).delay(0.11) : nil, value: isComplete)
                    }
                }
                .frame(width: size, height: size)
                .opacity(showsCount ? 1 : 0)
                .scaleEffect(showsCount ? 1 : 0.84)
                .animation(animatesChanges ? .easeOut(duration: 0.23).delay(showsCount ? 0.14 : 0) : nil,
                           value: showsCount)
            }
        case .question, .error:
            Image(systemName: presentation.center == .question ? "questionmark" : "exclamationmark")
                .font(.system(size: size * 0.42, weight: .bold, design: .rounded))
                .foregroundStyle(ink)
                .offset(y: presentation.badge == nil ? 0 : -1)
        }
    }
}

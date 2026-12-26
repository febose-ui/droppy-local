import SwiftUI

extension IslandUsageView {
    // MARK: - Windows

    enum CountdownStyle {
        case prominent, compact
    }

    /// Worst window first; equal fractions keep the provider's own order.
    static func orderedWindows(_ windows: [CLIProxyLimitWindow]) -> [CLIProxyLimitWindow] {
        windows.enumerated()
            .sorted { lhs, rhs in
                if lhs.element.remainingFraction != rhs.element.remainingFraction {
                    return lhs.element.remainingFraction < rhs.element.remainingFraction
                }
                return lhs.offset < rhs.offset
            }
            .map(\.element)
    }

    @ViewBuilder
    func windowsBlock(_ account: CLIProxyAccountLimit, referenceDate: Date) -> some View {
        let ordered = Self.orderedWindows(account.windows)
        let worst = ordered.first
        let rest = Array(ordered.dropFirst())
        let labelNow = snapshotNow ?? Date()
        let needsClock = account.windows.contains { $0.resetAt != nil || $0.remainingSeconds != nil }

        if needsClock {
            TimelineView(.periodic(from: .now, by: 60)) { context in
                windowStack(
                    worst: worst,
                    rest: rest,
                    account: account,
                    referenceDate: referenceDate,
                    now: snapshotNow ?? context.date,
                    labelNow: labelNow
                )
            }
        } else {
            windowStack(
                worst: worst,
                rest: rest,
                account: account,
                referenceDate: referenceDate,
                now: labelNow,
                labelNow: labelNow
            )
        }
    }

    func windowStack(
        worst: CLIProxyLimitWindow?,
        rest: [CLIProxyLimitWindow],
        account: CLIProxyAccountLimit,
        referenceDate: Date,
        now: Date,
        labelNow: Date
    ) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            if let worst {
                worstWindowRow(
                    worst,
                    account: account,
                    referenceDate: referenceDate,
                    now: now,
                    labelNow: labelNow
                )
            }
            if !rest.isEmpty {
                if worst != nil {
                    NotchHairline()
                        .padding(.vertical, 1)
                }
                VStack(spacing: 4) {
                    ForEach(rest) { win in
                        compactWindowRow(
                            win,
                            account: account,
                            referenceDate: referenceDate,
                            now: now,
                            labelNow: labelNow
                        )
                    }
                }
            }
        }
    }

    func worstWindowRow(
        _ win: CLIProxyLimitWindow,
        account: CLIProxyAccountLimit,
        referenceDate: Date,
        now: Date,
        labelNow: Date
    ) -> some View {
        let level = Self.quotaLevel(win.remainingFraction)
        let barColor = quotaBarColor(remainingFraction: win.remainingFraction)
        let numberColor = quotaNumberColor(remainingFraction: win.remainingFraction)
        let title = shortWindowTitle(win.label)

        return HStack(alignment: .center, spacing: 9) {
            Text("\(win.remainingPercent)%")
                .font(DroppyUI.number(20, .semibold))
                .foregroundStyle(numberColor)
                .frame(minWidth: 46, alignment: .leading)
                .lineLimit(1)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(title)
                        .font(DroppyUI.bodyFont(.medium))
                        .foregroundStyle(level == .normal ? DroppyUI.textSecondary : numberColor.opacity(0.9))
                        .lineLimit(1)
                    Spacer(minLength: 2)
                    resetCountdown(win, referenceDate: referenceDate, now: now, style: .prominent)
                }
                CleanProgressBar(fraction: win.remainingFraction, tint: barColor, height: 5)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.24), value: win.remainingFraction)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(Self.quotaAccessibilityLabel(
            provider: account.provider,
            account: account.displayNameForDisplay,
            window: title,
            percent: win.remainingPercent,
            level: level,
            reset: Self.resetPhrase(for: win, now: labelNow, referenceDate: referenceDate)
        )))
    }

    func compactWindowRow(
        _ win: CLIProxyLimitWindow,
        account: CLIProxyAccountLimit,
        referenceDate: Date,
        now: Date,
        labelNow: Date
    ) -> some View {
        let level = Self.quotaLevel(win.remainingFraction)
        let barColor = quotaBarColor(remainingFraction: win.remainingFraction)
        let numberColor = quotaNumberColor(remainingFraction: win.remainingFraction)
        let title = shortWindowTitle(win.label)

        return HStack(spacing: 7) {
            Text(title)
                .font(DroppyUI.bodyFont(.medium))
                .foregroundStyle(level == .normal ? DroppyUI.textSecondary : numberColor.opacity(0.9))
                .lineLimit(1)
                .frame(minWidth: 52, alignment: .leading)

            CleanProgressBar(fraction: win.remainingFraction, tint: barColor, height: 3.5)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.24), value: win.remainingFraction)

            Text("\(win.remainingPercent)%")
                .font(DroppyUI.number(10.5, .medium))
                .foregroundStyle(numberColor)
                .fixedSize(horizontal: true, vertical: false)
                .frame(minWidth: 30 * DroppyUI.typeScale, alignment: .trailing)
                .lineLimit(1)

            resetCountdown(win, referenceDate: referenceDate, now: now, style: .compact)
                .frame(minWidth: 38, alignment: .trailing)
        }
        .frame(minHeight: 14 * DroppyUI.typeScale)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(Self.quotaAccessibilityLabel(
            provider: account.provider,
            account: account.displayNameForDisplay,
            window: title,
            percent: win.remainingPercent,
            level: level,
            reset: Self.resetPhrase(for: win, now: labelNow, referenceDate: referenceDate)
        )))
    }

    /// The countdown alone ticks, once a minute, from the local clock. The
    /// percentage and bars stay put until the next manual refresh, and the
    /// ticking text is hidden from accessibility so it is never announced.
    @ViewBuilder
    func resetCountdown(
        _ win: CLIProxyLimitWindow,
        referenceDate: Date,
        now: Date,
        style: CountdownStyle
    ) -> some View {
        switch Self.resetState(for: win, now: now, referenceDate: referenceDate) {
        case .none:
            EmptyView()
        case .resetting:
            Text(L10n.s("Resetting"))
                .font(DroppyUI.number(style == .prominent ? 10 : 9.5, .medium))
                .foregroundStyle(DroppyUI.amber)
                .lineLimit(1)
                .fixedSize()
                .accessibilityHidden(true)
        case .counting(let seconds):
            Text(style == .prominent
                 ? L10n.f("Resets in %@", Self.compactDuration(seconds))
                 : Self.compactDuration(seconds))
                .font(DroppyUI.number(style == .prominent ? 10 : 9.5, .regular))
                .foregroundStyle(DroppyUI.textTertiary)
                .lineLimit(1)
                .fixedSize()
                .accessibilityHidden(true)
        }
    }

    var loadingQuotaRow: some View {
        HStack(spacing: 6) {
            ProgressView().controlSize(.mini)
            Text(L10n.s("Loading quota…"))
                .font(DroppyUI.bodyFont())
                .foregroundStyle(DroppyUI.textTertiary)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.03), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    func emptyWindowsRow(for account: CLIProxyAccountLimit, cooling: Bool) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(L10n.s("No quota windows reported for this account."))
                .font(DroppyUI.bodyFont())
                .foregroundStyle(DroppyUI.textSecondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            if !cooling {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 8.5, weight: .semibold))
                        .accessibilityHidden(true)
                    Text(L10n.s("Refresh to update"))
                        .font(DroppyUI.captionFont(.medium))
                }
                .foregroundStyle(isCoolingDown(account.status) ? DroppyUI.amber.opacity(0.9) : DroppyUI.amber.opacity(0.78))
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.03), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    func quotaErrorRow(_ message: String, cooling: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .top, spacing: 5) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 9.5))
                    .foregroundStyle(DroppyUI.test)
                    .accessibilityHidden(true)
                Text(message)
                    .font(DroppyUI.bodyFont(.medium))
                    .foregroundStyle(DroppyUI.test.opacity(0.92))
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !cooling {
                Text(L10n.s("Refresh to update"))
                    .font(DroppyUI.captionFont(.medium))
                    .foregroundStyle(DroppyUI.textTertiary)
                    .padding(.leading, 14.5)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DroppyUI.test.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .help(message)
    }

    func statusNote(for account: CLIProxyAccountLimit) -> (text: String, tint: Color)? {
        switch account.status {
        case .coolingDown(let detail):
            return (
                trimmed(detail) ?? L10n.s("This account is cooling down before its quota resets."),
                DroppyUI.amber
            )
        case .unavailable(let detail):
            return (
                trimmed(detail) ?? L10n.s("CLIProxyAPI can’t use this account right now."),
                DroppyUI.test
            )
        case .disabled:
            return (L10n.s("This account is disabled in CLIProxyAPI."), DroppyUI.textSecondary)
        case .active:
            return nil
        }
    }

    func statusNoteRow(_ text: String, tint: Color) -> some View {
        HStack(alignment: .top, spacing: 5) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 9.5))
                .foregroundStyle(tint)
                .accessibilityHidden(true)
            Text(text)
                .font(DroppyUI.bodyFont())
                .foregroundStyle(tint.opacity(0.9))
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.opacity(0.07), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .help(text)
    }


}

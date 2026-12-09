import AppKit
import SwiftUI

extension SettingsUsagePane {
    var accountLimitsSection: some View {
        SSection(
            title: L10n.s("Account limits"),
            subtitle: cliProxy.hasKey
                ? L10n.s("Live quotas from your local CLIProxyAPI accounts.")
                : L10n.s("Connect CLIProxyAPI to see remaining quotas for all your accounts.")
        ) {
            if !cliProxy.hasKey {
                SCard {
                    SRow(title: L10n.s("Proxy address"), help: L10n.s("Default CLIProxyAPI address on this Mac.")) {
                        TextField(CLIProxySettings.defaultBaseURL, text: $urlDraft)
                            .textFieldStyle(.roundedBorder)
                            .accessibilityLabel(L10n.s("CLIProxyAPI proxy address"))
                            .frame(width: 220)
                    }
                    SRow(
                        title: L10n.s("Management key"),
                        subtitle: L10n.s("Stored only in this Mac’s Keychain (local.febose.droppy.cliproxy)."),
                        height: 54
                    ) {
                        HStack(spacing: 8) {
                            SecureField(L10n.s("Paste management key"), text: $managementKeyDraft)
                                .textFieldStyle(.roundedBorder)
                                .accessibilityLabel(L10n.s("CLIProxyAPI management key"))
                                .frame(width: 190)
                                .onSubmit { connectCLIProxy() }
                            Button(L10n.s("Connect")) { connectCLIProxy() }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                                .disabled(cliProxy.isLoading || managementKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                    }
                    if let error = cliProxy.errorMessage {
                        HStack(spacing: 6) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(DroppyUI.bodyFont())
                                .foregroundStyle(DroppyUI.caution)
                            Text(error)
                                .font(DroppyUI.bodyFont())
                                .foregroundStyle(SettingsMetrics.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, DroppyUI.Space.l)
                        .padding(.vertical, DroppyUI.Space.m)
                        .overlay(alignment: .top) { SRowSeparator() }
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    if let error = cliProxy.errorMessage {
                        SCard {
                            HStack(spacing: 8) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundStyle(DroppyUI.caution)
                                Text(error)
                                    .font(DroppyUI.emphasisFont())
                                    .foregroundStyle(SettingsMetrics.secondary)
                                Spacer()
                                Button(L10n.s("Disconnect")) {
                                    managementKeyDraft = ""
                                    cliProxy.disconnect()
                                }
                                .buttonStyle(.plain)
                                .font(DroppyUI.bodyFont(.medium))
                                .foregroundStyle(DroppyUI.danger)
                            }
                            .padding(.horizontal, DroppyUI.Space.l)
                            .padding(.vertical, DroppyUI.Space.m)
                        }
                    }

                    if let snap = cliProxy.snapshot {
                        if snap.accounts.isEmpty {
                            SCard {
                                emptyRow(L10n.s("Connected to CLIProxyAPI, but no accounts are configured there yet."))
                            }
                        } else {
                            SCard {
                                ForEach(snap.accounts) { account in
                                    accountRow(account, referenceDate: snap.fetchedAt)
                                }
                            }
                        }

                        HStack(spacing: 10) {
                            Text(L10n.f("Connected · %lld account(s)", snap.accounts.count))
                                .font(DroppyUI.bodyFont())
                                .foregroundStyle(SettingsMetrics.tertiary)
                            Spacer()
                            Button(L10n.s("Disconnect")) {
                                managementKeyDraft = ""
                                cliProxy.disconnect()
                            }
                            .buttonStyle(.plain)
                            .font(DroppyUI.bodyFont(.medium))
                            .foregroundStyle(SettingsMetrics.secondary)
                        }
                        .padding(.horizontal, DroppyUI.Space.m)
                    } else if cliProxy.isLoading {
                        SCard {
                            emptyRow(L10n.s("Reading account limits from CLIProxyAPI…"))
                        }
                    } else if cliProxy.errorMessage == nil {
                        SCard {
                            HStack {
                                Text(L10n.s("Key saved in Keychain. Tap Refresh to load account limits."))
                                    .font(DroppyUI.emphasisFont())
                                    .foregroundStyle(SettingsMetrics.secondary)
                                Spacer()
                                Button(L10n.s("Disconnect")) {
                                    managementKeyDraft = ""
                                    cliProxy.disconnect()
                                }
                                .buttonStyle(.plain)
                                .font(DroppyUI.bodyFont(.medium))
                                .foregroundStyle(SettingsMetrics.secondary)
                            }
                            .padding(.horizontal, DroppyUI.Space.l)
                            .padding(.vertical, DroppyUI.Space.ml)
                        }
                    }
                }
            }
        }
    }

    func accountRow(_ account: CLIProxyAccountLimit, referenceDate: Date) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Circle()
                    .fill(statusColor(for: account.status))
                    .frame(width: 7, height: 7)
                Text(account.provider)
                    .font(DroppyUI.bodyFont(.semibold))
                    .padding(.horizontal, 7)
                    .padding(.vertical, DroppyUI.Space.xxs)
                    .background(SettingsMetrics.chip, in: Capsule())
                    .foregroundStyle(Color.white)
                Text(account.displayName)
                    .font(DroppyUI.emphasisFont(.semibold))
                    .foregroundStyle(Color.white)
                    .lineLimit(1)
                if let plan = account.plan {
                    Text(plan)
                        .font(DroppyUI.bodyFont(.medium))
                        .foregroundStyle(SettingsMetrics.secondary)
                        .padding(.horizontal, DroppyUI.Space.s)
                        .padding(.vertical, DroppyUI.Space.xxs)
                        .background(SettingsMetrics.chip, in: Capsule())
                }
                Spacer()
                if let badge = statusLabel(for: account.status) {
                    Text(badge)
                        .font(DroppyUI.bodyFont(.medium))
                        .foregroundStyle(statusColor(for: account.status))
                }
            }

            if account.windows.isEmpty {
                HStack(spacing: 8) {
                    Text("—")
                        .font(DroppyUI.bodyFont(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(SettingsMetrics.tertiary)
                    Text(account.quotaUnavailableMessage)
                        .font(DroppyUI.bodyFont())
                        .foregroundStyle(SettingsMetrics.tertiary)
                }
            } else {
                ForEach(account.windows) { win in
                    quotaBarRow(win, now: referenceDate)
                }
            }
        }
        .padding(.horizontal, DroppyUI.Space.l)
        .padding(.vertical, DroppyUI.Space.ml)
        .overlay(alignment: .top) { SRowSeparator() }
    }

    func quotaBarRow(_ win: CLIProxyLimitWindow, now: Date) -> some View {
        let tint = quotaBarColor(remainingFraction: win.remainingFraction)
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(win.label)
                    .font(DroppyUI.bodyFont(.medium))
                    .foregroundStyle(SettingsMetrics.secondary)
                Spacer()
                if let countdown = win.resetCountdown(now: now) {
                    Text(L10n.f("Resets in %@", countdown))
                        .font(DroppyUI.bodyFont())
                        .monospacedDigit()
                        .foregroundStyle(SettingsMetrics.tertiary)
                }
                Text(L10n.f("%lld%% left", win.remainingPercent))
                    .font(DroppyUI.bodyFont(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(tint)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(SettingsMetrics.chip)
                    Capsule()
                        .fill(tint)
                        .frame(width: max(4, geo.size.width * win.remainingFraction))
                }
            }
            .frame(height: 6)
        }
    }
}

import SwiftUI

/// Recoverable encrypted-history failure shown wherever file clips are read.
/// It gives one direct retry and one route to the encryption controls; the
/// saved ciphertext is left untouched unless recovery succeeds.
struct ClipboardHistoryRecoveryState: View {
    let retry: () -> Void

    var body: some View {
        EmptyState(
            icon: "lock.trianglebadge.exclamationmark",
            title: L10n.s("Clips are locked"),
            subtitle: L10n.s("The saved history can't be decrypted with the Keychain key available now. Nothing was overwritten."),
            actionTitle: L10n.s("Retry"),
            action: retry,
            secondaryActionTitle: L10n.s("Open Clipboard Settings"),
            secondaryAction: {
                NotificationCenter.default.post(name: .droppyOpenSettings, object: SettingsRoute.clipboard)
            }
        )
    }
}

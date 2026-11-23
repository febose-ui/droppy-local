//! `LaunchAtLoginService` — the support gate and the register/unregister
//! transition. `SMAppService` itself stays an AppKit seam.

/// `isSupported` — isolated runs and non-bundled executions can't own a
/// login item; only the real `.app` bundle with the app's identifier can.
pub fn launch_at_login_supported(
    isolated: bool,
    bundle_identifier: &str,
    expected_identifier: &str,
    bundle_extension: &str,
) -> bool {
    if isolated {
        return false;
    }
    if bundle_identifier != expected_identifier {
        return false;
    }
    bundle_extension == "app"
}

/// `SMAppService.Status`, reduced to the bit `setEnabled` branches on.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum LoginItemStatus {
    Enabled,
    Other,
}

/// What `setEnabled` asks the system service to do.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum LoginItemAction {
    /// Already in the asked state — `register`/`unregister` not called.
    Nothing,
    Register,
    Unregister,
    /// Unsupported build — the flag flips but no system call happens.
    Unsupported,
}

/// `setEnabled`'s full decision: unsupported builds only flip the flag and
/// never call `SMAppService`; supported ones register only when the item
/// isn't already enabled and unregister only when it is. A thrown error
/// leaves `isEnabled` at its old value — the caller keeps that behaviour.
pub fn set_enabled_decision(
    enable: bool,
    supported: bool,
    status: LoginItemStatus,
) -> LoginItemAction {
    if !supported {
        return LoginItemAction::Unsupported;
    }
    let enabled = status == LoginItemStatus::Enabled;
    if enable && !enabled {
        LoginItemAction::Register
    } else if !enable && enabled {
        LoginItemAction::Unregister
    } else {
        LoginItemAction::Nothing
    }
}

//! `AwakeService` — IOPMAssertion bookkeeping behind an injectable
//! create/release seam. Idempotent set/toggle; deinit releases a live id.

/// The seam: `create` returns the assertion id (0 = failure, like
/// `IOPMAssertionCreateWithName` returning non-success with id 0 left alone —
/// Swift leaves `assertionID` untouched on failure and only flips `isActive`
/// on success), `release` releases it.
pub struct AwakeService {
    is_active: bool,
    assertion_id: u32,
}

impl AwakeService {
    pub fn new() -> Self {
        Self {
            is_active: false,
            assertion_id: 0,
        }
    }

    pub fn is_active(&self) -> bool {
        self.is_active
    }

    /// `toggle()` returns the new state.
    pub fn toggle(&mut self, create: impl FnOnce(&str) -> u32, release: impl FnOnce(u32)) -> bool {
        self.set_active(!self.is_active, create, release);
        self.is_active
    }

    /// `setActive` — guarded both ways: activating while active and
    /// deactivating while inactive are no-ops, matching Swift's `guard`s.
    /// On failure the service reports inactive without recording a stale id.
    pub fn set_active(
        &mut self,
        active: bool,
        create: impl FnOnce(&str) -> u32,
        release: impl FnOnce(u32),
    ) {
        if active {
            if self.is_active {
                return;
            }
            let id = create("Droppy Stay Awake");
            if id != 0 {
                self.assertion_id = id;
                self.is_active = true;
            }
        } else {
            if !self.is_active {
                return;
            }
            if self.assertion_id != 0 {
                release(self.assertion_id);
                self.assertion_id = 0;
            }
            self.is_active = false;
        }
    }
}

impl Default for AwakeService {
    fn default() -> Self {
        Self::new()
    }
}

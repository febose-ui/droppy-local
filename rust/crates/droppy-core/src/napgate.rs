//! `NapGate` — the set of reasons App Nap is held off. Begin when the first
//! holder appears, end when the last leaves; `hold` is idempotent per key.

use std::collections::HashSet;

pub struct NapGate<F>
where
    F: FnMut(bool),
{
    holders: HashSet<String>,
    held: bool,
    /// The activity seam: called `true` on begin, `false` on end.
    apply: F,
}

impl<F: FnMut(bool)> NapGate<F> {
    pub fn new(apply: F) -> Self {
        Self {
            holders: HashSet::new(),
            held: false,
            apply,
        }
    }

    pub fn is_held(&self) -> bool {
        self.held
    }

    /// `hold(key, needed)` — same ordering as Swift: mutate the set, then end
    /// an existing activity when it empties, or begin one when it fills.
    pub fn hold(&mut self, key: &str, needed: bool) {
        if needed {
            self.holders.insert(key.to_string());
        } else {
            self.holders.remove(key);
        }
        if self.holders.is_empty() && self.held {
            (self.apply)(false);
            self.held = false;
        } else if !self.holders.is_empty() && !self.held {
            (self.apply)(true);
            self.held = true;
        }
    }
}

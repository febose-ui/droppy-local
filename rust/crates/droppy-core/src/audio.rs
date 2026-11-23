//! `AudioOutput.symbol` — name-first, then transport, mapping to the SF
//! Symbol the row draws. Device enumeration/switching stays a CoreAudio seam.

pub const TRANSPORT_BUILT_IN: u32 = u32::from_be_bytes(*b"bltn");
pub const TRANSPORT_BLUETOOTH: u32 = u32::from_be_bytes(*b"blue");
pub const TRANSPORT_BLUETOOTH_LE: u32 = u32::from_be_bytes(*b"blea");
pub const TRANSPORT_AIRPLAY: u32 = u32::from_be_bytes(*b"airp");
pub const TRANSPORT_HDMI: u32 = u32::from_be_bytes(*b"hdmi");
pub const TRANSPORT_DISPLAY_PORT: u32 = u32::from_be_bytes(*b"disp");
pub const TRANSPORT_THUNDERBOLT: u32 = u32::from_be_bytes(*b"thun");

/// The glyph for a device: what it is by name first, then how it connects.
pub fn device_symbol(name: &str, transport: u32) -> &'static str {
    let lowered = name.to_lowercase();
    if lowered.contains("airpods max") {
        return "airpodsmax";
    }
    if lowered.contains("airpods pro") {
        return "airpodspro";
    }
    if lowered.contains("airpods") {
        return "airpods";
    }
    if lowered.contains("homepod") {
        return "homepod.fill";
    }
    if lowered.contains("headphone") {
        return "headphones";
    }
    match transport {
        TRANSPORT_BUILT_IN => {
            if lowered.contains("macbook") {
                "laptopcomputer"
            } else {
                "desktopcomputer"
            }
        }
        TRANSPORT_BLUETOOTH | TRANSPORT_BLUETOOTH_LE => "headphones",
        TRANSPORT_AIRPLAY => "airplayaudio",
        TRANSPORT_HDMI | TRANSPORT_DISPLAY_PORT | TRANSPORT_THUNDERBOLT => "display",
        _ => "hifispeaker.fill",
    }
}

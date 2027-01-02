//! Keys: physical keys to USB HID usages (what the board gets), characters to key positions (what scripts type) and
//! keys in the console pane to the bytes a VT100 sends. The layouts are those of os/netbsd/nano68k/files/hidkbd.h.

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Layout {
    Us,
    Jp,
}

impl std::str::FromStr for Layout {
    type Err = String;
    fn from_str(s: &str) -> Result<Layout, String> {
        match s {
            "us" => Ok(Layout::Us),
            "jp" => Ok(Layout::Jp),
            _ => Err(format!("layout is us or jp, not {s}")),
        }
    }
}

pub const ENTER: u8 = 0x28;
pub const LSHIFT: u8 = 0xe1;
pub const RCTRL: u8 = 0xe4;

/// Windows: the scan code of set 1, with E000 added for extended keys.
pub fn from_windows(scan: u32) -> Option<u8> {
    // From 01 on; 0 is no key of ours.
    const PLAIN: [u8; 0x58] = [
        0x29, 0x1e, 0x1f, 0x20, 0x21, 0x22, 0x23, 0x24, 0x25, 0x26, 0x27, 0x2d, 0x2e, 0x2a, 0x2b, // 01-0f
        0x14, 0x1a, 0x08, 0x15, 0x17, 0x1c, 0x18, 0x0c, 0x12, 0x13, 0x2f, 0x30, 0x28, 0xe0, 0x04, 0x16, // 10-1f
        0x07, 0x09, 0x0a, 0x0b, 0x0d, 0x0e, 0x0f, 0x33, 0x34, 0x35, 0xe1, 0x31, 0x1d, 0x1b, 0x06, 0x19, // 20-2f
        0x05, 0x11, 0x10, 0x36, 0x37, 0x38, 0xe5, 0x55, 0xe2, 0x2c, 0x39, 0x3a, 0x3b, 0x3c, 0x3d, 0x3e, // 30-3f
        0x3f, 0x40, 0x41, 0x42, 0x43, 0x48, 0x47, 0x5f, 0x60, 0x61, 0x56, 0x5c, 0x5d, 0x5e, 0x57, 0x59, // 40-4f
        0x5a, 0x5b, 0x62, 0x63, 0x46, 0x00, 0x64, 0x44, 0x45, // 50-58
    ];
    Some(match scan {
        0x70 => 0x88, // Katakana/Hiragana
        0x73 => 0x87, // Ro
        0x79 => 0x8a, // Henkan
        0x7b => 0x8b, // Muhenkan
        0x7d => 0x89, // Yen
        0x01..=0x58 => PLAIN[scan as usize - 1],
        0xe01c => 0x58,
        0xe01d => 0xe4,
        0xe035 => 0x54,
        0xe037 => 0x46,
        0xe038 => 0xe6,
        0xe045 => 0x53,
        0xe046 => 0x48,
        0xe047 => 0x4a,
        0xe048 => 0x52,
        0xe049 => 0x4b,
        0xe04b => 0x50,
        0xe04d => 0x4f,
        0xe04f => 0x4d,
        0xe050 => 0x51,
        0xe051 => 0x4e,
        0xe052 => 0x49,
        0xe053 => 0x4c,
        0xe05b => 0xe3,
        0xe05c => 0xe7,
        0xe05d => 0x65,
        _ => return None,
    })
    .filter(|&u| u != 0)
}

/// What a Windows keyboard hook reports, as a key. The Japanese layout's lock and mode keys (virtual keys F0 to F6:
/// Eisu, Kana, Hankaku/Zenkaku) are often pressed and never released, so they are tapped. Returns usage and "tap".
pub fn from_windows_hook(vk: u32, scan: u32, extended: bool) -> Option<(u8, bool)> {
    const VK_PAUSE: u32 = 0x13;
    const VK_NUMLOCK: u32 = 0x90;
    // Shifts and Controls that Windows makes up around other keys.
    if scan == 0x22a || scan == 0x21d || (extended && (scan == 0x2a || scan == 0x36) && vk != 0xa1) {
        return None;
    }
    if vk == VK_PAUSE {
        return Some((0x48, false));
    }
    if vk == VK_NUMLOCK {
        return Some((0x53, false));
    }
    // The right Shift may come marked as extended.
    let code = if extended && scan != 0x36 { 0xe000 | scan } else { scan };
    from_windows(code).map(|u| (u, (0xf0..=0xf6).contains(&vk)))
}

/// Linux: the key code of the kernel's input layer (X11's less 8).
pub fn from_evdev(code: u32) -> Option<u8> {
    // 1 to 83 are set 1 again, but for Num Lock, which Windows marks as extended.
    if code == 69 {
        return Some(0x53);
    }
    if (1..=83).contains(&code) {
        return from_windows(code);
    }
    Some(match code {
        85 => 0x35, // Zenkaku/Hankaku
        86 => 0x64,
        87 => 0x44,
        88 => 0x45,
        89 => 0x87, // Ro
        90 | 91 | 93 => 0x88,
        92 => 0x8a,
        94 => 0x8b,
        96 => 0x58,
        97 => 0xe4,
        98 => 0x54,
        99 => 0x46,
        100 => 0xe6,
        102 => 0x4a,
        103 => 0x52,
        104 => 0x4b,
        105 => 0x50,
        106 => 0x4f,
        107 => 0x4d,
        108 => 0x51,
        109 => 0x4e,
        110 => 0x49,
        111 => 0x4c,
        119 => 0x48,
        124 => 0x89, // Yen
        125 => 0xe3,
        126 => 0xe7,
        127 => 0x65,
        _ => return None,
    })
}

/// The printable keys, usages 1e to 38, plain and shifted (hidkbd.h's hid_printable).
const US: [&[u8; 27]; 2] = [b"1234567890\0\0\0\0 -=[]\\\\;'`,./", b"!@#$%^&*()\0\0\0\0 _+{}||:\"~<>?"];
const JP: [&[u8; 27]; 2] = [b"1234567890\0\0\0\0 -^@[]];:\0,./", b"!\"#$%&'()\0\0\0\0\0 =~`{}}+*\0<>?"];

/// The key and Shift that type a character, and whether Ctrl is needed.
pub fn position(layout: Layout, c: char) -> Option<(u8, bool, bool)> {
    match c {
        '\n' | '\r' => return Some((ENTER, false, false)),
        '\t' => return Some((0x2b, false, false)),
        '\x1b' => return Some((0x29, false, false)),
        '\x08' | '\x7f' => return Some((0x2a, false, false)),
        'a'..='z' => return Some((0x04 + (c as u8 - b'a'), false, false)),
        'A'..='Z' => return Some((0x04 + (c as u8 - b'A'), true, false)),
        '\x01'..='\x1a' => return Some((0x04 + (c as u8 - 1), false, true)),
        ' ' => return Some((0x2c, false, false)),
        _ => {}
    }
    let c = u8::try_from(c).ok().filter(|&c| c != 0)?;
    let table = match layout {
        Layout::Us => US,
        Layout::Jp => JP,
    };
    for (shift, row) in table.iter().enumerate() {
        if let Some(i) = row.iter().position(|&t| t == c) {
            return Some((0x1e + i as u8, shift == 1, false));
        }
    }
    match (layout, c) {
        (Layout::Jp, b'\\') => Some((0x87, false, false)),
        (Layout::Jp, b'_') => Some((0x87, true, false)),
        (Layout::Jp, b'|') => Some((0x89, true, false)),
        _ => None,
    }
}

const NAMES: &[(&str, u8)] = &[
    ("enter", 0x28), ("esc", 0x29), ("backspace", 0x2a), ("tab", 0x2b), ("space", 0x2c), ("capslock", 0x39),
    ("printscreen", 0x46), ("scrolllock", 0x47), ("pause", 0x48), ("insert", 0x49), ("home", 0x4a), ("pageup", 0x4b),
    ("delete", 0x4c), ("end", 0x4d), ("pagedown", 0x4e), ("right", 0x4f), ("left", 0x50), ("down", 0x51), ("up", 0x52),
    ("numlock", 0x53), ("kpslash", 0x54), ("kpstar", 0x55), ("kpminus", 0x56), ("kpplus", 0x57), ("kpenter", 0x58),
    ("kp1", 0x59), ("kp2", 0x5a), ("kp3", 0x5b), ("kp4", 0x5c), ("kp5", 0x5d), ("kp6", 0x5e), ("kp7", 0x5f),
    ("kp8", 0x60), ("kp9", 0x61), ("kp0", 0x62), ("kpdot", 0x63), ("iso", 0x64), ("menu", 0x65), ("ro", 0x87),
    ("kana", 0x88), ("yen", 0x89), ("henkan", 0x8a), ("muhenkan", 0x8b), ("hankaku", 0x35), ("grave", 0x35),
    ("ctrl", 0xe0), ("shift", 0xe1), ("alt", 0xe2), ("super", 0xe3), ("rctrl", 0xe4), ("rshift", 0xe5),
    ("ralt", 0xe6), ("rsuper", 0xe7),
];

/// A key in a script: a name, or the character the key types unshifted in the layout.
pub fn named(layout: Layout, name: &str) -> Option<u8> {
    let low = name.to_ascii_lowercase();
    if let Some(&(_, u)) = NAMES.iter().find(|(n, _)| *n == low) {
        return Some(u);
    }
    if let Some(n) = low.strip_prefix('f').and_then(|n| n.parse::<u8>().ok()) {
        return (1..=12).contains(&n).then(|| 0x39 + n);
    }
    let mut c = low.chars();
    match (c.next(), c.next()) {
        (Some(c), None) => position(layout, c).filter(|&(_, s, ctrl)| !s && !ctrl).map(|p| p.0),
        _ => None,
    }
}

/// A key in the console pane.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ConsoleKey<'a> {
    Enter,
    Backspace,
    Tab,
    Escape,
    Up,
    Down,
    Right,
    Left,
    Home,
    End,
    PageUp,
    PageDown,
    Insert,
    Delete,
    F(u8),
    Text(&'a str),
}

pub fn console_bytes(key: ConsoleKey, shift: bool, ctrl: bool, alt: bool, app_cursor: bool) -> Vec<u8> {
    use ConsoleKey as K;
    let arrow = |c: char| format!("\x1b{}{c}", if app_cursor { 'O' } else { '[' }).into_bytes();
    let mut out = match key {
        K::Enter => b"\r".to_vec(),
        // The tty's erase character, as the board's own keyboard types it.
        K::Backspace | K::Delete => vec![0x7f],
        K::Tab => b"\t".to_vec(),
        K::Escape => vec![0x1b],
        K::Up => arrow('A'),
        K::Down => arrow('B'),
        K::Right => arrow('C'),
        K::Left => arrow('D'),
        K::Home => arrow('H'),
        K::End => arrow('F'),
        K::Insert => b"\x1b[2~".to_vec(),
        K::PageUp => b"\x1b[5~".to_vec(),
        K::PageDown => b"\x1b[6~".to_vec(),
        K::F(n @ 1..=4) => vec![0x1b, b'O', b'O' + n],
        K::F(n @ 5..=12) => format!("\x1b[{}~", [15, 17, 18, 19, 20, 21, 23, 24][usize::from(n - 5)]).into_bytes(),
        K::F(_) => Vec::new(),
        K::Text(t) => {
            // Ctrl and Alt together is AltGr, which has already chosen the character.
            if ctrl && !alt {
                let mut c = t.chars();
                match (c.next(), c.next()) {
                    (Some(c @ ('@'..='~')), None) => vec![c as u8 & 0x1f],
                    (Some(' '), None) | (Some('2'), None) => vec![0],
                    (Some('?' | '/'), None) => vec![if shift { 0x7f } else { 0x1f }],
                    _ => t.as_bytes().to_vec(),
                }
            } else {
                t.as_bytes().to_vec()
            }
        }
    };
    if alt && !ctrl && !out.is_empty() {
        out.insert(0, 0x1b);
    }
    out
}

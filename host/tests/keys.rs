//! Contract: the physical keys reach the board as the HID usages os/netbsd/nano68k/files/hidkbd.h reads.
use nano68k_host::keys::*;
use std::collections::BTreeSet;

/// Every usage the US and the JIS keyboard need: the keys hidkbd.h gives a character or a keysym.
fn wanted(layout: Layout) -> BTreeSet<u8> {
    let mut w: BTreeSet<u8> = (0x04..=0x31).collect(); // letters, digits, Enter to backslash
    w.extend(0x33..=0x63); // to the keypad's dot
    w.extend(0xe0..=0xe7);
    w.insert(0x65);
    if layout == Layout::Jp {
        w.extend([0x87, 0x88, 0x89, 0x8a, 0x8b]);
    }
    w
}

#[test]
fn every_key_has_a_windows_scan_code_and_an_evdev_code() {
    let windows: BTreeSet<u8> = (0..0x100).chain(0xe000..0xe100).filter_map(from_windows).collect();
    let evdev: BTreeSet<u8> = (0..256).filter_map(from_evdev).collect();
    for layout in [Layout::Us, Layout::Jp] {
        for u in wanted(layout) {
            assert!(windows.contains(&u), "windows {u:02x}");
            assert!(evdev.contains(&u), "evdev {u:02x}");
        }
    }
}

#[test]
fn jis_keys_and_sides() {
    let cases: [(u32, u32, u8); 14] = [
        (0x73, 89, 0x87), (0x70, 93, 0x88), (0x7d, 124, 0x89), (0x79, 92, 0x8a), (0x7b, 94, 0x8b), (0x29, 85, 0x35),
        (0x2a, 42, 0xe1), (0x36, 54, 0xe5), (0x1d, 29, 0xe0), (0xe01d, 97, 0xe4), (0x38, 56, 0xe2), (0xe038, 100, 0xe6),
        (0xe05b, 125, 0xe3), (0xe05c, 126, 0xe7),
    ];
    for (w, e, u) in cases {
        assert_eq!((from_windows(w), from_evdev(e)), (Some(u), Some(u)), "{w:x}");
    }
    // Keys and the keypad's with the same scan code.
    assert_eq!((from_windows(0x48), from_windows(0xe048)), (Some(0x60), Some(0x52)));
    assert_eq!((from_windows(0x35), from_windows(0xe035)), (Some(0x38), Some(0x54)));
}

#[test]
fn the_hooks_oddities() {
    assert_eq!(from_windows_hook(0xa0, 0x2a, false), Some((0xe1, false)));
    // The right Shift, also when marked as extended.
    assert_eq!(from_windows_hook(0xa1, 0x36, true), Some((0xe5, false)));
    // Made-up Shift and Control.
    assert_eq!(from_windows_hook(0xa0, 0x2a, true), None);
    assert_eq!(from_windows_hook(0xa2, 0x21d, false), None);
    assert_eq!(from_windows_hook(0x13, 0x45, false), Some((0x48, false)));
    assert_eq!(from_windows_hook(0x90, 0x45, true), Some((0x53, false)));
    assert_eq!(from_windows_hook(0xa3, 0x1d, true), Some((0xe4, false)));
    // Japanese layout: Hankaku/Zenkaku, Eisu and Kana are tapped, as their release may never come.
    for (vk, scan, u) in [(0xf3, 0x29, 0x35), (0xf4, 0x29, 0x35), (0xf0, 0x3a, 0x39), (0xf2, 0x70, 0x88)] {
        assert_eq!(from_windows_hook(vk, scan, false), Some((u, true)));
    }
    assert_eq!(from_windows_hook(0xc0, 0x29, false), Some((0x35, false)));
}

#[test]
fn every_printable_character_has_a_key_in_both_layouts() {
    for layout in [Layout::Us, Layout::Jp] {
        for c in (0x20u8..0x7f).map(char::from) {
            assert!(position(layout, c).is_some(), "{layout:?} {c:?}");
        }
    }
    assert_eq!(position(Layout::Us, '@'), Some((0x1f, true, false)));
    assert_eq!(position(Layout::Jp, '@'), Some((0x2f, false, false)));
    assert_eq!(position(Layout::Jp, '_'), Some((0x87, true, false)));
    assert_eq!(position(Layout::Us, '\n'), Some((0x28, false, false)));
    assert_eq!(position(Layout::Us, 'é'), None);
    assert_eq!(named(Layout::Us, "F12"), Some(0x45));
    assert_eq!(named(Layout::Us, "RCtrl"), Some(0xe4));
    assert_eq!(named(Layout::Jp, "^"), Some(0x2e));
    assert_eq!(named(Layout::Us, "^"), None);
}

#[test]
fn console_keys_send_what_a_vt100_sends() {
    use ConsoleKey as K;
    let send = |k, ctrl, alt, app| console_bytes(k, false, ctrl, alt, app);
    assert_eq!(send(K::Enter, false, false, false), b"\r");
    assert_eq!(send(K::Backspace, false, false, false), [0x7f]);
    assert_eq!(send(K::Up, false, false, false), b"\x1b[A");
    assert_eq!(send(K::Left, false, false, true), b"\x1bOD");
    assert_eq!(send(K::F(1), false, false, false), b"\x1bOP");
    assert_eq!(send(K::Text("c"), true, false, false), [3]);
    assert_eq!(send(K::Text("["), true, false, false), [27]);
    assert_eq!(send(K::Text("p"), true, false, false), [0x10]);
    assert_eq!(send(K::Text(" "), true, false, false), [0]);
    assert_eq!(send(K::Text("x"), false, true, false), b"\x1bx");
    assert_eq!(send(K::Text("@"), true, true, false), b"@");
}

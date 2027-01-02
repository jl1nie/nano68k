//! Contract: the console pane's screen.
use nano68k_host::term::{Term, BOLD, REVERSE};

fn term(s: &str) -> Term {
    let mut t = Term::new(20, 5);
    t.feed(s.as_bytes());
    t
}

fn lines(t: &Term) -> Vec<String> {
    (0..5).map(|y| t.text(y)).collect()
}

#[test]
fn text_newlines_wrap_and_scrollback() {
    let t = term("a\r\nb\r\nc\r\nd\r\ne\r\nf\r\n012345678901234567890123");
    assert_eq!(lines(&t), ["d", "e", "f", "01234567890123456789", "0123"]);
    assert_eq!(t.history_len(), 3);
    assert_eq!(t.line(0)[0].c, 'a');
    assert_eq!(t.copy((0, 0), (0, 2)), "a\nb\nc");
}

#[test]
fn the_last_column_waits_before_wrapping() {
    let t = term("\x1b[1;20HX");
    assert_eq!(t.cursor(), (19, 0));
    let t = term("\x1b[1;20HX\r\nY");
    assert_eq!((t.text(1).as_str(), t.cursor()), ("Y", (1, 1)));
}

#[test]
fn addressing_and_erasing() {
    let full = "11111\r\n22222\r\n33333\r\n44444\r\n55555";
    let t = term(&format!("{full}\x1b[2;3H\x1b[K"));
    assert_eq!(lines(&t), ["11111", "22", "33333", "44444", "55555"]);
    let t = term(&format!("{full}\x1b[2;3H\x1b[J"));
    assert_eq!(lines(&t), ["11111", "22", "", "", ""]);
    let t = term(&format!("{full}\x1b[2;3H\x1b[1J\x1b[4;1H\x1b[2K"));
    assert_eq!(lines(&t), ["", "   22", "33333", "", "55555"]);
    let t = term(&format!("{full}\x1b[H\x1b[2J"));
    assert_eq!(lines(&t), ["", "", "", "", ""]);
    assert_eq!(t.cursor(), (0, 0));
    let t = term("\x1b[3;4Hx\x1b[Ay\x1b[2Bz\x1b[10Dw");
    assert_eq!(lines(&t), ["", "    y", "   x", "w    z", ""]);
}

#[test]
fn scroll_region_insert_and_delete_as_vi_uses_them() {
    let full = "1\r\n2\r\n3\r\n4\r\n5";
    // Line feed at the region's end scrolls the region only.
    let t = term(&format!("{full}\x1b[2;4r\x1b[4;1H\n"));
    assert_eq!(lines(&t), ["1", "3", "4", "", "5"]);
    assert_eq!(t.history_len(), 0);
    let t = term(&format!("{full}\x1b[2;4r\x1b[2;1H\x1bM"));
    assert_eq!(lines(&t), ["1", "", "2", "3", "5"]);
    let t = term(&format!("{full}\x1b[2;1H\x1b[L"));
    assert_eq!(lines(&t), ["1", "", "2", "3", "4"]);
    let t = term(&format!("{full}\x1b[2;1H\x1b[2M"));
    assert_eq!(lines(&t), ["1", "4", "5", "", ""]);
    let t = term("abcdef\x1b[1;2H\x1b[2@");
    assert_eq!(t.text(0), "a  bcdef");
    let t = term("abcdef\x1b[1;2H\x1b[2P");
    assert_eq!(t.text(0), "adef");
    let t = term("abc\x1b[1;2H\x1b[4hXY\x1b[4l");
    assert_eq!(t.text(0), "aXYbc");
}

#[test]
fn rendition_graphics_tabs_and_backspace() {
    let t = term("\x1b[1;7mA\x1b[mB\x1b(0lqk\x1b(B\tC\x08D");
    let l = t.line(0);
    assert_eq!((l[0].attr, l[1].attr), (BOLD | REVERSE, 0));
    assert_eq!(t.text(0), "AB┌─┐   D");
    let t = term("\x1b[31;44mA\x1b[38;5;200mB\x1b[0m");
    assert_eq!((t.line(0)[0].fg, t.line(0)[0].bg, t.line(0)[1].fg), (1, 4, 1));
}

#[test]
fn save_restore_other_screen_and_cursor_modes() {
    let t = term("ab\x1b7\x1b[5;5Hz\x1b8c");
    assert_eq!(t.text(0), "abc");
    let mut t = term("shell\x1b[?1049h\x1b[Hfull\x1b[?1h\x1b[?25l");
    assert_eq!((t.text(0).as_str(), t.app_cursor, t.cursor_visible), ("full", true, false));
    t.feed(b"\x1b[?1049l\x1b[?1l\x1b[?25h$");
    assert_eq!((t.text(0).as_str(), t.app_cursor, t.cursor_visible), ("shell$", false, true));
}

#[test]
fn reports_utf8_and_what_is_not_understood() {
    let mut t = term("\x1b[3;7H\x1b[6n\x1b[c");
    assert_eq!(t.reply, b"\x1b[3;7R\x1b[?1;2c");
    t.feed(b"\x1b[H\x1b]0;title\x07\x1b[>0q\x1b=\x10\x00");
    assert_eq!(t.text(0), "");
    t.feed("é─".as_bytes());
    t.feed(b"\xffA\xc3B");
    assert_eq!(t.text(0), "é─\u{fffd}A\u{fffd}B");
    // Sequences may come in pieces.
    t.feed(b"\x1b[2");
    t.feed(b"J");
    assert_eq!(t.text(0), "");
}

#[test]
fn nothing_panics_on_noise() {
    let mut t = Term::new(80, 24);
    let mut x = 12345u64;
    let pool = b"\x1b[]?;0123456789rhlmHJKLMPX@ABCDSTsu78 ()#\r\n\t\x08\x0e\x0fqx\x80\xc3\xe2\xff";
    for _ in 0..200_000 {
        x ^= x << 13;
        x ^= x >> 7;
        x ^= x << 17;
        t.feed(&[pool[(x % pool.len() as u64) as usize]]);
    }
    let mut one = Term::new(1, 1);
    one.feed(b"abc\x1b[9;9H\x1b[5@\x1b[5P\x1b[5L\r\n");
}

//! Contract: pictures come out of the console bytes, and nothing else is lost (docs/host/README.md).
use nano68k_host::line::Line;
use nano68k_host::script::{self, Op, Progress, Runner};
use nano68k_host::shot::{Filter, Picture, Shot};

const B64: &[u8] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";

fn base64(data: &[u8]) -> String {
    let mut s = String::new();
    for c in data.chunks(3) {
        let n = c.iter().enumerate().fold(0u32, |n, (i, &b)| n | u32::from(b) << (16 - 8 * i));
        for i in 0..4 {
            s.push(if i <= c.len() { B64[(n >> (18 - 6 * i) & 63) as usize] as char } else { '=' });
        }
    }
    s
}

fn crc(data: &[u8]) -> u32 {
    let mut c = u32::MAX;
    for &d in data {
        c ^= u32::from(d);
        for _ in 0..8 {
            c = if c & 1 == 1 { c >> 1 ^ 0xedb8_8320 } else { c >> 1 };
        }
    }
    !c
}

/// A picture of 128 x 4, one bit: the second line repeats the first, the others are literal.
fn picture() -> (Vec<u8>, Picture) {
    let mut data: Vec<u8> = (0..16).map(|i| i * 13 + 1).collect();
    data.extend_from_within(..);
    data.extend((0..32).map(|i| i * 7 + 3));
    let mut packed = Vec::new();
    for (y, line) in data.chunks(16).enumerate() {
        if y == 1 {
            packed.extend([1, 257u16.wrapping_sub(16) as u8, 0]);
        } else {
            packed.extend([0, 15]);
            packed.extend_from_slice(line);
        }
    }
    let text = base64(&packed);
    let mut out = b"FBSHOT1 128 4 1 0\r\n".to_vec();
    for l in text.as_bytes().chunks(76) {
        out.extend_from_slice(l);
        out.extend_from_slice(b"\r\n");
    }
    out.extend(format!("FBEND 64 {:08x}\r\n", crc(&data)).bytes());
    (out, Picture { width: 128, height: 4, depth: 1, data })
}

fn pieces(parts: &[&[u8]]) -> (Vec<u8>, Vec<Shot>) {
    let mut f = Filter::default();
    let (mut console, mut shots) = (Vec::new(), Vec::new());
    for (i, p) in parts.iter().enumerate() {
        f.feed(i as u64, p, &mut console, &mut shots);
    }
    f.poll(parts.len() as u64 + 100, &mut console, &mut shots);
    (console, shots)
}

#[test]
fn a_picture_at_every_split_with_the_text_around_it() {
    let (text, p) = picture();
    let all = [b"# fbshot\r\n".as_slice(), &text, b"# "].concat();
    for i in 0..=all.len() {
        let (console, shots) = pieces(&[&all[..i], &all[i..]]);
        assert_eq!(console, b"# fbshot\r\n# ", "split at {i}");
        assert_eq!(shots, [Ok(p.clone())], "split at {i}");
    }
    let bytes: Vec<&[u8]> = all.chunks(1).collect();
    assert_eq!(pieces(&bytes).1, [Ok(p)]);
}

#[test]
fn line_ends_and_two_pictures() {
    let (text, p) = picture();
    let lf: Vec<u8> = text.iter().copied().filter(|&b| b != b'\r').collect();
    assert_eq!(pieces(&[&lf]), (vec![], vec![Ok(p.clone())]));
    let two = [text.as_slice(), b"between\r\n", &text].concat();
    assert_eq!(pieces(&[&two]), (b"between\r\n".to_vec(), vec![Ok(p.clone()), Ok(p.clone())]));
    // A second picture ends the first, unfinished one.
    let cut = [&text[..40], b"\r\n", &text].concat();
    let (_, shots) = pieces(&[&cut]);
    assert!(shots.len() == 2 && shots[0].is_err() && shots[1] == Ok(p), "{shots:?}");
}

#[test]
fn ordinary_output_passes() {
    for text in [
        "FBSHOT1x\r\n",
        "FBSHOT1 WIDTH HEIGHT DEPTH TURN\r\n",
        "say FBSHOT1 8 1 1 0\r\n",
        "FBS\r\nFFBSHOT1 8 1 1 0\r\n",
        "FBSHOT1 8 1 1\r\n",
        "FBSHOT1 \r\n",
        "FBEND 4 00000000\r\ndGVzdA==\r\n# ",
        "\r\r\nF",
    ] {
        let (console, shots) = pieces(&[text.as_bytes()]);
        assert_eq!((String::from_utf8_lossy(&console).as_ref(), shots.len()), (text, 0));
    }
}

#[test]
fn only_a_line_like_the_header_waits_and_not_for_long() {
    let mut f = Filter::default();
    let (mut console, mut shots) = (Vec::new(), Vec::new());
    f.feed(0, b"ok\r\nls", &mut console, &mut shots);
    assert_eq!(console, b"ok\r\nls");
    console.clear();
    f.feed(10, b"\r\nFBSH", &mut console, &mut shots);
    f.poll(59, &mut console, &mut shots);
    assert_eq!(console, b"\r\n");
    f.poll(60, &mut console, &mut shots);
    assert_eq!(console, b"\r\nFBSH");
    // The rest of that line is ordinary too.
    f.feed(61, b"OT1 8 1 1 0\r\n", &mut console, &mut shots);
    assert_eq!(console, b"\r\nFBSHOT1 8 1 1 0\r\n");
    assert!(shots.is_empty());
}

#[test]
fn a_kernel_message_spoils_it_and_is_shown() {
    let (text, _) = picture();
    let head = text.iter().position(|&b| b == b'\n').unwrap() + 1;
    let first = head + 78;
    // Between two lines, and in the middle of one.
    for (at, shown) in [(first, "sd0: read error\r\n"), (head + 20, "sd0: read error\r\n")] {
        let all = [&text[..at], b"sd0: read error\r\n", &text[at..], b"# "].concat();
        let (console, shots) = pieces(&[&all]);
        let console = String::from_utf8_lossy(&console).into_owned();
        assert!(console.contains(shown) && console.ends_with("# "), "{console:?}");
        assert!(!console.contains("FBEND") && console.len() < 80, "{console:?}");
        assert_eq!(shots, [Err("other text in between".to_string())]);
    }
}

#[test]
fn after_an_interrupted_picture_the_console_goes_on() {
    let (text, _) = picture();
    let mut f = Filter::default();
    let (mut console, mut shots) = (Vec::new(), Vec::new());
    f.feed(0, &text[..60], &mut console, &mut shots);
    f.feed(100, b"^C\r\n# ", &mut console, &mut shots);
    assert!(console.ends_with(b"^C\r\n# "), "{:?}", String::from_utf8_lossy(&console));
    console.clear();
    // What could be base64 waits, but not for long.
    f.feed(200, b"ls", &mut console, &mut shots);
    f.poll(250, &mut console, &mut shots);
    assert_eq!(console, b"ls");
    assert_eq!(shots.len(), 1);
}

#[test]
fn wrong_check_wrong_length_and_missing_lines() {
    let (text, p) = picture();
    let s = String::from_utf8(text).unwrap();
    let end = format!("FBEND 64 {:08x}", crc(&p.data));
    for bad in [
        s.replace(&end, "FBEND 64 00000000"),
        s.replace(&end, &format!("FBEND 63 {:08x}", crc(&p.data))),
        s.replace(&end, "FBEND 64"),
        s.replacen("FBSHOT1 128 4", "FBSHOT1 128 5", 1),
        s.replacen("FBSHOT1 128 4", "FBSHOT1 128 3", 1),
    ] {
        let (console, shots) = pieces(&[bad.as_bytes()]);
        assert!(shots.len() == 1 && shots[0].is_err(), "{bad}{shots:?}");
        assert!(console.is_empty(), "{console:?}");
    }
}

#[test]
fn absurd_headers() {
    for header in ["8 1 3 0", "4096 1 1 0", "8 4096 1 0", "12 1 1 0", "0 1 1 0", "8 0 1 0", "8 1 1 7"] {
        let (console, shots) = pieces(&[format!("FBSHOT1 {header}\r\nAAAA\r\nFBEND 1 00000000\r\n# ").as_bytes()]);
        assert!(shots.len() == 1 && shots[0].is_err(), "{header} {shots:?}");
        assert_eq!(console, b"# ", "{header}");
    }
}

#[test]
fn five_seconds_without_a_byte() {
    let (text, p) = picture();
    let mut f = Filter::default();
    let (mut console, mut shots) = (Vec::new(), Vec::new());
    f.feed(0, &text[..30], &mut console, &mut shots);
    f.poll(4999, &mut console, &mut shots);
    assert!(shots.is_empty() && console.is_empty());
    f.feed(4999, &text[30..], &mut console, &mut shots);
    assert_eq!(shots, [Ok(p)]);
    shots.clear();
    f.feed(10_000, &text[..30], &mut console, &mut shots);
    f.poll(15_000, &mut console, &mut shots);
    assert_eq!(shots, [Err("nothing for 5 s".to_string())]);
    console.clear();
    f.feed(15_001, b"# ", &mut console, &mut shots);
    assert_eq!(console, b"# ");
}

#[test]
fn shot_in_a_script() {
    let ops = script::parse("shot \"a b.png\"\nshot 2s c.png\n", "us".parse().unwrap(), &mut |_| unreachable!()).unwrap();
    assert_eq!(ops[0], Op::Shot { file: "a b.png".into(), ms: 60_000, line: 1 });
    let mut line = Line::new(0, true);
    let mut r = Runner::new(ops);
    assert_eq!(r.step(0, &mut line), Progress::Running);
    let p = picture().1;
    r.picture(Ok(p.clone()));
    assert_eq!(r.step(1, &mut line), Progress::Save("a b.png".into(), p.clone()));
    // The picture is taken: the next shot waits for its own.
    assert_eq!(r.step(2, &mut line), Progress::Running);
    assert!(matches!(r.step(2002, &mut line), Progress::Failed(m) if m.contains("line 2: timeout")));
    r.picture(Err("the check sum is wrong".into()));
    assert!(matches!(r.step(2003, &mut line), Progress::Failed(m) if m.contains("spoilt: the check sum")));
}

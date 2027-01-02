//! Contract: scripts, without the program around them (script_e2e.rs runs that).
use nano68k_host::keys::Layout;
use nano68k_host::script::{parse, Op};

fn p(s: &str) -> Result<Vec<Op>, String> {
    parse(s, Layout::Us, &mut |name| Ok(name.as_bytes().to_vec()))
}

#[test]
fn commands() {
    let ops = p("# c\nwait \"login: \"  # t\nwait 2s ok\nsend root\nraw \"a\\x10\\e\\n\"\nsendfile f.sh\nmove -3 4\nwheel -1\nsleep 1.5s\nrelease\npace 16 20ms\n").unwrap();
    assert_eq!(
        ops,
        [
            Op::Wait { text: b"login: ".to_vec(), ms: 10_000, line: 2 },
            Op::Wait { text: b"ok".to_vec(), ms: 2000, line: 3 },
            Op::Send(b"root\r".to_vec()),
            Op::Send(b"a\x10\x1b\n".to_vec()),
            Op::Send(b"f.sh".to_vec()),
            Op::Move(-3, 4),
            Op::Wheel(-1),
            Op::Sleep(1500),
            Op::Release,
            Op::Pace { bytes: 16, ms: 20 },
        ]
    );
}

fn keys(ops: &[Op]) -> Vec<(u8, bool)> {
    ops.iter().filter_map(|o| if let Op::Key(k, d) = o { Some((*k, *d)) } else { None }).collect()
}

#[test]
fn keys_by_name_and_by_layout() {
    assert_eq!(keys(&p("key ctrl+c").unwrap()), [(0xe0, true), (6, true), (6, false), (0xe0, false)]);
    assert_eq!(keys(&p("key down shift\nkey up shift").unwrap()), [(0xe1, true), (0xe1, false)]);
    assert_eq!(keys(&p("type \"A\"").unwrap()), [(0xe1, true), (4, true), (4, false), (0xe1, false)]);
    assert_eq!(keys(&p("layout jp\ntype @").unwrap()), [(0x2f, true), (0x2f, false)]);
    assert_eq!(keys(&p("type @").unwrap())[1], (0x1f, true));
    let b = p("button right\nbutton left down").unwrap();
    assert!(b.contains(&Op::Button(1, true)) && b.contains(&Op::Button(1, false)) && b.contains(&Op::Button(0, true)));
}

#[test]
fn mistakes_name_their_line() {
    for bad in ["frob", "wait", "key nosuch", "move 1", "move a b", "send \"x", "sleep -1", "type é", "button fourth", "layout de"] {
        let e = p(&format!("send a\n{bad}\n")).unwrap_err();
        assert!(e.starts_with("line 2:"), "{bad}: {e}");
    }
}

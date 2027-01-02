//! Contract: the line, from the PC's end, against a model of the board's.
mod common;
use common::Model;
use nano68k_host::frame::{crc16, frame};
use nano68k_host::line::{Line, Mode};

/// xorshift, so that a failure repeats.
struct Rng(u64);
impl Rng {
    fn next(&mut self, n: u64) -> u64 {
        self.0 ^= self.0 << 13;
        self.0 ^= self.0 >> 7;
        self.0 ^= self.0 << 17;
        self.0 % n
    }
}

/// Both ends and the wires between; `harm` per 1000 bytes are lost, changed or doubled.
struct Rig {
    line: Line,
    board: Model,
    now: u64,
    shown: Vec<u8>,
    to_board: Vec<u8>,
    to_pc: Vec<u8>,
    rng: Rng,
    harm: u64,
    deaf_pc: bool,
}

impl Rig {
    fn new(seed: u64) -> Rig {
        let now = 1000;
        Rig {
            line: Line::new(now, false),
            board: Model::default(),
            now,
            shown: Vec::new(),
            to_board: Vec::new(),
            to_pc: Vec::new(),
            rng: Rng(seed.max(1)),
            harm: 0,
            deaf_pc: false,
        }
    }

    fn spoil(&mut self, data: Vec<u8>) -> Vec<u8> {
        let mut out = Vec::new();
        for b in data {
            if self.rng.next(1000) < self.harm {
                match self.rng.next(3) {
                    0 => {}
                    1 => out.push(b ^ 1 << self.rng.next(8)),
                    _ => out.extend([b, b]),
                }
            } else {
                out.push(b);
            }
        }
        out
    }

    /// One millisecond: the bytes cross in pieces of random size, at most about what 115,200 baud carries.
    fn ms(&mut self) {
        self.now += 1;
        let t = self.line.transmit(self.now);
        let t = self.spoil(t);
        self.to_board.extend(t);
        let n = (self.rng.next(40) as usize).min(self.to_board.len());
        let piece: Vec<u8> = self.to_board.drain(..n).collect();
        self.board.receive(self.now, &piece);
        self.board.tick(self.now);
        let r = std::mem::take(&mut self.board.out);
        let r = self.spoil(r);
        self.to_pc.extend(r);
        let n = (self.rng.next(40) as usize).min(self.to_pc.len());
        let piece: Vec<u8> = self.to_pc.drain(..n).collect();
        if !self.deaf_pc {
            self.line.receive(self.now, &piece, &mut self.shown);
        }
        self.line.poll(self.now, &mut self.shown);
    }

    fn run(&mut self, ms: u64) {
        for _ in 0..ms {
            self.ms();
        }
    }

    fn mode(&self) -> Mode {
        self.line.status().mode
    }
}

#[test]
fn crc_and_hello_are_the_contracts() {
    assert_eq!(crc16(b"123456789"), 0x29b1);
    assert_eq!(frame(0x20, &[1, 0]), [0x10, 0x20, 0x02, 0x01, 0x00, 0xee, 0xdf]);
}

#[test]
fn hello_makes_the_line_framed_and_console_bytes_pass_both_ways() {
    let mut r = Rig::new(1);
    r.line.send_console(b"a\x10b");
    r.run(100);
    assert_eq!(r.mode(), Mode::Framed);
    assert_eq!(r.line.status().machine, Some(2));
    assert_eq!(r.board.cpu, b"a\x10b");
    r.board.print(b"x\x10y\x10\x10");
    r.run(100);
    assert_eq!(r.shown, b"x\x10y\x10\x10");
}

#[test]
fn a_board_without_the_circuit_gives_a_plain_terminal() {
    let mut line = Line::new(0, false);
    line.send_console(b"\x10q");
    let mut shown = Vec::new();
    let mut sent = Vec::new();
    for now in 0..3000 {
        line.poll(now, &mut shown);
        sent.extend(line.transmit(now));
        if now == 10 {
            line.receive(now, b"boot\x10\x10 x\x10", &mut shown);
        }
    }
    assert_eq!(line.status().mode, Mode::Plain);
    // Bytes of a plain line are shown as they are, also a last 10, after the pause.
    assert_eq!(shown, b"boot\x10\x10 x\x10");
    assert_eq!(sent.windows(3).filter(|w| w == b"\x10\x20\x02").count(), 3);
    assert!(!sent.windows(2).any(|w| w == b"\x10\x21"));
    assert!(sent.ends_with(&frame(0x20, &[1, 0])) && sent.windows(2).any(|w| w == b"\x10q"));
}

#[test]
fn only_hello_and_bye_answers_are_frames_on_a_plain_line() {
    let mut line = Line::new(0, false);
    let mut shown = Vec::new();
    let other = frame(0x35, &[1, 2, 3]);
    line.receive(1, &other, &mut shown);
    line.receive(1, b"\x10\x20\x06\x02", &mut shown);
    line.receive(1, &[0x10], &mut shown);
    line.receive(1, &frame(0x20, &[1, 8, 0, 3, 0, 5]), &mut shown);
    assert_eq!(shown, [&other[..], b"\x10\x20\x06\x02", &[0x10]].concat());
    let s = line.status();
    assert_eq!((s.mode, s.machine, s.board_bad, s.board_lost), (Mode::Framed, Some(8), 3, 5));
    // Now framed: a frame of a code not known is skipped.
    shown.clear();
    line.receive(2, &other, &mut shown);
    line.receive(2, b"k", &mut shown);
    assert_eq!(shown, b"k");
}

#[test]
fn keys_buttons_and_movement_arrive() {
    let mut r = Rig::new(2);
    r.run(100);
    r.line.key(0xe1, true);
    r.line.key(0x04, true);
    r.line.button(0, true);
    r.line.motion(5000, -3000, 40);
    r.run(200);
    assert_eq!(r.board.state(), ([4, 0, 0, 0, 0, 0], 2, 1));
    assert_eq!(r.board.sums(), (5000, -3000, 40));
    r.line.release_all();
    r.run(50);
    assert_eq!(r.board.state(), ([0; 6], 0, 0));
    // The board is fed every 250 ms, so held keys stay held.
    r.line.key(0x05, true);
    r.run(5000);
    assert_eq!(r.board.state().0, [5, 0, 0, 0, 0, 0]);
    assert_eq!(r.mode(), Mode::Framed);
}

#[test]
fn a_tap_between_two_sends_is_not_swallowed() {
    let mut r = Rig::new(3);
    r.run(100);
    let before = r.board.reports.len();
    r.line.key(0x04, true);
    r.line.key(0x04, false);
    r.run(50);
    let keys: Vec<u8> = r.board.reports[before..].iter().map(|x| x.keys[0]).collect();
    assert_eq!(keys[..4], [4, 4, 0, 0]);
}

#[test]
fn movement_is_paced_and_more_than_six_keys_are_cut() {
    let mut r = Rig::new(4);
    r.run(100);
    let before = r.board.inputs;
    for _ in 0..800 {
        r.line.motion(1, 1, 0);
        r.ms();
    }
    assert!((60..=110).contains(&(r.board.inputs - before)), "{}", r.board.inputs - before);
    for k in 4..12 {
        r.line.key(k, true);
    }
    r.run(50);
    assert_eq!(r.board.state().0, [4, 5, 6, 7, 8, 9]);
}

#[test]
fn random_harm_to_both_directions_ends_in_the_right_state() {
    for seed in 1..=30 {
        let mut r = Rig::new(seed);
        r.run(100);
        r.harm = 5;
        let mut want = (0, 0, 0);
        for _ in 0..3000 {
            let k = 4 + r.rng.next(5) as u8;
            match r.rng.next(40) {
                0 => r.line.key(k, true),
                1 => r.line.key(k, false),
                2 => r.line.button(r.rng.next(3) as u8, r.rng.next(2) == 0),
                3 if r.mode() == Mode::Framed => {
                    let (x, y) = (r.rng.next(41) as i32 - 20, r.rng.next(41) as i32 - 20);
                    r.line.motion(x, y, 0);
                    want.0 += x;
                    want.1 += y;
                }
                4 => r.board.print(&[r.rng.next(256) as u8, 0x10]),
                5 => r.line.send_console(b"t"),
                _ => {}
            }
            r.ms();
        }
        r.harm = 0;
        r.run(3000);
        assert_eq!(r.mode(), Mode::Framed, "seed {seed}");
        let h = r.line.held();
        assert_eq!(r.board.state(), (h.keys, h.modifiers, h.buttons), "seed {seed}");
        // Movement survives lost frames. A changed byte that the CRC misses is the only way to another sum, and a
        // plain spell of the PC (two answers lost) discards what was not yet sent.
        let s = r.board.sums();
        assert!((s.0 - want.0).abs() <= 100 && (s.1 - want.1).abs() <= 100, "seed {seed}: {s:?} {want:?}");
        // The console works afterwards, both ways.
        r.shown.clear();
        r.board.cpu.clear();
        r.board.print(b"ok\x10");
        r.line.send_console(b"ok\x10");
        r.run(200);
        assert_eq!((r.shown.as_slice(), r.board.cpu.as_slice()), (&b"ok\x10"[..], &b"ok\x10"[..]), "seed {seed}");
    }
}

#[test]
fn split_frames_without_harm_change_nothing() {
    for seed in 1..=20 {
        let mut r = Rig::new(seed);
        r.run(100);
        let mut printed = Vec::new();
        let mut typed = Vec::new();
        let mut want = 0;
        for _ in 0..1000 {
            match r.rng.next(30) {
                0 => {
                    let b = [0x10, r.rng.next(256) as u8, 0x10];
                    r.board.print(&b);
                    printed.extend(b);
                }
                1 => {
                    let b = [r.rng.next(256) as u8, 0x10];
                    r.line.send_console(&b);
                    typed.extend(b);
                }
                2 => {
                    r.line.motion(7, 0, 0);
                    want += 7;
                }
                _ => {}
            }
            r.ms();
        }
        r.run(500);
        assert_eq!(r.shown, printed, "seed {seed}");
        assert_eq!(r.board.cpu, typed, "seed {seed}");
        assert_eq!((r.board.sums().0, r.board.bad, r.line.status().bad), (want, 0, 0), "seed {seed}");
    }
}

#[test]
fn one_lost_answer_is_asked_for_again_and_silence_stops_input() {
    let mut r = Rig::new(5);
    r.run(900);
    r.deaf_pc = true;
    r.run(200);
    r.deaf_pc = false;
    for _ in 0..2000 {
        r.ms();
        assert_eq!(r.mode(), Mode::Framed);
    }
    r.deaf_pc = true;
    r.run(1600);
    assert_eq!(r.mode(), Mode::Plain);
    let before = r.board.inputs;
    r.line.key(0x04, true);
    r.run(2000);
    assert_eq!(r.board.inputs, before);
    r.deaf_pc = false;
    r.to_pc.clear();
    r.run(1500);
    assert_eq!(r.mode(), Mode::Framed);
    assert_eq!(r.board.state().0[0], 4);
}

#[test]
fn a_reloaded_board_is_found_again() {
    let mut r = Rig::new(6);
    r.run(500);
    r.line.key(0x04, true);
    r.run(100);
    r.board.reload();
    r.board.print(b"monitor\x10\r\n> ");
    r.run(2500);
    assert_eq!(r.mode(), Mode::Framed);
    assert!(r.board.framed);
    assert_eq!(r.board.state().0[0], 4);
    let shown = String::from_utf8_lossy(&r.shown).into_owned();
    // An undoubled 10 before a byte that is no frame code is console. (Before 20 to 7f it cannot be told from a frame.)
    assert_eq!(shown, "monitor\x10\r\n> ");
    // HELLO never reaches the CPU. INPUT can, between the reload and the next answer, but no longer.
    r.board.cpu.clear();
    r.run(3000);
    assert!(r.board.cpu.is_empty());
}

#[test]
fn a_line_still_framed_from_a_former_run_is_taken_over_cleanly() {
    let mut r = Rig::new(7);
    r.board.receive(r.now, &frame(0x20, &[1, 0]));
    r.board.out.clear();
    assert!(r.board.framed);
    // Half a frame of the former run is on the board when the new one starts.
    r.board.receive(r.now, &[0x10, 0x21, 13, 0, 0]);
    r.now += 200;
    r.line = Line::new(r.now, false);
    r.run(100);
    assert_eq!(r.mode(), Mode::Framed);
    assert!(r.shown.is_empty() && r.board.cpu.is_empty());
}

#[test]
fn a_long_stop_of_the_pc_sends_nothing_framed_first() {
    let mut r = Rig::new(8);
    r.run(500);
    r.now += 10_000;
    let sent = r.line.transmit(r.now);
    assert_eq!(sent, frame(0x20, &[1, 0]));
}

#[test]
fn bye_releases_everything_and_leaves_the_line_plain() {
    let mut r = Rig::new(9);
    r.run(100);
    r.line.key(0x04, true);
    r.run(20);
    r.line.bye(r.now);
    r.run(100);
    assert!(r.line.closed());
    assert_eq!((r.board.framed, r.board.byes), (false, 1));
    assert_eq!(r.board.state(), ([0; 6], 0, 0));
    let sent = r.line.transmit(r.now + 400);
    assert!(sent.is_empty(), "{sent:?}");
    assert!(r.shown.is_empty());
}

#[test]
fn bye_gives_up_when_nothing_answers() {
    let mut r = Rig::new(10);
    r.run(100);
    r.deaf_pc = true;
    r.line.bye(r.now);
    r.run(700);
    assert!(r.line.closed());
    let mut plain = Line::new(0, true);
    plain.bye(5);
    plain.poll(6, &mut Vec::new());
    assert!(plain.transmit(7).is_empty());
}

#[test]
fn a_long_paste_goes_at_the_lines_speed_and_input_goes_with_it() {
    let mut line = Line::new(0, false);
    let mut shown = Vec::new();
    line.receive(1, &frame(0x20, &[1, 2, 0, 0, 0, 0]), &mut shown);
    line.send_console(&vec![b'x'; 50_000]);
    let (mut text, mut most, mut hellos) = (0, 0, 0);
    for now in 1..=2000 {
        if now % 1000 == 0 {
            line.receive(now, &frame(0x20, &[1, 2, 0, 0, 0, 0]), &mut shown);
        }
        let out = line.transmit(now);
        text += out.iter().filter(|&&b| b == b'x').count();
        hellos += out.windows(3).filter(|w| w == b"\x10\x20\x02").count();
        most = most.max(out.len());
    }
    assert!((20_000..=23_000).contains(&text), "{text}");
    assert!(most < 400 && hellos >= 2, "{most} {hellos}");
}

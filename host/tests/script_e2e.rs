//! Contract: the program in script mode, over TCP, against the model of the board.
mod common;
use std::io::Write;
use std::process::{Command, Output, Stdio};

fn run(port: u16, script: &str, more: &[&str]) -> Output {
    let mut child = Command::new(env!("CARGO_BIN_EXE_nano68k-host"))
        .args(["--connect", &format!("tcp:127.0.0.1:{port}"), "--script", "-"])
        .args(more)
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .unwrap();
    child.stdin.take().unwrap().write_all(script.as_bytes()).unwrap();
    child.wait_with_output().unwrap()
}

#[test]
fn console_keys_and_mouse_through_a_script() {
    let (port, model) = common::server::start("127.0.0.1:0").unwrap();
    let log = std::env::temp_dir().join(format!("nano68k-host-test-{}.log", std::process::id()));
    let _ = std::fs::remove_file(&log);
    let script = r#"
        timeout 3s
        wait "model board"
        send "ver\x10"
        wait "got ver\x10\r\n# "
        key down shift
        wait "in m=02"
        key a
        wait "k=04,00 b=0"
        key up shift
        type "Hi!"
        wait "in m=02 k=0b,00"
        wait "in m=00 k=0c,00"
        wait "in m=02 k=1e,00"
        move 2500 -7
        button left
        wheel -2
        wait "b=1"
        key ctrl+c
        wait "in m=01 k=06,00"
        key down x
        sleep 20ms
        send "bye"
        wait "got bye"
    "#;
    let o = run(port, script, &["--log", log.to_str().unwrap()]);
    let text = String::from_utf8_lossy(&o.stdout).into_owned();
    assert!(o.status.success(), "{}\n{text}", String::from_utf8_lossy(&o.stderr));
    assert!(std::fs::read(&log).unwrap().starts_with(b"model board"));
    let _ = std::fs::remove_file(&log);
    // The model may still be reading.
    std::thread::sleep(std::time::Duration::from_millis(100));
    let m = model.lock().unwrap();
    assert_eq!(m.sums(), (2500, -7, -2));
    assert_eq!((m.framed, m.byes, m.bad), (false, 1, 0));
    // The key still down at the end was released.
    assert_eq!(m.state(), ([0; 6], 0, 0));
    assert!(!String::from_utf8_lossy(&m.cpu).contains('!'), "keys are not console bytes");
}

#[test]
fn a_timeout_and_a_mistake_have_their_exit_codes() {
    let (port, _) = common::server::start("127.0.0.1:0").unwrap();
    let o = run(port, "wait 300ms \"never\"\n", &[]);
    assert_eq!(o.status.code(), Some(1));
    assert!(String::from_utf8_lossy(&o.stderr).contains("line 1: timeout"));
    assert_eq!(run(port, "frob\n", &[]).status.code(), Some(2));
    // Without HELLO there is no INPUT.
    let o = run(port, "key a\n", &["--plain"]);
    assert_eq!(o.status.code(), Some(1));
}

#[test]
fn a_picture_through_a_script() {
    let (port, _) = common::server::start("127.0.0.1:0").unwrap();
    let dir = std::env::temp_dir().join(format!("nano68k-host-shot-{}", std::process::id()));
    std::fs::create_dir_all(&dir).unwrap();
    let (file, log) = (dir.join("a.png"), dir.join("log"));
    let script = format!("wait \"model board\"\nsend fbshot\nshot 3s \"{}\"\nwait \"got fbshot\"\n", file.display());
    let o = run(port, &script.replace('\\', "\\\\"), &["--log", log.to_str().unwrap()]);
    let text = String::from_utf8_lossy(&o.stdout).into_owned();
    assert!(o.status.success(), "{}\n{text}", String::from_utf8_lossy(&o.stderr));
    assert!(std::fs::read(&file).unwrap().starts_with(b"\x89PNG"));
    assert!(!text.contains("FBSHOT1") && !text.contains("FBEND"), "{text}");
    assert!(String::from_utf8_lossy(&std::fs::read(&log).unwrap()).contains("FBSHOT1 16 2 1 0"));
    std::fs::remove_dir_all(dir).unwrap();
}

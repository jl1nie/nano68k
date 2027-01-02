//! The model behind TCP, with a little program on the board: it echoes, answers a line with `got <line>` and a prompt,
//! and prints every input report. The program under test connects with `--connect tcp:...`.
use super::Model;
use std::io::{Read, Write};
use std::net::TcpListener;
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

/// What `fbshot` would print for lines of 5a 00 and 5a 00, 16 x 2 pixels of one bit.
const PICTURE: &[u8] = b"FBSHOT1 16 2 1 0\r\nAAFaAAH/AA==\r\nFBEND 4 c5a08504\r\n";

pub fn start(address: &str) -> std::io::Result<(u16, Arc<Mutex<Model>>)> {
    let listener = TcpListener::bind(address)?;
    let port = listener.local_addr()?.port();
    let model = Arc::new(Mutex::new(Model::default()));
    let shared = model.clone();
    std::thread::spawn(move || {
        let start = Instant::now();
        for client in listener.incoming().flatten() {
            serve(client, &shared, start);
        }
    });
    Ok((port, model))
}

fn serve(mut client: std::net::TcpStream, shared: &Mutex<Model>, start: Instant) {
    let _ = client.set_read_timeout(Some(Duration::from_millis(2)));
    let (mut taken, mut reports) = {
        let m = shared.lock().unwrap();
        (m.cpu.len(), m.reports.len())
    };
    let mut line = Vec::new();
    let mut last = None;
    shared.lock().unwrap().print(b"model board\r\n# ");
    let mut buf = [0; 256];
    loop {
        let n = match client.read(&mut buf) {
            Ok(0) => return,
            Ok(n) => n,
            Err(e) if matches!(e.kind(), std::io::ErrorKind::WouldBlock | std::io::ErrorKind::TimedOut) => 0,
            Err(_) => return,
        };
        let now = start.elapsed().as_millis() as u64;
        let mut m = shared.lock().unwrap();
        m.receive(now, &buf[..n]);
        m.tick(now);
        let typed = m.cpu[taken..].to_vec();
        taken = m.cpu.len();
        for b in typed {
            if b == b'\r' {
                if line == b"fbshot" {
                    m.print(b"\r\n");
                    m.print(PICTURE);
                }
                let mut answer = b"\r\ngot ".to_vec();
                answer.append(&mut line);
                answer.extend_from_slice(b"\r\n# ");
                m.print(&answer);
            } else {
                line.push(b);
                m.print(&[b]);
            }
        }
        let new = m.reports[reports..].to_vec();
        reports = m.reports.len();
        for r in new {
            let state = (r.keys, r.modifiers, r.buttons);
            if last != Some(state) || r.dx != 0 || r.dy != 0 || r.wheel != 0 {
                last = Some(state);
                let text = format!(
                    "in m={:02x} k={:02x},{:02x} b={} d={},{},{}\r\n",
                    r.modifiers, r.keys[0], r.keys[1], r.buttons, r.dx, r.dy, r.wheel
                );
                m.print(text.as_bytes());
            }
        }
        let out = std::mem::take(&mut m.out);
        drop(m);
        if client.write_all(&out).is_err() {
            return;
        }
    }
}

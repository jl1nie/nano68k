//! The wire: a serial port at 115,200 baud, or TCP for tests.
use nano68k_host::line::Line;
use nano68k_host::shot::{Filter, Shot};
use std::fs::File;
use std::io::{self, Read, Write};
use std::net::TcpStream;
use std::time::{Duration, Instant};

const BAUD: u32 = 115_200;

pub enum Wire {
    Serial(Box<dyn serialport::SerialPort>),
    Tcp(TcpStream),
}

impl Wire {
    pub fn open(name: &str) -> io::Result<Wire> {
        if let Some(address) = name.strip_prefix("tcp:") {
            let s = TcpStream::connect(address)?;
            s.set_nodelay(true)?;
            s.set_read_timeout(Some(Duration::from_millis(1)))?;
            s.set_write_timeout(Some(Duration::from_secs(2)))?;
            Ok(Wire::Tcp(s))
        } else {
            Ok(Wire::Serial(serialport::new(name, BAUD).timeout(Duration::from_millis(500)).open()?))
        }
    }

    /// What is there, without waiting (TCP: at most a millisecond or so).
    fn read(&mut self, buf: &mut [u8]) -> io::Result<usize> {
        let r = match self {
            Wire::Serial(p) => {
                let n = p.bytes_to_read()? as usize;
                if n == 0 {
                    return Ok(0);
                }
                let n = n.min(buf.len());
                p.read(&mut buf[..n])
            }
            Wire::Tcp(s) => match s.read(buf) {
                Ok(0) => return Err(io::Error::new(io::ErrorKind::UnexpectedEof, "the other end closed")),
                r => r,
            },
        };
        match r {
            Err(e) if matches!(e.kind(), io::ErrorKind::WouldBlock | io::ErrorKind::TimedOut | io::ErrorKind::Interrupted) => Ok(0),
            r => r,
        }
    }

    fn write(&mut self, data: &[u8]) -> io::Result<()> {
        match self {
            Wire::Serial(p) => p.write_all(data),
            Wire::Tcp(s) => s.write_all(data),
        }
    }
}

/// The names of the serial ports, and what is on the USB ones.
pub fn list() -> Vec<String> {
    serialport::available_ports()
        .unwrap_or_default()
        .into_iter()
        .map(|p| match p.port_type {
            serialport::SerialPortType::UsbPort(u) => {
                format!("{}  USB {:04x}:{:04x} {}", p.port_name, u.vid, u.pid, u.product.unwrap_or_default())
            }
            _ => p.port_name,
        })
        .collect()
}

/// The Tang boards' USB chip shows as an FT2232 (0403:6010) with two ports: the first is JTAG, the second the UART.
/// Windows ends the second's serial number with B; elsewhere it has the higher number.
pub fn find() -> Option<String> {
    let mut found: Vec<(bool, u32, String)> = serialport::available_ports()
        .ok()?
        .into_iter()
        .filter_map(|p| match p.port_type {
            serialport::SerialPortType::UsbPort(u) if (u.vid, u.pid) == (0x0403, 0x6010) => {
                let digits: String = p.port_name.chars().filter(char::is_ascii_digit).collect();
                let second = u.serial_number.is_some_and(|s| s.ends_with('B'));
                Some((second, digits.parse().unwrap_or(0), p.port_name))
            }
            _ => None,
        })
        .collect();
    found.sort();
    found.pop().map(|f| f.2)
}

/// The line over its wire, and the log of what the console showed.
pub struct Session {
    wire: Wire,
    pub line: Line,
    pub log: Option<File>,
    filter: Filter,
    /// Pictures that arrived, and those that did not.
    pub shots: Vec<Shot>,
    start: Instant,
}

impl Session {
    pub fn new(wire: Wire, plain: bool, log: Option<File>) -> Session {
        Session { wire, line: Line::new(0, plain), log, filter: Filter::default(), shots: Vec::new(), start: Instant::now() }
    }

    pub fn now(&self) -> u64 {
        self.start.elapsed().as_millis() as u64
    }

    /// Reads, keeps the line's times, and writes. Console bytes are appended to `console`, without the pictures in
    /// them; the log gets them as they came.
    pub fn pump(&mut self, console: &mut Vec<u8>) -> io::Result<()> {
        let from = console.len();
        let mut buf = [0; 4096];
        let n = self.wire.read(&mut buf)?;
        let now = self.now();
        self.line.receive(now, &buf[..n], console);
        self.line.poll(now, console);
        let raw = console.split_off(from);
        if let Some(log) = &mut self.log {
            log.write_all(&raw)?;
        }
        if raw.is_empty() {
            self.filter.poll(now, console, &mut self.shots);
        } else {
            self.filter.feed(now, &raw, console, &mut self.shots);
        }
        let out = self.line.transmit(now);
        if !out.is_empty() {
            self.wire.write(&out)?;
        }
        Ok(())
    }

    /// BYE, and wait until it is over.
    pub fn close(&mut self, console: &mut Vec<u8>) {
        let now = self.now();
        self.line.bye(now);
        while !self.line.closed() && self.now() < now + 1500 {
            if self.pump(console).is_err() {
                break;
            }
            std::thread::sleep(Duration::from_millis(2));
        }
        self.filter.finish(console);
    }
}

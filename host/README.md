# nano68k-host

The PC program of [docs/host/README.md](../docs/host/README.md): console, keyboard and mouse for a nano68k board over its
USB serial port, and pictures of its screen. Windows and Linux.

## Build

```
cargo build --release          # target/release/nano68k-host
cargo test
```

## Start

```
nano68k-host                          # finds the board's port (USB 0403:6010, second interface)
nano68k-host --port COM7 --log out.txt
nano68k-host --list
```

Without an answer to HELLO it is a plain terminal and says so. `--plain` never sends HELLO: use it with boards that do
not have the PC line, which would otherwise receive the seven bytes of HELLO each second. Other options: `--help`.

## Keys

Console pane (top): what you type goes to the serial port. Backspace and Delete send DEL (7F).

| | |
|---|---|
| Shift+PgUp, Shift+PgDn, wheel | scrollback |
| drag with the left button | select |
| Ctrl+Shift+C or Ctrl+Insert | copy |
| Ctrl+Shift+V, Shift+Insert or right click | paste |

Input pane (bottom): **click it** to give keyboard and mouse to the board, **right Ctrl** to take them back. Losing the
window's focus does the same. The board then gets every key released.

Keys arrive on the board as positions, not characters; choose the layout there (`/sbin/kbd us|jp`, `Xnano -kb us|jp`).
On Windows the Windows key, Alt+Tab, Alt+F4 and the like go to the board; Ctrl+Alt+Del and Win+L stay with Windows. The
Japanese lock and mode keys (Hankaku/Zenkaku, Eisu, Kana) are sent as a short tap, as Windows often reports no release.
On Linux the window manager keeps its own shortcuts.

## Pictures

Type `/sbin/fbshot` in a shell of the board on the serial console (in an xterm under X: `fbshot >/dev/console`). The
picture's text is taken out of the console, and the window saves `nano68k-YYYYMMDD-HHMMSS.png` in your Pictures folder
(Linux without one: the home folder), or in the folder of `--shots DIR`. The status line names the file, or says why there
is none, until the next key. `--log` keeps everything as it came.

## Scripts

`nano68k-host --script FILE` (or `-` for the input) runs without a window. Console output goes to the standard output
(and `--log`). Exit code: 0 done, 1 a `wait` timed out or the board did not answer, 2 a mistake in the script or the
port.

One command a line; `#` starts a comment. Text in double quotes may use `\r \n \t \e \\ \" \xNN`. Times are `500`,
`500ms` or `2s`.

| Command | |
|---|---|
| `timeout TIME` | for the following `wait`s (10 s) |
| `wait [TIME] "text"` | until the console shows it (output after the last match) |
| `send "text"` | the text and Enter |
| `raw "text"` | the text alone |
| `sendfile PATH` | the file's bytes (path from the script's folder). The board has no flow control |
| `pace BYTES TIME` | send so many bytes, then wait; `pace 0 0` is off |
| `layout us\|jp` | key positions for `key` and `type` (`--layout`, us) |
| `key NAME[+NAME...]` | press and release: `key ctrl+c`, `key enter`, `key f1` |
| `key down NAME`, `key up NAME` | hold and let go |
| `type "text"` | as key presses |
| `move DX DY` | mouse movement |
| `button left\|middle\|right [down\|up]` | click, hold, let go |
| `wheel N` | positive is away from the user |
| `release` | all keys and buttons up |
| `sleep TIME` | |
| `shot [TIME] "FILE"` | the next picture of `fbshot` that no `shot` has taken, as PNG (path from the script's folder; 60 s). A spoilt picture ends the script with exit code 1 |

Key names: `a`..`z`, digits and other unshifted characters of the layout, `enter esc backspace tab space capslock
insert delete home end pageup pagedown up down left right f1`..`f12 ctrl shift alt super rctrl rshift ralt rsuper menu
printscreen scrolllock pause numlock kp0`..`kp9 kpdot kpenter kpplus kpminus kpstar kpslash iso hankaku henkan muhenkan
kana ro yen`.

When the script ends everything is released and BYE leaves the line plain.

```
wait "login: "
send "root"
wait "# "
send "Xnano -kb jp &"
sleep 5s
move 100 50
button left
type "ls\n"
```

## Trying it without a board

```
cargo run --example model_board            # listens on 127.0.0.1:6868
cargo run -- --connect tcp:127.0.0.1:6868
```

## Licences

All code here was written for this project; none was copied from `tn20k` or rs6809. The project has no licence
decision yet, so the crate names none. In the binary: the font Noto Sans Mono (SIL OFL 1.1) through
`noto-sans-mono-bitmap` (MIT), `serialport` (MPL-2.0), `winit` (Apache-2.0), `softbuffer` (MIT or Apache-2.0),
`arboard` (MIT or Apache-2.0), `png` (MIT or Apache-2.0), `chrono` (MIT or Apache-2.0).

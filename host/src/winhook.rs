//! Windows: a low-level keyboard hook while the keyboard is captured. It sees scan codes before the input method, and
//! keeps the Windows key, Alt+Tab, Alt+F4 and the like from the PC. Ctrl+Alt+Del and Win+L stay with Windows.
//! A release is kept from Windows only if its press was, so nothing sticks on the PC's side.
use std::cell::RefCell;
use std::ptr::null;
use windows_sys::Win32::Foundation::{LPARAM, LRESULT, WPARAM};
use windows_sys::Win32::System::LibraryLoader::GetModuleHandleW;
use windows_sys::Win32::UI::Input::KeyboardAndMouse::GetAsyncKeyState;
use windows_sys::Win32::UI::WindowsAndMessaging::{
    CallNextHookEx, GetForegroundWindow, SetWindowsHookExW, UnhookWindowsHookEx, HC_ACTION, HHOOK, KBDLLHOOKSTRUCT,
    LLKHF_EXTENDED, LLKHF_UP, WH_KEYBOARD_LL,
};

#[derive(Clone, Copy)]
pub struct Key {
    pub vk: u32,
    pub scan: u32,
    pub extended: bool,
    pub down: bool,
}

#[derive(Default)]
struct State {
    window: isize,
    wake: Option<Box<dyn Fn()>>,
    keys: Vec<Key>,
    taken: Vec<(u32, bool)>,
}

thread_local! {
    // The hook is called on the thread that set it, from its message loop.
    static STATE: RefCell<State> = RefCell::default();
}

unsafe extern "system" fn hook(code: i32, wparam: WPARAM, lparam: LPARAM) -> LRESULT {
    if code == HC_ACTION as i32 {
        // SAFETY: for HC_ACTION of this hook lparam points to a KBDLLHOOKSTRUCT.
        let k = unsafe { &*(lparam as *const KBDLLHOOKSTRUCT) };
        let down = k.flags & LLKHF_UP == 0;
        let extended = k.flags & LLKHF_EXTENDED != 0;
        let take = STATE.with(|s| {
            let Ok(mut s) = s.try_borrow_mut() else { return false };
            // SAFETY: no arguments.
            if unsafe { GetForegroundWindow() } as isize != s.window {
                return false;
            }
            let id = (k.scanCode, extended);
            let had = s.taken.iter().position(|&t| t == id);
            if down {
                // Down already before this event: Windows saw the press, so the release must be its too. (The state
                // Windows keeps does not have this event yet.)
                // SAFETY: a virtual key code.
                if had.is_none() && unsafe { GetAsyncKeyState(k.vkCode as i32) } < 0 {
                    return false;
                }
                if had.is_none() {
                    s.taken.push(id);
                }
            } else if let Some(i) = had {
                s.taken.remove(i);
            } else {
                return false;
            }
            s.keys.push(Key { vk: k.vkCode, scan: k.scanCode, extended, down });
            if let Some(wake) = &s.wake {
                wake();
            }
            true
        });
        if take {
            return 1;
        }
    }
    // SAFETY: passing on what we got.
    unsafe { CallNextHookEx(0 as HHOOK, code, wparam, lparam) }
}

/// The hook is set while this lives.
pub struct Hook(HHOOK);

impl Hook {
    pub fn set(window: isize, wake: Box<dyn Fn()>) -> Option<Hook> {
        STATE.with(|s| *s.borrow_mut() = State { window, wake: Some(wake), ..State::default() });
        // SAFETY: the callback has the type the hook wants and stays for the life of the program.
        let h = unsafe { SetWindowsHookExW(WH_KEYBOARD_LL, Some(hook), GetModuleHandleW(null()), 0) };
        (h != 0 as HHOOK).then_some(Hook(h))
    }

    pub fn take() -> Vec<Key> {
        STATE.with(|s| std::mem::take(&mut s.borrow_mut().keys))
    }
}

impl Drop for Hook {
    fn drop(&mut self) {
        // SAFETY: the handle SetWindowsHookExW gave.
        unsafe { UnhookWindowsHookEx(self.0) };
        STATE.with(|s| *s.borrow_mut() = State::default());
    }
}

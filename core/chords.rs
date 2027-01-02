//! What the keyboard hook does with one key event. No Windows calls, so every rule can be tested.
/// Marks the neutral key Wing sends itself ("AWKY").
pub const OWN_KEY: usize = 0x4157_4b59;
/// Marks the keys the Smooth taskbar replays for Windows ("SMOO").
pub const SMOOTH_KEY: usize = 0x534d_4f4f;
const UP: u32 = 0x80;

/// The fields of KBDLLHOOKSTRUCT that matter here.
#[derive(Clone, Copy)]
pub struct Event {
    pub vk: u32,
    pub flags: u32,
    pub time: u32,
    pub extra: usize,
}
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Verdict {
    /// Leave the key to the next program.
    Pass,
    /// Part of a shortcut that already ran.
    Swallow,
    /// Run this shortcut and keep the key.
    Run(u32),
}
fn chord(key: u32, win: bool, shift: bool, ctrl: bool, alt: bool) -> Option<u32> {
    match (key, win, shift, ctrl, alt) {
        (0x45, true, false, false, false) => Some(0),
        (0x53, true, true, false, false) => Some(1),
        (0x52, true, true, false, false) => Some(2),
        (0x1b, false, true, true, false) => Some(3),
        (0x1b, true, false, true, false) => Some(4),
        _ => None,
    }
}
/// Windows repeats a held key at least once a second, or every two seconds with Filter Keys.
/// A longer gap means the release never arrived.
const REPEAT_MS: u32 = 2500;
pub struct Chords {
    /// Last press of E, S, R and Esc that belongs to a shortcut.
    taken: [Option<u32>; 4],
}
impl Chords {
    pub const fn new() -> Self {
        Self { taken: [None; 4] }
    }
    /// Hand a shortcut that could not start back to Windows.
    pub fn give_back(&mut self, vk: u32) {
        if let Some(i) = Self::key(vk) {
            self.taken[i] = None;
        }
    }
    fn key(vk: u32) -> Option<usize> {
        [0x45, 0x53, 0x52, 0x1b].iter().position(|k| *k == vk)
    }
    /// `enabled` has one bit per shortcut. `held` is what Windows says about a key right now. Only
    /// that counts for Win, Shift, Ctrl and Alt: another program may have kept or replaced the press.
    pub fn feed(&mut self, k: Event, enabled: u32, held: impl Fn(u32) -> bool) -> Verdict {
        if matches!(k.extra, OWN_KEY | SMOOTH_KEY) {
            return Verdict::Pass;
        }
        let Some(i) = Self::key(k.vk) else {
            return Verdict::Pass;
        };
        if k.flags & UP != 0 {
            // Windows saw a press that did not come by here, as in a window of an administrator.
            return match self.taken[i].take() {
                Some(_) if !held(k.vk) => Verdict::Swallow,
                _ => Verdict::Pass,
            };
        }
        if self.taken[i].is_some_and(|t| k.time.wrapping_sub(t) < REPEAT_MS) {
            self.taken[i] = Some(k.time);
            return Verdict::Swallow;
        }
        self.taken[i] = None;
        // A letter held before its modifiers is still ordinary typing. In
        // particular, pressing Win+Shift during a repeating R must not stop a film.
        if matches!(k.vk, 0x53 | 0x52) && held(k.vk) {
            return Verdict::Pass;
        }
        let win = held(0x5b) || held(0x5c);
        match chord(k.vk, win, held(0x10), held(0x11), held(0x12)) {
            Some(c) if enabled & (1 << c) != 0 => {
                self.taken[i] = Some(k.time);
                Verdict::Run(c)
            }
            _ => Verdict::Pass,
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    const E: u32 = 0x45;
    const S: u32 = 0x53;
    const WIN: u32 = 0x5b;
    const LSHIFT: u32 = 0xa0;
    const LCTRL: u32 = 0xa2;
    const ALL: u32 = 0b11111;
    /// A keyboard: `os` is what Windows reports, which another program's hook can hide.
    struct Board {
        chords: Chords,
        os: Vec<u32>,
        hidden: bool,
        now: u32,
        flags: u32,
    }
    impl Board {
        fn new() -> Self {
            Board { chords: Chords::new(), os: vec![], hidden: false, now: 1000, flags: 0 }
        }
        fn send(&mut self, vk: u32, up: bool, extra: usize) -> Verdict {
            let os = self.os.clone();
            let event = Event { vk, flags: self.flags | if up { UP } else { 0 }, time: self.now, extra };
            let verdict = self.chords.feed(event, ALL, |key| os.contains(&key));
            let general = match vk {
                0xa0 | 0xa1 => 0x10,
                0xa2 | 0xa3 => 0x11,
                0xa4 | 0xa5 => 0x12,
                other => other,
            };
            if up {
                self.os.retain(|k| *k != general);
            } else if verdict == Verdict::Pass && !self.hidden {
                self.os.push(general);
            }
            verdict
        }
        fn press(&mut self, vk: u32) -> Verdict {
            self.now += 40;
            self.send(vk, false, 0)
        }
        fn release(&mut self, vk: u32) -> Verdict {
            self.now += 40;
            self.send(vk, true, 0)
        }
    }
    #[test]
    fn exact_chords() {
        assert_eq!(chord(0x45, true, false, false, false), Some(0));
        assert_eq!(chord(0x45, false, false, false, false), None);
        assert_eq!(chord(0x53, true, true, false, false), Some(1));
        assert_eq!(chord(0x52, true, true, false, false), Some(2));
        assert_eq!(chord(0x1b, false, true, true, false), Some(3));
        assert_eq!(chord(0x1b, true, false, true, false), Some(4));
        assert_eq!(chord(0x1b, false, true, true, true), None);
    }
    #[test]
    fn one_run_per_press() {
        let mut b = Board::new();
        assert_eq!(b.press(WIN), Verdict::Pass);
        assert_eq!(b.press(E), Verdict::Run(0));
        for _ in 0..20 {
            assert_eq!(b.press(E), Verdict::Swallow, "keyboard repeat");
        }
        assert_eq!(b.release(E), Verdict::Swallow);
        assert_eq!(b.press(E), Verdict::Run(0), "second press while Win stays down");
        assert_eq!(b.release(WIN), Verdict::Pass);
        assert_eq!(b.press(E), Verdict::Swallow, "still the same press after Win is released");
        assert_eq!(b.release(E), Verdict::Swallow);
        assert_eq!(b.press(E), Verdict::Pass, "plain typing");
    }
    #[test]
    fn remapped_remote_and_on_screen_keys_count() {
        let mut b = Board::new();
        b.flags = 0x10;
        b.press(WIN);
        assert_eq!(b.press(E), Verdict::Run(0));
        b.release(E);
        b.press(LSHIFT);
        assert_eq!(b.press(S), Verdict::Run(1));
    }
    #[test]
    fn keys_sent_by_wing_and_smooth_do_not_count() {
        for tag in [OWN_KEY, SMOOTH_KEY] {
            let mut b = Board::new();
            b.flags = 0x10;
            b.press(WIN);
            assert_eq!(b.send(E, false, tag), Verdict::Pass);
        }
    }
    #[test]
    fn a_lost_release_does_not_eat_the_next_press() {
        let mut b = Board::new();
        b.press(WIN);
        assert_eq!(b.press(E), Verdict::Run(0));
        // Windows skipped the hook, or the lock screen received the release.
        b.now += 5000;
        assert_eq!(b.press(E), Verdict::Run(0));
        b.release(WIN);
        b.now += 5000;
        assert_eq!(b.press(E), Verdict::Pass, "a typed letter must not disappear");
    }
    #[test]
    fn a_key_that_another_program_keeps_is_not_held() {
        let mut b = Board::new();
        b.hidden = true;
        b.press(WIN);
        assert_eq!(b.press(E), Verdict::Pass, "Win is switched off, or the taskbar answers it in a game");
    }
    #[test]
    fn a_remapped_modifier_counts_as_what_it_became() {
        let mut b = Board::new();
        // PowerToys keeps Ctrl and sends Win instead.
        b.hidden = true;
        b.press(LCTRL);
        b.hidden = false;
        b.flags = 0x10;
        b.press(WIN);
        b.flags = 0;
        assert_eq!(b.press(E), Verdict::Run(0));
    }
    #[test]
    fn a_slow_repeat_is_still_one_press() {
        let mut b = Board::new();
        b.press(WIN);
        assert_eq!(b.press(E), Verdict::Run(0));
        for _ in 0..3 {
            b.now += 2000;
            assert_eq!(b.press(E), Verdict::Swallow, "Filter Keys repeats every two seconds");
        }
    }
    #[test]
    fn a_release_follows_its_press() {
        let mut b = Board::new();
        b.press(WIN);
        assert_eq!(b.press(E), Verdict::Run(0));
        // A window of an administrator came in front: it got this release and the next press.
        b.now += 5000;
        b.os.push(E);
        assert_eq!(b.release(E), Verdict::Pass, "or E stays down for every program");
    }
    #[test]
    fn modifiers_added_after_a_letter_never_toggle_capture_on_repeat() {
        for (key, command) in [(S, 1), (0x52, 2)] {
            let mut b = Board::new();
            assert_eq!(b.press(key), Verdict::Pass);
            b.press(WIN);
            b.press(LSHIFT);
            assert_eq!(b.press(key), Verdict::Pass);
            assert_eq!(b.release(key), Verdict::Pass);
            assert_eq!(b.press(key), Verdict::Run(command));
        }
    }
    #[test]
    fn capture_press_stays_with_one_handler_until_release() {
        for (key, command) in [(S, 1), (0x52, 2)] {
            for win in [WIN, 0x5c] {
                let mut b = Board::new();
                b.press(win);
                b.press(LSHIFT);
                assert_eq!(b.press(key), Verdict::Run(command));
                for _ in 0..12 {
                    assert_eq!(b.press(key), Verdict::Swallow);
                }
                assert_eq!(b.release(key), Verdict::Swallow);
                assert_eq!(b.press(key), Verdict::Run(command));
                b.release(LSHIFT);
                b.release(win);
                assert_eq!(b.press(key), Verdict::Swallow);
                assert_eq!(b.release(key), Verdict::Swallow);
                assert_eq!(b.press(key), Verdict::Pass);
                let k = Event { vk: key, extra: 0, flags: 0, time: 10 };
                let held = |v| v == win || v == 0x10;
                let mut c = Chords::new();
                assert_eq!(c.feed(k, ALL & !(1 << command), held), Verdict::Pass);
                for other in [0x11, 0x12] {
                    assert_eq!(c.feed(k, ALL, |v| held(v) || v == other), Verdict::Pass);
                }
                for extra in [OWN_KEY, SMOOTH_KEY] {
                    assert_eq!(c.feed(Event { extra, ..k }, ALL, held), Verdict::Pass);
                }
            }
        }
    }
    #[test]
    fn a_disabled_shortcut_stays_with_windows() {
        let mut c = Chords::new();
        let e = Event { vk: E, flags: 0, time: 5, extra: 0 };
        assert_eq!(c.feed(e, ALL & !1, |k| k == 0x5b), Verdict::Pass);
        assert_eq!(c.feed(Event { flags: UP, ..e }, ALL & !1, |k| k == 0x5b), Verdict::Pass);
    }
}

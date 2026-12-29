// A display owns one cyclic strip. Keep indices into State.switch so releasing
// Alt, numeric shortcuts, filtering and clicking always address the same HWND.
use smooth_core::config::SwitchLayout;
use crate::wing::DisplayLabel;

const GUTTER: f32 = 10.0;
const CAPTION: f32 = 34.0;
const EDGE: f32 = 27.0;

struct Lane {
    panel: DisplayLabel,
    items: Vec<usize>,
}
struct Strips {
    lanes: Vec<Lane>,
    columns: bool,
    limit: usize,
    cell_w: f32,
    cell_h: f32,
    w: f32,
    h: f32,
}

fn group(mut panels: Vec<DisplayLabel>, homes: &[isize], mode: SwitchLayout) -> (bool, Vec<Lane>) {
    let span = |f: fn(&DisplayLabel) -> i32| {
        let it = panels.iter().map(f);
        it.clone().max().unwrap_or(0) - it.min().unwrap_or(0)
    };
    let columns = match mode {
        SwitchLayout::Auto => span(|p| p.x + p.w / 2) > span(|p| p.y + p.h / 2),
        SwitchLayout::SideBySide => true,
        SwitchLayout::Stacked => false,
    };
    panels.sort_by_key(|p| if columns { (p.x, p.y) } else { (p.y, p.x) });
    let lanes = panels.into_iter().map(|panel| {
        let items = homes.iter().enumerate().filter_map(|(i, h)| (*h == panel.handle).then_some(i)).collect();
        Lane { panel, items }
    }).collect();
    (columns, lanes)
}

fn strips(st: &State, ctx: Ctx) -> Option<Strips> {
    let (panels, homes) = crate::wing::membership(st)?;
    let (columns, lanes) = group(panels, &homes, st.cfg.bar.switch_layout);
    Some(Strips::fit(columns, lanes, ctx, !st.draft(Field::Filter).is_empty()))
}

fn shift(i: usize, by: isize, n: usize) -> usize {
    (i as isize + by).rem_euclid(n.max(1) as isize) as usize
}

impl Strips {
    fn fit(columns: bool, lanes: Vec<Lane>, ctx: Ctx, filter: bool) -> Self {
        let n = lanes.len() as f32;
        let longest = lanes.iter().map(|l| l.items.len()).max().unwrap_or(1).max(1);
        let gaps = GUTTER * (n - 1.0);
        let max_w = (ctx.w * 0.89 - 2.0 * PAD).max(100.0);
        let max_h = (ctx.h * 0.82 - 2.0 * PAD - if filter { 40.0 } else { 0.0 }).max(100.0);
        let (limit, cell_w, cell_h, w, h) = if columns {
            let room = (max_h - CAPTION - 2.0 * EDGE - 8.0).max(64.0);
            let count = ((room / 152.0).floor() as usize).max(1).min(longest);
            let cw = ((max_w - gaps) / n - 16.0).clamp(72.0, 332.0);
            let ch = (room / count as f32).min(cw / 1.6 + HEAD);
            (count, cw, ch, cw + 16.0, CAPTION + 2.0 * EDGE + ch * count as f32 + 8.0)
        } else {
            let room = (max_w - 2.0 * EDGE - 12.0).max(72.0);
            let count = ((room / 238.0).floor() as usize).max(1).min(longest);
            let ch = ((max_h - gaps) / n - CAPTION - 8.0).clamp(64.0, 216.0);
            let cw = (room / count as f32).min(((ch - HEAD) * 1.65).clamp(128.0, 308.0));
            (count, cw, ch.min(cw / 1.6 + HEAD), (cw * count as f32 + 2.0 * EDGE + 12.0).max(300.0).min(max_w), CAPTION + ch.min(cw / 1.6 + HEAD) + 8.0)
        };
        Self { lanes, columns, limit, cell_w, cell_h, w, h }
    }

    fn dimensions(&self) -> (f32, f32) {
        let n = self.lanes.len() as f32;
        let gaps = GUTTER * (n - 1.0);
        if self.columns { (self.w * n + gaps, self.h) } else { (self.w, self.h * n + gaps) }
    }

    fn start(&self, lane: &Lane, st: &State) -> usize {
        let len = lane.items.len();
        if len <= self.limit { return 0; }
        let first = st.switch_offsets.get(&lane.panel.handle).copied().unwrap_or(0) % len;
        if let Some(pos) = lane.items.iter().position(|i| *i == st.selected) {
            if (pos + len - first) % len >= self.limit {
                return pos.saturating_sub(self.limit - 1);
            }
        }
        first
    }

    fn draw(&self, ui: &mut Ui, area: smooth_core::Rect) {
        let (width, height) = self.dimensions();
        let x = area.cx() - width / 2.0;
        let y = area.cy() - height / 2.0;
        let ko = smooth_core::i18n::language_code() == "ko";
        for (i, lane) in self.lanes.iter().enumerate() {
            let (dx, dy) = if self.columns { (i as f32 * (self.w + GUTTER), 0.0) }
                else { (0.0, i as f32 * (self.h + GUTTER)) };
            let r = rect(x + dx, y + dy, self.w, self.h);
            let tone = if i % 2 == 0 { ui.c.accent } else { ui.c.good };
            let active = lane.items.contains(&ui.st.selected);
            ui.p.fill(r, 16.0, ui.c.card.mix(tone, if active { 0.13 } else { 0.065 }));
            ui.p.stroke(r.inset(0.5, 0.5), 15.5, if active { 1.5 } else { 1.0 },
                tone.mix(ui.c.card, if active { 0.28 } else { 0.64 }));
            let total = lane.items.len();
            let visible = total.min(self.limit);
            let first = self.start(lane, ui.st);
            let text = if ko { format!("{}    ·    창 {}개", lane.panel.text, total) }
                else { format!("{}    ·    {}", lane.panel.text, total) };
            ui.p.fill(rect(r.x + 15.0, r.y + 13.0, 8.0, 8.0), 4.0, tone);
            ui.text(&text, rect(r.x + 31.0, r.y + 4.0, r.w - 51.0, 26.0), 13.0, 600, ui.c.text);
            let content = rect(r.x, r.y + CAPTION, r.w, r.h - CAPTION - 8.0);
            if total == 0 {
                ui.center(if ko { "열린 창 없음" } else { "No windows" }, content, 12.0, 400, ui.c.dim);
                continue;
            }
            if total > visible {
                for by in [-1isize, 1] {
                    let (edge, glyph) = if self.columns {
                        (rect(content.x + 6.0, if by < 0 {content.y} else {content.bottom() - EDGE}, content.w - 12.0, EDGE),
                            if by < 0 {"↑"} else {"↓"})
                    } else {
                        (rect(if by < 0 {r.x + 4.0} else {r.right() - 4.0 - EDGE}, content.y, EDGE, content.h),
                            if by < 0 {"←"} else {"→"})
                    };
                    let label = format!("{} {glyph}", lane.panel.text);
                    ui.spot(edge, &label, 9.0, Act::SwitchEdge(lane.panel.handle, by));
                    ui.center(glyph, edge, 17.0, 600, ui.c.text);
                }
            }
            for slot in 0..visible {
                let delta = slot as f32 - (visible as f32 - 1.0) / 2.0;
                let cx = content.cx() + if self.columns { 0.0 } else { delta * self.cell_w };
                let cy = content.cy() + if self.columns { delta * self.cell_h } else { 0.0 };
                let rect = rect(cx - self.cell_w / 2.0, cy - self.cell_h / 2.0, self.cell_w, self.cell_h).inset(4.0, 4.0);
                draw_tile(ui, lane.items[(first + slot) % total], rect, Some(&lane.panel.text));
            }
        }
    }
}

pub fn order(st: &mut State, ctx: Ctx) {
    let Some(layout) = strips(st, ctx) else { return };
    let selected = st.switch.get(st.selected).copied();
    let ordered = layout.lanes.iter().flat_map(|l| l.items.iter().map(|&i| st.switch[i])).collect();
    st.switch = ordered;
    st.selected = st.switch.iter().position(|h| Some(*h) == selected).unwrap_or(0);
}

pub fn scroll(st: &mut State, ctx: Ctx, handle: isize, by: isize) -> bool {
    let Some(view) = strips(st, ctx) else { return false };
    scroll_lane(st, &view, handle, by)
}

fn scroll_lane(st: &mut State, view: &Strips, handle: isize, by: isize) -> bool {
    let Some(lane) = view.lanes.iter().find(|l| l.panel.handle == handle) else { return false };
    let count = lane.items.len();
    if count <= view.limit { return false; }
    let next = shift(view.start(lane, st), by, count);
    st.switch_offsets.insert(handle, next);
    st.selected = lane.items[if by > 0 { (next + view.limit - 1) % count } else { next }];
    true
}

pub fn arrow(st: &mut State, ctx: Ctx, horizontal: bool, by: isize) -> bool {
    let Some(view) = strips(st, ctx) else { return false };
    let Some((index, pos)) = view.lanes.iter().enumerate().find_map(|(i, l)|
        l.items.iter().position(|x| *x == st.selected).map(|p| (i, p))) else { return false };
    let lane = &view.lanes[index];
    let first = view.start(lane, st);
    let slot = (pos + lane.items.len() - first) % lane.items.len();
    if horizontal != view.columns {
        let next = shift(pos, by, lane.items.len());
        if lane.items.len() > view.limit && ((by > 0 && slot + 1 >= view.limit) || (by < 0 && slot == 0)) {
            st.switch_offsets.insert(lane.panel.handle, shift(first, by, lane.items.len()));
        }
        st.selected = lane.items[next];
    } else {
        for step in 1..view.lanes.len() {
            let target = &view.lanes[shift(index, by * step as isize, view.lanes.len())];
            if !target.items.is_empty() {
                let p = (view.start(target, st) + slot.min(target.items.len() - 1)) % target.items.len();
                st.selected = target.items[p];
                break;
            }
        }
    }
    true
}


#[cfg(test)]
mod wing_strips {
    use super::*;

    fn panel(handle: isize, x: i32, y: i32) -> DisplayLabel {
        DisplayLabel { handle, name: format!("DISPLAY{handle}"), text: format!("화면 {handle}"),
            x, y, w: 3440, h: 1440 }
    }

    #[test]
    fn wing_groups_by_real_position_and_preserves_recency_within_each_strip() {
        let (columns, lanes) = group(vec![panel(2, 0, 1440), panel(1, 0, 0)], &[2, 1, 1, 2, 1], SwitchLayout::Auto);
        assert!(!columns);
        assert_eq!(lanes[0].panel.handle, 1);
        assert_eq!(lanes[0].items, [1, 2, 4]);
        assert_eq!(lanes[1].items, [0, 3]);
        let (columns, lanes) = group(vec![panel(1, 0, 0), panel(2, -3440, 30)], &[1, 2, 1], SwitchLayout::Auto);
        assert!(columns);
        assert_eq!(lanes[0].panel.handle, 2);
        assert_eq!(lanes[0].items, [1]);
        assert_eq!(lanes[1].items, [0, 2]);
    }

    #[test]
    fn wing_overflow_wraps_without_moving_the_other_display() {
        let look = smooth_platform::util::SystemLook { dark: true, transparency: true, animations: true, h24: true, language: "ko", accent: None };
        let mut st = State::new(Default::default(), look);
        let homes: Vec<_> = (0..50).map(|i| 1 + (i % 2) as isize).collect();
        let ctx = Ctx { apps: 0, monitor: 1, w: 2293.0, h: 960.0 };
        for mode in [SwitchLayout::Stacked, SwitchLayout::SideBySide] {
            let (columns, lanes) = group(vec![panel(1, 0, 0), panel(2, 0, 1440)], &homes, mode);
            assert_eq!(columns, mode == SwitchLayout::SideBySide);
            let view = Strips::fit(columns, lanes, ctx, true);
            let (w, h) = view.dimensions();
            assert!(w + 2.0 * PAD <= ctx.w && h + 2.0 * PAD + 40.0 <= ctx.h);
            assert!(view.limit >= 2 && view.limit < 25);
            st.switch_offsets.clear();
            st.selected = 0;
            for i in 1..=25 {
                assert!(scroll_lane(&mut st, &view, 1, 1));
                assert_eq!(st.switch_offsets[&1], i % 25);
                assert_eq!(st.selected % 2, 0);
                assert_eq!(view.start(&view.lanes[1], &st), 0);
            }
            assert!(scroll_lane(&mut st, &view, 2, -1));
            assert_eq!(st.switch_offsets[&2], 24);
            assert_eq!(st.selected, 49);
            assert_eq!(st.switch_offsets[&1], 0);
        }
    }
}

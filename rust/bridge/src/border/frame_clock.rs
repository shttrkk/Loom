mod menu_panel;
mod navigation;
mod stack;

use super::{Number, guard, lend, lend_mut, lend_written};
use loom_animation_clock::{
    self as clock, display, FramePacer, RatePreference, ResidualMotion,
};

impl Number for FramePacer {}
impl Number for display::Window {}
impl Number for display::Link {}

#[repr(C)]
#[derive(Default)]
struct RateChoice {
    minimum: f32,
    maximum: f32,
    preferred: f32,
    valid: bool,
}

impl From<Option<RatePreference>> for RateChoice {
    fn from(choice: Option<RatePreference>) -> Self {
        choice.map_or_else(Self::default, |r| Self { minimum: r.minimum, maximum: r.maximum, preferred: r.preferred, valid: true })
    }
}

#[repr(C)]
#[derive(Default)]
struct Schedule {
    choice: RateChoice,
    timer: f64,
    divisor: i64,
    native_rate: f32,
    pace: bool,
    shared: f64,
}

control_calls! {
    fn loom_pacer_step(state:*mut FramePacer, timestamp:f64, period:f64, end:f64, work:f64, native_period:f64) -> bool = false,
        lend_written(state, 1, |states| {
            let Some([pacer]) = states else { return false };
            pacer.frame(timestamp, clock::clamped_frame_period(period), end, work, native_period)
        });
    fn loom_clock_schedule(screen:f32, cap:f32, threshold:f32, automatic:bool, rate:f64, capped:bool, divisor:i64, fast:bool,
                           intervals:*const f64, count:usize, low_power:bool, scroll:bool) -> Schedule = Schedule::default(), {
        let top = clock::top_rate(cap, screen);
        let fixed = if automatic { None } else { clock::RateMode::Fixed(rate).divisor(f64::from(top)) };
        let (limit, shared) = lend(intervals, count, |values| {
            let intervals = values.unwrap_or_default();
            (clock::FrameClockRegistry::rate_limit(intervals.iter().copied()), display::rate(intervals, f64::from(screen)))
        });
        let native = scroll && fast && !low_power;
        let requested = clock::FrameClockRegistry::request(fast, limit, screen);
        let divisor = clock::divisor(screen, threshold, fixed, capped, if native { 1 } else { divisor });
        let rate = clock::paced_rate(divisor, top, requested);
        Schedule {
            choice: RatePreference::resolve(fast, rate, limit, screen, low_power).into(),
            timer: clock::desired_timer_rate(fast, screen, limit, rate),
            divisor: if rate.is_some() { divisor } else { 1 },
            native_rate: top,
            pace: clock::should_pace(automatic && !native, screen, threshold, requested, top),
            shared,
        }
    };
    fn loom_clock_window(state:*mut display::Window, links:*mut display::Link, count:usize, time:f64, refresh:f64, drawn:bool)
        -> display::Frame = display::Frame::default(),
        lend_written(state, 1, |states| lend_written(links, count, |links| match (states, links) {
            (Some([window]), Some(links)) => window.look(links, time, refresh, drawn),
            _ => display::Frame::default(),
        }));
}

#[repr(C)]
#[derive(Clone, Copy, Default)]
struct ResidualShift {
    x: f64,
    y: f64,
    width: f64,
    height: f64,
    starts: bool,
    moves: bool,
    changes_height: bool,
    changes_width: bool,
}

impl ResidualShift {
    fn of(motion: ResidualMotion, starts: bool) -> Self {
        Self {
            x: motion.x,
            y: motion.y,
            width: motion.width,
            height: motion.height,
            starts,
            moves: motion.moves(),
            changes_height: motion.changes_height(),
            changes_width: motion.changes_width(),
        }
    }

    fn folded(self, side: u8, first: f64, second: f64, left: f64) -> Self {
        let mut motion = ResidualMotion { x: self.x, y: self.y, width: self.width, height: self.height };
        match side {
            0 => motion.fold_offset((first, second), left),
            1 => motion.fold_height(first, left),
            2 => motion.fold_width(first, left),
            _ => {}
        }
        Self::of(motion, self.starts)
    }
}

control_calls! {
    fn loom_residual_motion(fx:f64, fy:f64, tx:f64, ty:f64, ow:f64, oh:f64, nw:f64, nh:f64) -> ResidualShift = ResidualShift::default(),
        ResidualMotion::new((fx, fy), (tx, ty), (ow, oh), (nw, nh)).map(|motion| ResidualShift::of(motion, true)).unwrap_or_default();
    fn loom_residual_fold(motion:ResidualShift, side:u8, first:f64, second:f64, left:f64) -> ResidualShift = motion,
        motion.folded(side, first, second, left);
    fn loom_residual_elapsed(begin:f64, now:f64) -> f64 = 0., ResidualMotion::elapsed(begin, now);
    fn loom_residual_disturbs(path:*const u8, length:usize) -> bool = false, lend(path, length, ResidualMotion::disturbs);
    fn loom_clock_bezier(a:f64, b:f64, c:f64, d:f64, progress:f64) -> f64 = 0., clock::bezier(a, b, c, d, progress);
}

#[cfg(test)]
#[test]
fn display_schedule_agrees_with_the_rate_policy() {
    use clock::{FrameClockRegistry, RateMode};
    for screen in [48., 60., 80., 90., 120., 144.] {
        for mode in [RateMode::Auto, RateMode::Native, RateMode::Fixed(40.), RateMode::Fixed(1e-320)] {
            let rate = match mode {
                RateMode::Auto => 0.,
                RateMode::Native => 120.,
                RateMode::Fixed(hz) => hz,
            };
            for flags in 0..16 {
                let (fast, low, scroll, capped) = (flags & 1 != 0, flags & 2 != 0, flags & 4 != 0, flags & 8 != 0);
                for intervals in [&[][..], &[0.], &[1. / 30., 1. / 90.]] {
                    let plan = loom_clock_schedule(screen, 120., 80., mode == RateMode::Auto, rate, capped, 3, fast,
                                                   intervals.as_ptr(), intervals.len(), low, scroll);
                    let top = clock::top_rate(120., screen);
                    let fixed = mode.divisor(f64::from(top));
                    let limit = FrameClockRegistry::rate_limit(intervals.iter().copied());
                    let requested = FrameClockRegistry::request(fast, limit, screen);
                    let native = scroll && fast && !low;
                    let divisor = clock::divisor(screen, 80., fixed, capped, if native { 1 } else { 3 });
                    let pace = clock::paced_rate(divisor, top, requested);
                    let choice = RatePreference::resolve(fast, pace, limit, screen, low);
                    assert_eq!(plan.native_rate, top);
                    assert_eq!(plan.shared, clock::display::rate(intervals, f64::from(screen)));
                    assert_eq!(plan.divisor, if pace.is_some() { divisor } else { 1 });
                    assert_eq!(plan.pace, clock::should_pace(fixed.is_none() && !native, screen, 80., requested, top));
                    assert_eq!(plan.timer, clock::desired_timer_rate(fast, screen, limit, pace));
                    assert_eq!(plan.choice.valid, choice.is_some());
                    if let Some(r) = choice {
                        assert_eq!((plan.choice.minimum, plan.choice.maximum, plan.choice.preferred), (r.minimum, r.maximum, r.preferred));
                    }
                }
            }
        }
    }
}

#[cfg(test)]
#[test]
fn fast_frames_use_the_native_choice() {
    for rate in [48., 60., 80., 120., 144.] {
        for low in [false, true] {
            let choice = loom_clock_schedule(rate, rate, rate, true, 0., false, 1, true, [].as_ptr(), 0, low, false).choice;
            let expected = RatePreference::fast(rate, low);
            assert_eq!(choice.valid, expected.is_some());
            if let Some(fast) = expected {
                assert_eq!([choice.minimum, choice.maximum, choice.preferred], [fast.minimum, fast.maximum, fast.preferred]);
            }
        }
    }
}

#[cfg(test)]
#[test]
fn the_pacer_clamps_the_period_of_a_link() {
    for delta in [f64::NAN, f64::NEG_INFINITY, -1., 0., 1e-4, 1. / 480., 0.004, 1. / 60., 0.1, 0.2, 3., f64::INFINITY] {
        let (mut raw, mut clamped) = (FramePacer::default(), FramePacer::default());
        let period = clock::clamped_frame_period(delta);
        for frame in 0..200 {
            let start = 1. + f64::from(frame) / 120.;
            let work = f64::from(frame % 7) * 0.002;
            let steps = [(&mut raw, delta), (&mut clamped, period)].map(|(pacer, period)| loom_pacer_step(pacer, start, period, start + work, work, 1. / 120.));
            assert_eq!(steps[0], steps[1], "{delta}, {frame}");
            let states = [&raw, &clamped].map(|pacer| format!("{pacer:?}"));
            assert_eq!(states[0], states[1], "{delta}, {frame}");
        }
    }
}

#[cfg(test)]
#[test]
fn a_window_without_links_answers_through_the_border() {
    let mut window = display::Window { rate: 0, ..display::Window::default() };
    let mut links: [display::Link; 0] = [];
    let frame = loom_clock_window(&mut window, links.as_mut_ptr(), 0, 0., 0., false);
    assert_eq!((window.rate, frame.wait, frame.grace), (60, 0., 0.02));
}

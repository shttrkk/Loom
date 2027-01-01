mod menu_panel;
mod navigation;
mod stack;

use super::{Number, guard, lend, lend_optional, lend_written};
use loom_animation_clock::{
    self as clock, display, FramePacer, RatePreference, ResidualCurve, ResidualMotion,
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
struct ResidualTrack {
    path_start: usize,
    path_length: usize,
    begin: f64,
    duration: f64,
    speed: f64,
    first: f64,
    second: f64,
    a: f64,
    b: f64,
    c: f64,
    d: f64,
    residual: bool,
    has_point: bool,
    spring: bool,
    eased: bool,
}

impl Number for ResidualTrack {}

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
    folded: bool,
}

impl ResidualShift {
    fn of(motion: ResidualMotion, starts: bool, folded: bool) -> Self {
        Self {
            x: motion.x,
            y: motion.y,
            width: motion.width,
            height: motion.height,
            starts,
            moves: motion.moves(),
            changes_height: motion.changes_height(),
            changes_width: motion.changes_width(),
            folded,
        }
    }
}

control_calls! {
    fn loom_residual_motion(
        fx:f64, fy:f64, tx:f64, ty:f64, ow:f64, oh:f64, nw:f64, nh:f64,
        now:f64, tracks:*const ResidualTrack, count:usize, paths:*const u8, paths_length:usize
    ) -> ResidualShift = ResidualShift::default(), {
        let Some(mut motion) = ResidualMotion::new((fx, fy), (tx, ty), (ow, oh), (nw, nh)) else {
            return ResidualShift::default();
        };
        let folded = lend_optional(tracks, count, |tracks| {
            lend_optional(paths, paths_length, |paths| {
                let (Some(tracks), Some(paths)) = (tracks, paths) else { return false };
                let Some(decoded) = tracks.iter().map(|track| {
                    let end = track.path_start.checked_add(track.path_length)?;
                    let slice = paths.get(track.path_start..end)?;
                    let path = (!slice.is_empty()).then_some(slice);
                    let curve = if track.spring {
                        ResidualCurve::Spring { mass: track.a, stiffness: track.b, damping: track.c, velocity: track.d }
                    } else if track.eased {
                        ResidualCurve::Bezier(track.a, track.b, track.c, track.d)
                    } else {
                        ResidualCurve::Linear
                    };
                    Some(clock::ResidualTrack {
                        path,
                        residual: track.residual,
                        has_point: track.has_point,
                        first: track.first,
                        second: track.second,
                        begin: track.begin,
                        duration: track.duration,
                        speed: track.speed,
                        curve,
                    })
                }).collect::<Option<Vec<_>>>() else { return false };
                motion.fold_tracks(&decoded, now)
            })
        });
        ResidualShift::of(motion, true, folded)
    };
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

#[cfg(test)]
#[test]
fn residual_motion_folds_tracks_and_guards_boundaries() {
    let mut paths = Vec::new();
    let mut add_path = |bytes: &[u8]| {
        let start = paths.len();
        paths.extend_from_slice(bytes);
        (start, bytes.len())
    };
    let pos = add_path(b"position");
    let height = add_path(b"bounds.size.height");
    let width = add_path(b"bounds.size.width");
    let opacity = add_path(b"opacity");
    let foreign_bounds = add_path(b"bounds.origin");

    let track = |(path_start, path_length), residual, has_point, first, second, begin, duration, speed| ResidualTrack {
        path_start,
        path_length,
        begin,
        duration,
        speed,
        first,
        second,
        a: 0.,
        b: 0.,
        c: 0.,
        d: 0.,
        residual,
        has_point,
        spring: false,
        eased: false,
    };

    let idle = loom_residual_motion(0., 0., 0., 0., 10., 10., 10., 10., 12., std::ptr::null(), 0, std::ptr::null(), 0);
    assert!(!idle.starts && !idle.folded && !idle.moves);

    let plain = loom_residual_motion(4., 10., 4., 30., 10., 10., 10., 10., 12., std::ptr::null(), 0, std::ptr::null(), 0);
    assert!(plain.starts && plain.moves && !plain.folded);
    assert_eq!((plain.x, plain.y), (0., -20.));

    let one = [track(pos, true, true, 8., 12., 10., 4., 1.)];
    let unfolded = loom_residual_motion(0., 0., 0., 10., 10., 10., 10., 10., 11., one.as_ptr(), one.len(), paths.as_ptr(), paths.len());
    assert!(unfolded.starts && !unfolded.folded && unfolded.y == -10.);

    let disturbed = [
        track(pos, true, true, 8., 12., 10., 4., 1.),
        track(height, true, false, 6., 0., 10., 4., 1.),
        track(foreign_bounds, false, false, 0., 0., 10., 4., 1.),
    ];
    let blocked = loom_residual_motion(0., 0., 0., 10., 10., 10., 10., 10., 11., disturbed.as_ptr(), disturbed.len(), paths.as_ptr(), paths.len());
    assert!(blocked.starts && !blocked.folded && blocked.x == 0. && blocked.y == -10. && blocked.height == 0.);

    let ease_out = ResidualTrack {
        a: 0.,
        b: 0.,
        c: 0.58,
        d: 1.,
        eased: true,
        ..track(height, true, false, 10., 0., 10., 2., 1.)
    };
    let spring = ResidualTrack {
        a: 1.,
        b: 100.,
        c: 12.,
        d: 0.,
        spring: true,
        ..track(width, true, false, -20., 0., 10., 2., 1.)
    };
    let combined = [
        track(pos, true, true, 8., 40., 10., 4., 1.),
        ease_out,
        spring,
        track(opacity, false, false, 1., 0., 10., 4., 1.),
        track((0, 0), false, false, 0., 0., 10., 4., 1.),
    ];
    let folded = loom_residual_motion(0., 0., 0., 30., 100., 50., 100., 50., 11., combined.as_ptr(), combined.len(), paths.as_ptr(), paths.len());
    let expected_height = 10. * (1. - clock::bezier(0., 0., 0.58, 1., 0.5));
    let expected_width = -20. * (1. - clock::residual_spring(1., 100., 12., 0., 1.));
    assert!(folded.starts && folded.folded && folded.moves && folded.changes_height && folded.changes_width);
    assert!((folded.x - 6.).abs() <= 1e-12);
    assert!(folded.y.abs() <= 1e-12);
    assert!((folded.height - expected_height).abs() <= 1e-12);
    assert!((folded.width - expected_width).abs() <= 1e-12);

    let cancel = [
        track(pos, true, true, 0., 20., 0., 4., 1.),
        track(pos, true, true, 0., 10., 0., 4., 1.),
    ];
    let settled = loom_residual_motion(0., 0., 0., 30., 10., 10., 10., 10., 11., cancel.as_ptr(), cancel.len(), paths.as_ptr(), paths.len());
    assert!(settled.starts && settled.folded && !settled.moves && !settled.changes_height && !settled.changes_width);

    let bad_offset = [
        track((paths.len(), 1), true, true, 8., 12., 10., 4., 1.),
        track((usize::MAX, 2), true, true, 8., 12., 10., 4., 1.),
    ];
    let safe_bad = loom_residual_motion(0., 0., 0., 10., 10., 10., 10., 10., 11., bad_offset.as_ptr(), bad_offset.len(), paths.as_ptr(), paths.len());
    assert!(safe_bad.starts && !safe_bad.folded && safe_bad.y == -10.);

    let null_tracks = loom_residual_motion(0., 0., 0., 10., 10., 10., 10., 10., 11., std::ptr::null(), 2, paths.as_ptr(), paths.len());
    assert!(null_tracks.starts && !null_tracks.folded && null_tracks.y == -10.);

    let null_paths = loom_residual_motion(0., 0., 0., 10., 10., 10., 10., 10., 11., combined.as_ptr(), combined.len(), std::ptr::null(), 4);
    assert!(null_paths.starts && !null_paths.folded && null_paths.y == -10.);
}

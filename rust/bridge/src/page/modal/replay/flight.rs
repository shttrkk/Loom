use super::{ask, field, open, send, Stage};
use crate::window_modal;
use loom_motion::{Rect, modal::{ModalMorphFrame, ModalMotion, smoothstep}};
use loom_runtime::session::Input::{self, *};
use super::super::{list, number};

const CONTROL: Input<'static> = List(&[Int(40), Int(500), Int(80), Int(30)]);
const MODAL: Input<'static> = List(&[Int(250), Int(200), Int(300), Int(200)]);
const NEXT: Input<'static> = List(&[Int(200), Int(140), Int(400), Int(320)]);
const HOST: Input<'static> = List(&[Int(11), Int(12), Int(13), Int(14), Int(0xffffffcc), Int(0xff), Int(16)]);

fn start<T>(page: &Stage, name: &str, from: Input<'_>, read: impl FnOnce(Input<'_>) -> T) -> T {
    let opening = !matches!(name, "return" | "reverse" | "live" | "scrolled" | "closing" | "landing");
    let viewport = if name == "scrolled" { CONTROL } else { List(&[Int(0), Int(0), Int(800), Int(600)]) };
    let landing = [CONTROL, viewport, List(&[Int(0), Int(0)]), List(&[Int(1), Int(1)])];
    let border = if name == "line" { 2 } else { 0 };
    let corners = if name == "landing" { 15 } else { 5 };
    let style = [Int(18), Int(8), Int(corners), Int(border), Double(0.9), Double(0.26), Bool(!matches!(name, "no-image" | "landing"))];
    ask(page, &[
        Text("flight"), Text("start"), Bool(opening), CONTROL, if name == "empty" { List(&[Int(0); 4]) } else { MODAL },
        from, List(&[Int(300), Int(200)]), List(&[Double(0.5), Double(0.5)]), List(&style),
        if matches!(name, "live" | "scrolled" | "landing") { List(&landing) } else { Null },
        Bool(name == "reduced"), Int(1), if matches!(name, "ca" | "closing" | "landing") { List(&[Int(0), Int(1)]) } else { HOST },
    ], read)
}

fn resize<T>(page: &Stage, modal: Input<'_>, time: f64, read: impl FnOnce(Input<'_>) -> T) -> T {
    ask(page, &[Text("flight"), Text("resize"), modal, List(&[Int(400), Int(320)]), Double(time), Int(1), Double(0.26)], read)
}

fn digest(fields: [f64; 26]) -> String {
    let hash = fields.into_iter().fold(0u64, |h, v| h.wrapping_mul(1000003).wrapping_add((v * 1e6).round() as i64 as u64));
    format!("{hash:016x}")
}

fn recorded(f: ModalMorphFrame) -> String {
    let (r, c, offset) = (f.rect, f.radii, f.landing_offset.unwrap_or_default());
    digest([f.fraction, r.origin.x, r.origin.y, r.width(), r.height(), f.radius,
        c.bottom_left, c.bottom_right, c.top_right, c.top_left, f.shadow_opacity, f.border_width, f.background_opacity,
        f.dim_opacity, f.control_size.width, f.control_size.height, f.control_opacity, f.content_position.x,
        f.content_position.y, f.content_size.width, f.content_size.height, f.content_scale, f.content_opacity,
        offset.x, offset.y, u8::from(f.landing_offset.is_some()) as f64])
}

fn duration(reply: Input<'_>) -> f64 {
    number(field(reply, "duration")).unwrap()
}

fn native(reply: Input<'_>) -> Vec<String> {
    let motion = ModalMotion::transition(Rect::new(40., 500., 80., 30.), Rect::new(250., 200., 300., 200.), true, None);
    let tracks = field(reply, "tracks");
    list(field(reply, "times")).unwrap().iter().enumerate().map(|(i, &time)| {
        let v = |name, j: usize| number(list(list(field(tracks, name)).unwrap()[i]).unwrap()[j]).unwrap();
        let t = number(time).unwrap();
        let (w, h) = (v("bubble.bounds", 0), v("bubble.bounds", 1));
        assert_eq!((w, h), (v("mask.path", 0), v("mask.path", 1)));
        for axis in 0..2 {
            assert_eq!(v("bubble.position", axis), v("shadow.position", axis));
            assert_eq!(v("bubble.bounds", axis), v("shadow.bounds", axis));
            assert_eq!(v("bubble.bounds", axis), v("mask.bounds", axis));
        }
        for j in 0..6 { assert_eq!(v("mask.path", j), v("shadow.shadowPath", j)) }
        assert_eq!((w / 2., h / 2.), (v("control.position", 0), v("control.position", 1)));
        digest([t, v("bubble.position", 0), v("bubble.position", 1) - h, w, h,
            v("mask.path", 2), v("mask.path", 2), v("mask.path", 3), v("mask.path", 4), v("mask.path", 5),
            v("shadow.shadowOpacity", 0), v("bubble.borderWidth", 0), v("bubble.backgroundColor", 0),
            smoothstep(0.1, 1., motion.sample(t).1), v("control.bounds", 0), v("control.bounds", 1), v("control.opacity", 0),
            v("content.position", 0), v("content.position", 1), number(field(reply, "width")).unwrap(),
            number(field(reply, "height")).unwrap(), v("content.transform", 0), v("content.opacity", 0), 0., 0., 0.])
    }).collect()
}

#[test]
fn the_page_and_retained_renderer_replay_the_original_flights() {
    let page = open();
    let mut reversed = Vec::new();
    for line in include_str!("flight.txt").lines() {
        let mut words = line.split_whitespace();
        let name = words.next().unwrap();
        let expected = words.next().unwrap();
        let from = if name == "reverse" { List(&reversed) } else { Null };
        let mut hashes = Vec::new();
        let mut seconds = start(&page, name, from, |reply| {
            if name == "reduced" {
                assert!(matches!(field(reply, "accepted"), Bool(false)));
                assert_eq!(expected, "refused");
                return 0.;
            }
            if name == "ca" { hashes = native(reply) }
            duration(reply)
        });
        if name == "reduced" { continue }
        let mut generation = 1;
        if name != "ca" {
            let surface = window_modal(page.id, 11, 0.).unwrap();
            if let Ok(percent) = name.parse::<u32>() {
                for step in 0..=percent / 10 {
                    hashes.push(recorded(surface.frame(seconds * (step as f64 / 10.)).unwrap()));
                }
                seconds = resize(&page, NEXT, seconds * (percent as f64 / 100.), duration);
                generation += 1;
            }
            let surface = window_modal(page.id, 11, 0.).unwrap();
            for step in 0..=10 {
                let frame = surface.frame(seconds * (step as f64 / 10.)).unwrap();
                hashes.push(recorded(frame));
                if name == "interrupt" && step == 3 {
                    reversed = ask(&page, &[Text("flight"), Text("cancel")], |reply| {
                        assert!(matches!(field(reply, "restore"), Bool(true)));
                        list(field(reply, "frame")).unwrap().iter().map(|&v| Double(number(v).unwrap())).collect()
                    });
                    break;
                }
            }
        }
        if name != "interrupt" { send(&page, &[Text("flight"), Text("end"), Int(generation)]) }
        assert_eq!(seconds, expected.parse::<f64>().unwrap(), "{name}");
        assert_eq!(hashes, words.collect::<Vec<_>>(), "{name}");
    }
}

#[test]
fn only_the_animation_in_play_ends_an_opening_and_only_an_opening_is_retargeted() {
    let page = open();
    fn refused(v: Input<'_>) { assert!(matches!(field(v, "accepted"), Bool(false))); }
    start(&page, "empty", Null, refused);
    start(&page, "closing", Null, |_| ());
    resize(&page, NEXT, 0.1, refused);
    start(&page, "ca", Null, |v| assert!(duration(v) > 0. && native(v).len() > 2));
    resize(&page, MODAL, 0.1, refused);
    resize(&page, NEXT, 0.1, |v| {
        let positions = list(field(field(v, "tracks"), "bubble.bounds")).unwrap();
        assert!(positions.len() > 2);
        assert!(matches!(positions.last(), Some(List([Double(400.), Double(320.)]))));
    });
    ask(&page, &[Text("flight"), Text("end"), Int(1)], refused);
    ask(&page, &[Text("flight"), Text("end"), Int(2)], |v| {
        for name in ["accepted", "restore", "show", "remove"] { assert!(matches!(field(v, name), Bool(true))) }
    });
    resize(&page, MODAL, 0.1, refused);
    ask(&page, &[Text("flight"), Text("cancel")], |v| assert!(matches!(field(v, "restore"), Bool(false))));
}

#[test]
fn the_live_return_has_a_dim_track_and_moves_the_layer_without_a_picture() {
    let page = open();
    start(&page, "landing", Null, |reply| {
        let tracks = field(reply, "tracks");
        for name in ["control.position", "control.opacity", "control.bounds", "mask.path", "mask.bounds"] {
            assert!(matches!(field(tracks, name), Null), "{name}");
        }
        let column = |name| list(field(tracks, name)).unwrap();
        let dim = column("dim.backgroundColor");
        assert!(matches!(dim.first(), Some(List([Double(1.)]))));
        assert!(matches!(dim.last(), Some(List([Double(0.)]))));
        assert!(matches!(column("landing.position").last(), Some(List([Double(0.), Double(0.)]))));
        for (&radius, &path) in column("bubble.cornerRadius").iter().zip(column("shadow.shadowPath")) {
            assert_eq!(number(list(radius).unwrap()[0]), number(list(path).unwrap()[2]));
        }
    });
}

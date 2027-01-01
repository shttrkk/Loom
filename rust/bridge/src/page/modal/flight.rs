use super::{Input, LivePage, integer, list, number, reply};
use super::super::{PageHandle, find};
use Input::{Bool, Double, Int, List, Null, Text};
use loom_motion::{Point, Rect, Size, modal::{self, Corners, Landing, ModalMorphFrame, ModalMorphPlayer, ModalMorphStyle, PlayerConfig, Stop}};
use std::sync::{Arc, Mutex};

#[derive(Clone, Copy, PartialEq)]
pub enum ModalSurface {
    Content,
    Control,
    Landing,
    Dim,
}

#[derive(Clone)]
pub struct WindowModal {
    pub surface: ModalSurface,
    pub background: u32,
    pub border: u32,
    pub blur: f64,
    pub end: f64,
    pub origin: Point,
    player: Arc<Mutex<ModalMorphPlayer>>,
}

impl WindowModal {
    pub fn frame(&self, time: f64) -> Option<ModalMorphFrame> {
        self.player.lock().ok()?.present(time)
    }
}

#[derive(Clone, Copy)]
struct Native {
    anchor: Point,
    picture: bool,
}

pub struct Flight {
    player: Arc<Mutex<ModalMorphPlayer>>,
    views: [u64; 4],
    background: u32,
    border: u32,
    blur: f64,
    modal: Rect,
    native: Option<Native>,
    duration: f64,
}

pub fn window_modal(id: u64, view: u64, time: f64) -> Option<WindowModal> {
    let handle = find::<PageHandle>(id)?;
    let guard = handle.try_lock().ok()?;
    let flight = guard.as_ref()?.modal_flight.as_ref()?;
    let surfaces = [ModalSurface::Content, ModalSurface::Control, ModalSurface::Landing, ModalSurface::Dim];
    let surface = surfaces[flight.views.iter().position(|&v| v != 0 && v == view)?];
    let begin = flight.player.lock().ok()?.begin(time);
    Some(WindowModal {
        surface, background: flight.background, border: flight.border, blur: flight.blur,
        end: begin + flight.duration, origin: flight.modal.origin, player: flight.player.clone(),
    })
}

fn rect(value: Input<'_>) -> Option<Rect> {
    let &[x, y, w, h] = list(value)? else { return None };
    Some(Rect::new(number(x)?, number(y)?, number(w)?, number(h)?))
}

fn point(value: Input<'_>) -> Option<Point> {
    let &[x, y] = list(value)? else { return None };
    Some(Point { x: number(x)?, y: number(y)? })
}

fn size(value: Input<'_>) -> Option<Size> {
    let Point { x, y } = point(value)?;
    Some(Size { width: x, height: y })
}

fn coords(r: Rect) -> [Input<'static>; 4] {
    [r.origin.x, r.origin.y, r.width(), r.height()].map(Double)
}

fn refused() -> Option<Vec<u8>> {
    reply(&[("accepted", Bool(false))])
}

pub(super) fn request(live: &mut LivePage, args: &[Input<'_>]) -> Option<Vec<u8>> {
    match *args {
        [Text("start"), Bool(opening), control, modal, start, content, anchor, List([radius, control_radius, corners, line, alpha, shadow, Bool(image)]),
            landing, Bool(reduced), scale, host] => {
            let landing = match landing {
                Null => None,
                List([frame, viewport, origin, unit]) => Some(Landing {
                    origin: point(*origin)?, unit: point(*unit)?, ..Landing::new(rect(*frame)?, rect(*viewport)?)
                }),
                _ => return None,
            };
            let (views, background, border, blur) = match host {
                List([_, _]) => ([0; 4], 0, 0, 0.),
                List([content, picture, source, dim, bg, ink, blur]) => (
                    [integer(*content)?, integer(*picture)?, integer(*source)?, integer(*dim)?],
                    integer(*bg)?, integer(*ink)?, number(*blur)?,
                ),
                _ => return None,
            };
            let style = ModalMorphStyle {
                corner_radius: number(*radius)?, control_corner_radius: number(*control_radius)?,
                control_corners: Corners::mask(integer(*corners)?), border_width: number(*line)?,
                background_alpha: Some(number(*alpha)?), shadow_opacity: number(*shadow)?, has_control: *image,
            };
            let modal = rect(modal)?;
            let native = point(host).map(|anchor| Native { anchor, picture: *image });
            let config = PlayerConfig {
                opening, control: rect(control)?, modal, size: size(content)?, anchor: point(anchor)?, style, landing,
                starting: match start { Null => None, _ => Some(rect(start)?) }, reduced, keyframes: native.is_some(),
            };
            let Some(mut player) = ModalMorphPlayer::new(config) else { return refused() };
            let track = player.track(number(scale)?, if native.is_some() { 181 } else { 1 })?;
            let duration = track.duration;
            let response = plan(track, native)?;
            live.modal_flight = Some(Box::new(Flight {
                player: Arc::new(Mutex::new(player)), views, background, border, blur, modal, native, duration,
            }));
            Some(response)
        }
        [Text("resize"), modal, content, now, scale, shadow] => {
            let flight = live.modal_flight.as_mut()?;
            let modal = rect(modal)?;
            let mut player = flight.player.lock().ok()?;
            player.set_shadow_opacity(number(shadow)?);
            let Some(track) = player.retarget(modal, size(content)?, number(now)?, number(scale)?, if flight.native.is_some() { 181 } else { 1 }) else {
                return refused();
            };
            flight.modal = modal;
            flight.duration = track.duration;
            plan(track, flight.native)
        }
        [Text("cancel")] | [Text("end"), _] => {
            let flight = live.modal_flight.as_ref()?;
            let mut player = flight.player.lock().ok()?;
            let frame = player.presented_opening_frame().map(coords);
            let mut hold = false;
            let finish = if let [_, generation] = args {
                let (stop, finish) = player.end(integer(*generation)?);
                if stop == Stop::Outdated { return refused() }
                hold = stop == Stop::Waits;
                finish
            } else {
                player.cancel()
            };
            reply(&[
                ("accepted", Bool(true)), ("frame", frame.as_ref().map_or(Null, |v| List(v))),
                ("hold", Bool(hold)),
                ("restore", Bool(finish.is_some())), ("show", Bool(finish.is_some_and(|f| f.shows_modal))),
                ("remove", Bool(finish.is_some_and(|f| f.removes_bubble))),
            ])
        }
        [Text("point"), location, Bool(clip)] => {
            let flight = live.modal_flight.as_ref()?;
            let f = flight.player.lock().ok()?.presented();
            let p = point(location)?;
            let (x, y) = (p.x + flight.modal.origin.x - f.rect.origin.x, p.y + flight.modal.origin.y - f.rect.origin.y);
            let scale = f.content_scale;
            let (w, h) = (f.rect.width(), f.rect.height());
            if scale <= 0. || clip && (f.content_opacity <= 0. || x < 0. || x >= w || y < 0. || y >= h) {
                return refused();
            }
            if clip {
                for (dx, dy, r) in [(x, y, f.radii.top_left), (w - x, y, f.radii.top_right),
                    (x, h - y, f.radii.bottom_left), (w - x, h - y, f.radii.bottom_right)] {
                    if dx < r && dy < r && (r - dx).hypot(r - dy) > r { return refused(); }
                }
            }
            let local = [(x - f.content_position.x) / scale + f.content_size.width / 2.,
                (y - f.content_position.y) / scale + f.content_size.height / 2.].map(Double);
            reply(&[("point", List(&local))])
        }
        [Text("bounds"), bounds, layer, anchor, List([a, b, c, d, x, y])] => {
            let t = [number(*a)?, number(*b)?, number(*c)?, number(*d)?, number(*x)?, number(*y)?];
            let shown = modal::displayed_bounds(rect(bounds)?, size(layer)?, point(anchor)?, t);
            reply(&[("frame", List(&coords(shown)))])
        }
        _ => None,
    }
}

fn plan(track: modal::Track<impl Iterator<Item = ModalMorphFrame>>, native: Option<Native>) -> Option<Vec<u8>> {
    let descriptor = [
        ("accepted", Bool(true)), ("duration", Double(track.duration)), ("generation", Int(track.generation as i64)),
    ];
    let Some(Native { anchor, picture }) = native else { return reply(&descriptor) };
    let frames: Vec<_> = track.frames.collect();
    let first = *frames.first()?;
    let times: Vec<_> = frames.iter().map(|f| Double(f.fraction)).collect();
    let mut tracks = Vec::new();
    let mut add = |name, values: &dyn Fn(&ModalMorphFrame) -> Vec<f64>| {
        let column: Vec<Vec<_>> = frames.iter().map(|f| values(f).into_iter().map(Double).collect()).collect();
        tracks.push((name, column));
    };
    add("bubble.position", &|f| vec![f.position(anchor).x, f.position(anchor).y]);
    add("bubble.bounds", &|f| vec![f.rect.width(), f.rect.height()]);
    add("bubble.borderWidth", &|f| vec![f.border_width]);
    add("bubble.backgroundColor", &|f| vec![f.background_opacity]);
    add("shadow.shadowOpacity", &|f| vec![f.shadow_opacity]);
    if first.control_corners == Corners::mask(15) {
        add("bubble.cornerRadius", &|f| vec![f.radius]);
        add("shadow.shadowPath", &|f| vec![f.rect.width(), f.rect.height(), f.radius]);
    } else {
        add("mask.path", &|f| {
            let r = f.radii;
            vec![f.rect.width(), f.rect.height(), r.bottom_left, r.bottom_right, r.top_right, r.top_left]
        });
    }
    add("content.position", &|f| vec![f.content_position.x, f.content_position.y]);
    add("content.opacity", &|f| vec![f.content_opacity]);
    add("content.transform", &|f| vec![f.content_scale]);
    if picture {
        add("control.position", &|f| vec![f.control_position().x, f.control_position().y]);
        add("control.bounds", &|f| vec![f.control_size.width, f.control_size.height]);
        add("control.opacity", &|f| vec![f.control_opacity]);
    }
    if first.landing_offset.is_some() {
        add("landing.position", &|f| {
            let offset = f.landing_offset.unwrap_or_default();
            vec![offset.x, offset.y]
        });
        add("dim.backgroundColor", &|f| vec![f.dim_opacity]);
    }
    let columns: Vec<Vec<_>> = tracks.iter().map(|(_, values)| values.iter().map(|row| List(row)).collect()).collect();
    let mut fields = Vec::new();
    for ((name, _), values) in tracks.iter().zip(&columns) {
        fields.push((*name, List(values)));
        match *name {
            "bubble.position" => fields.push(("shadow.position", List(values))),
            "bubble.bounds" => {
                fields.push(("shadow.bounds", List(values)));
                if first.control_corners != Corners::mask(15) { fields.push(("mask.bounds", List(values))); }
            }
            "mask.path" => fields.push(("shadow.shadowPath", List(values))),
            _ => {}
        }
    }
    let mut result = descriptor.to_vec();
    result.extend([
        ("times", List(&times)), ("tracks", Input::Record(&fields)),
        ("width", Double(first.content_size.width)), ("height", Double(first.content_size.height)),
    ]);
    reply(&result)
}

use super::{LivePage, frame::Writer, input::{integer, number}};
use loom_runtime::{
    controls::{
        Point, capture_hint,
        pointer_lock::{self, BeginLock, Capture, EventKind, Phase, PointerLock},
    },
    identity::InstanceId,
    session::Input,
};

#[derive(Default)]
struct HostCapture {
    locked: bool,
    delta: (f64, f64),
    unlock: bool,
}

impl Capture for HostCapture {
    fn lock(&mut self) -> bool {
        self.locked = true;
        true
    }

    fn is_locked(&self) -> bool {
        self.locked
    }

    fn take_move(&mut self) -> (f64, f64) {
        std::mem::take(&mut self.delta)
    }

    fn unlock(&mut self) {
        self.locked = false;
        self.unlock = true;
    }
}

pub(super) struct LiveLock {
    target: InstanceId,
    lock: PointerLock<HostCapture>,
}

fn opt_text<'a>(input: Input<'a>) -> Option<Option<&'a str>> {
    match input {
        Input::Null => Some(None),
        Input::Text(s) => Some(Some(s)),
        _ => None,
    }
}

fn opt_number(input: Input<'_>) -> Option<Option<f64>> {
    match input {
        Input::Null => Some(None),
        other => Some(Some(number(other)?)),
    }
}

pub(super) fn query(live: &mut LivePage, args: &[Input<'_>], w: &mut Writer) -> Option<()> {
    match *args {
        [Input::Text("canBegin"), x, y, width, height, modifiers, Input::Bool(active), Input::Bool(modal), Input::Bool(already), screen_hint, fallback] => {
            let (x, y, width, height) = (number(x)?, number(y)?, number(width)?, number(height)?);
            let modifiers: u32 = integer(modifiers)?;
            let hint = pointer_lock::resolved_capture_hint(opt_text(screen_hint)?, opt_text(fallback)?);
            let ok = pointer_lock::can_begin_lock(&BeginLock {
                look_handlers: live.page.has_look_handlers().ok()?,
                already_locked: already,
                kind: EventKind::PrimaryDown,
                has_capture_hint: hint.is_some(),
                has_disallowed_modifier: modifiers & 14 != 0,
                same_window: true,
                is_key_window: true,
                app_active: &|| active,
                has_modal: &|| modal,
                playback_active: true,
                visible: &|| true,
                contains_point: &|| x >= 0. && y >= 0. && x < width && y < height,
            }) && live.page.look_target_at(Point { x, y }).ok()?.is_some();
            w.byte(u8::from(ok))?;
        }
        [Input::Text("valid"), Input::Bool(is_locked)] => {
            let valid = is_locked
                && live
                    .pointer_lock
                    .as_ref()
                    .is_some_and(|held| held.lock.is_held() && live.page.look_target_valid(held.target).unwrap_or(false));
            w.byte(u8::from(valid))?;
        }
        [Input::Text("start"), x, y] => {
            if let Some(held) = &mut live.pointer_lock {
                held.lock.start(Point { x: number(x)?, y: number(y)? });
            }
            w.byte(1)?;
        }
        [Input::Text("hint"), screen_hint, fallback, start_override, time, width] => {
            let start = live
                .pointer_lock
                .as_ref()
                .map(|held| held.lock.started_at())
                .or(opt_number(start_override)?);
            let fallback = live.pointer_lock.as_ref().and(opt_text(fallback)?);
            let time = number(time)?;
            let width = number(width)?;
            if let Some((text, elapsed)) = pointer_lock::shown_hint(start, opt_text(screen_hint)?, fallback, time) {
                w.byte(1)?;
                w.string(text)?;
                w.floats(&[elapsed])?;
                if capture_hint::can_show(Some(text), width) {
                    w.byte(1)?;
                    w.floats(&[capture_hint::opacity(elapsed), capture_hint::next_frame_delay(elapsed)])?;
                } else {
                    w.byte(0)?;
                }
            } else {
                w.byte(0)?;
            }
        }
        _ => return None,
    }
    Some(())
}

pub(super) fn step(live: &mut LivePage, args: &[Input<'_>]) -> Option<(Vec<u8>, bool)> {
    let mut w = Writer(Vec::new());
    let mut ran = false;
    match *args {
        [Input::Text("begin"), x, y, time, scale] => {
            let point = Point { x: number(x)?, y: number(y)? };
            let Some(target) = live.page.look_target_at(point).ok()? else {
                w.byte(0)?;
                return Some((w.0, false));
            };
            let (lock, look) = PointerLock::begin(HostCapture::default(), point, number(time)?, number(scale)?.max(0.01)).ok()?;
            live.pointer_lock = Some(LiveLock { target: target.target, lock });
            ran = live.page.perform_look(target.target, look, &mut live.metrics).unwrap_or(false);
            w.byte(1)?;
        }
        [Input::Text("frame"), scale, Input::Bool(host_valid), Input::Bool(is_locked), dx, dy] => {
            let Some(mut held) = live.pointer_lock.take() else {
                w.byte(1)?;
                return Some((w.0, false));
            };
            held.lock.capture.locked = is_locked;
            held.lock.capture.delta = (number(dx)?, number(dy)?);
            held.lock.capture.unlock = false;
            let valid = host_valid && live.page.look_target_valid(held.target).unwrap_or(false);
            let frame = held.lock.frame(number(scale)?.max(0.01), valid);
            if let Some(look) = frame.look {
                ran = live.page.perform_look(held.target, look, &mut live.metrics).unwrap_or(false);
            }
            let unlock = held.lock.capture.unlock;
            if !frame.ended {
                live.pointer_lock = Some(held);
            }
            w.byte(u8::from(frame.ended) | (u8::from(unlock) << 1))?;
        }
        [Input::Text("route"), kind, x, y, button, Input::Bool(is_locked), dx, dy] => {
            let Some(mut held) = live.pointer_lock.take() else {
                w.byte(0)?;
                return Some((w.0, false));
            };
            let kind: u32 = integer(kind)?;
            let button: u32 = integer(button)?;
            let (dx, dy) = (number(dx)?, number(dy)?);
            held.lock.capture.locked = is_locked;
            held.lock.capture.delta = (dx, dy);
            held.lock.capture.unlock = false;
            let phase = match kind {
                0 => Some(Phase::Moved),
                1 => Some(Phase::Down),
                2 => Some(Phase::Up),
                _ => None,
            };
            let Some(phase) = phase else {
                live.pointer_lock = Some(held);
                w.byte(0)?;
                return Some((w.0, false));
            };
            let routed = held.lock.route(phase, button == 1, Point { x: number(x)?, y: number(y)? });
            if let Some(look) = routed.released {
                ran = live.page.perform_look(held.target, look, &mut live.metrics).unwrap_or(false);
            }
            let ended = !held.lock.is_held();
            let unlock = held.lock.capture.unlock;
            if !ended {
                live.pointer_lock = Some(held);
            }
            let flags = u8::from(routed.point.is_some())
                | (u8::from(routed.redraw) << 1)
                | (u8::from(ended) << 2)
                | (u8::from(unlock) << 3);
            w.byte(flags)?;
            if let Some(point) = routed.point {
                w.floats(&[point.x, point.y])?;
            }
        }
        [Input::Text("key"), Input::Text(name), modifiers, Input::Bool(is_locked), dx, dy] => {
            let Some(mut held) = live.pointer_lock.take() else {
                w.byte(0)?;
                return Some((w.0, false));
            };
            let (dx, dy) = (number(dx)?, number(dy)?);
            held.lock.capture.locked = is_locked;
            held.lock.capture.delta = (dx, dy);
            held.lock.capture.unlock = false;
            let modifiers: u32 = integer(modifiers)?;
            if let Some(out) = held.lock.takes_key(name, modifiers) {
                if let Some(look) = out.released {
                    ran = live.page.perform_look(held.target, look, &mut live.metrics).unwrap_or(false);
                }
                let flags = 1 | (u8::from(out.forward) << 1) | (u8::from(held.lock.capture.unlock) << 2);
                w.byte(flags)?;
            } else {
                if dx != 0. || dy != 0. {
                    let _ = held.lock.route(Phase::Moved, false, Point { x: 0., y: 0. });
                }
                live.pointer_lock = Some(held);
                w.byte(0)?;
            }
        }
        [Input::Text("release"), Input::Bool(is_locked), dx, dy] => {
            let Some(mut held) = live.pointer_lock.take() else {
                w.byte(0)?;
                return Some((w.0, false));
            };
            held.lock.capture.locked = is_locked;
            held.lock.capture.delta = (number(dx)?, number(dy)?);
            held.lock.capture.unlock = false;
            if let Some(look) = held.lock.release() {
                ran = live.page.perform_look(held.target, look, &mut live.metrics).unwrap_or(false);
            }
            w.byte(u8::from(held.lock.capture.unlock))?;
        }
        _ => return None,
    }
    Some((w.0, ran))
}

#[cfg(test)]
mod tests {
    use super::super::{Output, motion_tests, queries::query, step};
    use loom_runtime::session::Input;

    fn b(on: bool) -> Vec<u8> {
        vec![if on { 2 } else { 1 }]
    }

    fn int(n: usize) -> Vec<u8> {
        [&[3][..], &n.to_le_bytes()].concat()
    }

    fn num(n: f64) -> Vec<u8> {
        [&[4][..], &n.to_le_bytes()].concat()
    }

    fn text(s: &str) -> Vec<u8> {
        [&[5][..], &(s.len() as u32).to_le_bytes(), s.as_bytes()].concat()
    }

    fn list(items: &[Vec<u8>]) -> Vec<u8> {
        [&[6][..], &(items.len() as u32).to_le_bytes(), &items.concat()].concat()
    }

    fn call(page: u64, args: &[Vec<u8>]) -> Option<Vec<u8>> {
        let answer = step(page, Some(&[b"LPS1LPI1".to_vec(), list(args)].concat()), Output::Advance);
        let bytes = (answer.state == crate::DONE).then(|| crate::find::<Vec<u8>>(answer.id).unwrap().to_vec());
        crate::free(answer.id);
        bytes
    }

    fn read_text(bytes: &[u8]) -> String {
        assert_eq!(bytes[0], 5);
        let len = u32::from_le_bytes(bytes[1..5].try_into().unwrap()) as usize;
        String::from_utf8(bytes[5..5 + len].to_vec()).unwrap()
    }

    #[test]
    fn pointer_lock_scales_per_page_and_releases_on_escape() {
        let source = r#"
            state log = ""
            Rect().frame(width: 200, height: 150).onLook { log = "\(log)\(dx) \(dy) \(locked);" }
        "#;
        let hi = motion_tests::test_page(source);
        let lo = motion_tests::test_page(source);
        assert_eq!(
            query(
                hi,
                &[
                    Input::Text("lookLock"), Input::Text("canBegin"), Input::Double(50.), Input::Double(50.),
                    Input::Double(200.), Input::Double(200.), Input::Int(0), Input::Bool(true), Input::Bool(false),
                    Input::Bool(false), Input::Null, Input::Text("Esc"),
                ],
            ),
            Some(vec![1]),
        );
        let begin = call(hi, &[text("lookLock"), text("begin"), num(50.), num(50.), num(0.), num(2.)]).unwrap();
        assert_eq!(begin.last().copied(), Some(1));
        assert_eq!(
            query(hi, &[Input::Text("lookLock"), Input::Text("valid"), Input::Bool(true)]),
            Some(vec![1]),
        );
        let moved = call(
            hi,
            &[text("lookLock"), text("route"), int(0), num(80.), num(80.), int(0), b(true), num(20.), num(-6.)],
        )
        .unwrap();
        assert_eq!(moved.last().copied().unwrap() & 2, 2);
        let key = call(
            hi,
            &[text("lookLock"), text("key"), text("escape"), int(0), b(true), num(0.), num(0.)],
        )
        .unwrap();
        assert_eq!(key.last().copied(), Some(7));
        assert_eq!(read_text(&call(hi, &[text("read"), int(0)]).unwrap()), "0 0 true;10 -3 false;");
        assert!(crate::free(hi));
        assert!(crate::free(lo));
    }

    #[test]
    fn drop_shield_in_scrolls_respects_flag() {
        let source = r#"
            ScrollView {
                Rect().frame(width: 80, height: 40).aboveNatives().onDrop { emit("drop", files) }
            }.frame(width: 100, height: 100)
        "#;
        let page = motion_tests::test_page(source);
        let shield = |in_scrolls: bool| {
            query(
                page,
                &[
                    Input::Text("dropShield"), Input::Double(0.), Input::Double(0.), Input::Double(100.),
                    Input::Double(100.), Input::Bool(in_scrolls),
                ],
            )
            .unwrap()
        };
        assert_eq!(shield(false), Vec::<u8>::new());
        assert_eq!(shield(true).first().copied(), Some(7));
        assert!(crate::free(page));

        let raised = motion_tests::test_page(r#"
            state cards = false
            ZStack {
                Media("list").fillWidth().fillHeight()
                ZStack { if cards { Rect().frame(width: 40, height: 20).onDropHover { emit("card", hovering) } } }
                    .fillWidth().fillHeight().hitThrough().aboveNatives().onDropHover { emit("zone", hovering) }
            }.frame(width: 80, height: 80)
        "#);
        let reply = query(
            raised,
            &[
                Input::Text("dropShield"), Input::Double(0.), Input::Double(0.), Input::Double(80.),
                Input::Double(80.), Input::Bool(false),
            ],
        )
        .unwrap();
        assert_eq!(reply.first().copied(), Some(7));
        assert!(crate::free(raised));
    }
}

use super::{LoomPageTrack, ModalSurface, Plan, Rc, Track, Window, group};
use loom_render::motion::{Point, modal::ModalMorphFrame};
use super::super::{corners, rect};
use gpui::{BoxShadow, Hsla, px};

pub(super) struct Pose {
    pub offset: [f64; 2],
    pub zoom: [f64; 2],
    pub alpha: f64,
    pub clip: Option<group::Transform>,
}

impl Track {
    pub(super) fn modal_pose(&self, time: f64, scale: f64) -> Option<Pose> {
        let flight = self.modal.as_ref()?;
        let spec = self.spec;
        let f = flight.frame(spec.time + (time - self.anchor))?;
        Pose::sample(spec, flight.surface, flight.origin, f, scale)
    }
}

impl Pose {
    fn sample(spec: LoomPageTrack, surface: ModalSurface, origin: Point, f: ModalMorphFrame, scale: f64) -> Option<Self> {
        let mut pose = Pose { offset: [0.; 2], zoom: [1.; 2], alpha: 1., clip: None };
        match surface {
            ModalSurface::Dim => pose.alpha = f.dim_opacity,
            ModalSurface::Landing => {
                let p = f.landing_offset?;
                pose.offset = [p.x, p.y];
            }
            surface => {
                let r = f.rect;
                let left = spec.shape_x + r.origin.x - origin.x;
                let top = spec.shape_y + r.origin.y - origin.y;
                let (w, h) = (spec.shape_width, spec.shape_height);
                if w <= 0. || h <= 0. { return None; }
                let center = if surface == ModalSurface::Control {
                    pose.zoom = [f.control_size.width / w, f.control_size.height / h];
                    pose.alpha = f.control_opacity;
                    f.control_position()
                } else {
                    pose.zoom = [f.content_scale; 2];
                    pose.alpha = f.content_opacity;
                    f.content_position
                };
                let [zx, zy] = pose.zoom;
                let x = left + center.x - (spec.shape_x + w / 2.) * zx;
                let y = top + center.y - (spec.shape_y + h / 2.) * zy;
                pose.offset = [x, y];
                let c = f.radii;
                pose.clip = Some(group::Transform {
                    rect: [(left - x) / zx, (top - y) / zy, r.width() / zx, r.height() / zy].map(|v| (v * scale) as f32),
                    corners: Some([c.bottom_left, c.bottom_right, c.top_left, c.top_right].map(|v| (v * scale) as f32)),
                    ..Default::default()
                });
            }
        }
        Some(pose)
    }
}

impl Plan {
    pub(super) fn modal_edge(&self, before: u16, after: u16, time: f64, batch: &mut Option<gpui::BackdropEffect>, window: &mut Window) {
        if before == after { return; }
        for (index, track) in self.tracks.iter().enumerate() {
            let Some(flight) = &track.modal else { continue };
            if flight.surface != ModalSurface::Content { continue; }
            let spec = track.spec;
            let mut mask = 1 << index;
            for (i, other) in self.tracks.iter().enumerate() {
                if other.spec.layer == spec.layer && other.modal.as_ref().is_some_and(|m| m.surface == ModalSurface::Control) {
                    mask |= 1 << i;
                }
            }
            if (before & mask == 0) == (after & mask == 0) { continue; }
            let Some(f) = flight.frame(spec.time + (time - track.anchor)) else { continue };
            if let Some(effect) = batch.take() { window.paint_backdrop_effect(Rc::new(effect)); }
            let (r, c) = (f.rect, f.radii);
            let area = rect((spec.shape_x + r.origin.x - flight.origin.x) as f32, (spec.shape_y + r.origin.y - flight.origin.y) as f32,
                r.width() as f32, r.height() as f32);
            let radii = corners(c.bottom_left as f32, c.bottom_right as f32, c.top_right as f32, c.top_left as f32);
            let clip = rect(spec.left as f32, spec.top as f32, spec.width as f32, spec.height as f32);
            window.with_content_mask(Some(gpui::ContentMask { bounds: clip }), |window| {
                if before & mask == 0 {
                    if f.shadow_opacity > 0. {
                        window.paint_drop_shadows(area, radii, &[BoxShadow {
                            color: gpui::black().opacity(f.shadow_opacity as f32),
                            offset: gpui::point(px(0.), px(0.)),
                            blur_radius: px(flight.blur as f32), spread_radius: px(0.), inset: false,
                        }]);
                    }
                    window.paint_quad(gpui::quad(area, radii, Hsla::from(gpui::rgba(flight.background)).opacity(f.background_opacity as f32),
                        px(0.), gpui::transparent_black(), gpui::BorderStyle::Solid));
                } else if f.border_width > 0. {
                    window.paint_quad(gpui::quad(area, radii, gpui::transparent_black(), px(f.border_width as f32),
                        gpui::rgba(flight.border), gpui::BorderStyle::Solid));
                }
            });
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use loom_render::motion::{Rect, modal::{Corners, Landing, ModalMorphStyle, ModalMotion, Morph}};

    const PLACE: Rect = Rect::new(250., 200., 300., 200.);
    const CONTROL: Rect = Rect::new(40., 500., 80., 30.);

    fn sample(control: Rect, live: bool) -> Morph {
        Morph {
            control, content_size: PLACE.size, anchor: Point { x: 0.5, y: 0.5 },
            landing: live.then(|| Landing::new(control, control)),
            style: ModalMorphStyle {
                corner_radius: 18., control_corner_radius: 8., control_corners: Corners::mask(1),
                border_width: 2., background_alpha: Some(1.), shadow_opacity: 0.26, has_control: !live,
            },
        }
    }

    fn pose(surface: ModalSurface, f: ModalMorphFrame) -> Pose {
        let size = if surface == ModalSurface::Control { CONTROL.size } else { PLACE.size };
        let spec = LoomPageTrack { shape_x: 250., shape_y: 200., shape_width: size.width, shape_height: size.height, ..Default::default() };
        Pose::sample(spec, surface, PLACE.origin, f, 2.).unwrap()
    }

    #[test]
    fn the_content_fills_every_eighth_and_the_picture_fades_inside_the_same_corners() {
        let motion = ModalMotion::transition(CONTROL, PLACE, true, None);
        for (i, f) in sample(CONTROL, false).frames(&motion, 9).enumerate() {
            let paper = pose(ModalSurface::Content, f);
            let image = pose(ModalSurface::Control, f);
            for (p, bounds) in [(&paper, PLACE), (&image, CONTROL)] {
                let x = (PLACE.min_x() + bounds.width() / 2.) * p.zoom[0] + p.offset[0];
                let y = (PLACE.min_y() + bounds.height() / 2.) * p.zoom[1] + p.offset[1];
                assert!((x - f.rect.mid_x()).abs() < 0.01 && (y - f.rect.mid_y()).abs() < 0.01);
                let cut = p.clip.unwrap();
                assert!((f64::from(cut.rect[2]) * p.zoom[0] - 2. * f.rect.width()).abs() < 0.01);
                assert!((f64::from(cut.rect[3]) * p.zoom[1] - 2. * f.rect.height()).abs() < 0.01);
            }
            assert!(paper.zoom[0] * PLACE.width() + 0.02 >= f.rect.width());
            assert!(paper.zoom[1] * PLACE.height() + 0.02 >= f.rect.height());
            assert_eq!(paper.clip.unwrap().corners, image.clip.unwrap().corners);
            if i == 0 {
                assert_eq!(paper.clip.unwrap().corners, Some([16., 0., 0., 0.]));
                assert_eq!((image.alpha, paper.alpha, f.border_width, f.shadow_opacity), (1., 0., 0., 0.));
            }
            if i == 4 {
                assert!(f.shadow_opacity > 0.2 && (f.border_width - 2.).abs() < 0.01);
            }
            if i == 8 { assert_eq!((image.alpha, paper.alpha), (0., 1.)); }
        }
    }

    #[test]
    fn a_moved_button_receives_the_picture_and_a_scrolled_landing_stays_covered() {
        let target = Rect::new(400., 100., 80., 30.);
        let motion = ModalMotion::transition(target, PLACE, false, None);
        let back = sample(target, false);
        assert!(back.frame(&motion, 0.5).rect.width() < 200.);
        assert_eq!(back.frame(&motion, 1.).rect, target);
        assert_eq!(pose(ModalSurface::Control, back.frame(&motion, 1.)).alpha, 1.);
        let region = Rect::new(10., 20., 50., 50.);
        let live = ModalMotion::transition(region, PLACE, false, None);
        for (i, f) in sample(region, true).frames(&live, 201).enumerate() {
            let landing = pose(ModalSurface::Landing, f);
            if i == 0 { assert_eq!(landing.offset, [400. - 35., 300. - 45.]); }
            if landing.offset[0] > 15. { assert_eq!(f.background_opacity, 1.); }
            assert_eq!(pose(ModalSurface::Dim, f).alpha, f.dim_opacity);
            if i == 200 { assert_eq!(landing.offset, [0., 0.]); }
        }
    }
}

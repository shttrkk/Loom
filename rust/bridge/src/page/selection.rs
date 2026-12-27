use super::{LivePage, frame::Writer, input::*, interaction::scalar};
use loom_runtime::{
    controls::{Point, batch::{Input as Control, TimedInput}},
    identity::InstanceId,
    layout::page::TextSpot,
    model::Value,
    page::Snapshot,
    session::Input,
};
use loom_text_tools::WordPart;
use std::ops::Range;

const GLYPHS: u32 = 10;
const SELECTABLE: u16 = 56;

enum Unit { Character, Word, Paragraph, Whole }

struct Glyph {
    bytes: Range<usize>,
    left: f64,
    right: f64,
    backwards: bool,
}

struct Line {
    start: usize,
    end: usize,
    end_x: f64,
    left: f64,
    width: f64,
    middle: f64,
    y: f64,
    height: f64,
    glyphs: Range<usize>,
}

impl Line {
    fn offset(&self, glyphs: &[Glyph], x: f64, under: bool) -> usize {
        let x = x - self.left;
        let distance = |g: &Glyph| (g.left - x).max(x - g.right);
        let Some(g) = glyphs[self.glyphs.clone()].iter().min_by(|a, b| distance(a).total_cmp(&distance(b))) else {
            return self.start;
        };
        if under || (x * 2. < g.left + g.right) != g.backwards {
            g.bytes.start
        } else {
            g.bytes.end
        }
    }

}

impl Selection {
    fn word(&self, at: usize) -> Range<usize> {
        let i = self.glyphs.partition_point(|g| g.bytes.end <= at);
        let Some(g) = self.glyphs.get(i) else { return at..at };
        let part = |i: usize| {
            let value = &self.text[self.glyphs.get(i)?.bytes.clone()];
            let c = value.chars().next()?;
            Some(WordPart { text: value, letter: c.is_alphabetic() || c.len_utf16() == 2, number: c.is_numeric() })
        };
        let word = |i: usize| part(i).is_some_and(|p| p.is_word(i.checked_sub(1).and_then(part), part(i + 1)));
        if !word(i) {
            return g.bytes.clone();
        }
        let (mut a, mut b) = (i, i);
        while a > 0 && self.glyphs[a - 1].bytes.end == self.glyphs[a].bytes.start && word(a - 1) { a -= 1; }
        while word(b + 1) && self.glyphs[b].bytes.end == self.glyphs[b + 1].bytes.start { b += 1; }
        self.glyphs[a].bytes.start..self.glyphs[b].bytes.end
    }
}

pub(super) struct Selection {
    instance: u32,
    identity: InstanceId,
    text: String,
    lines: Vec<Line>,
    glyphs: Vec<Glyph>,
    unit: Unit,
    anchor: Range<usize>,
    range: Range<usize>,
    press: Option<Point>,
    dragged: bool,
}

fn selectable(s: &Snapshot<'_, '_>, instance: u32) -> Option<(InstanceId, bool)> {
    let item = s.session.instances().get(instance as usize)?;
    let props = item.properties.slice(s.session.properties())?;
    let value = props.iter().rev().find(|p| p.key == SELECTABLE && p.action.is_none())?.value;
    let values = s.session.values();
    values.truth(value).ok()?.then(|| (item.identity, matches!(value, Value::String(id) if values.string(id).ok() == Some("all"))))
}

impl Selection {
    fn read(value: Input<'_>, spot: TextSpot, identity: InstanceId, unit: Unit, at: Point) -> Option<Self> {
        let &[height, line_height, rows] = list(value)? else { return None };
        let height = scalar(height)?;
        let top = spot.inner.y + ((spot.inner.height - height) / 2.).round().max(0.);
        let line_height = scalar(line_height)?;
        let mut lines = Vec::new();
        let mut glyphs = Vec::new();
        for &row in list(rows)? {
            let &[start, end, lead, width, mid, baseline, descent, end_x, parts] = list(row)? else { return None };
            let (start, end) = (integer(start)?, integer(end)?);
            spot.text.get(start..end)?;
            let first = glyphs.len();
            let mut next = start;
            for &part in list(parts)? {
                let &[a, b, left, right, Input::Bool(backwards)] = list(part)? else { return None };
                let bytes = integer(a)?..integer(b)?;
                if bytes.start != next || bytes.is_empty() || bytes.end > end || !spot.text.is_char_boundary(bytes.end) {
                    return None;
                }
                next = bytes.end;
                glyphs.push(Glyph { bytes, left: scalar(left)?, right: scalar(right)?, backwards });
            }
            lines.push(Line {
                start, end, end_x: scalar(end_x)?, left: spot.inner.x + scalar(lead)?, width: scalar(width)?,
                middle: top + scalar(mid)?, y: top + scalar(baseline)? - line_height * 0.88,
                height: line_height + scalar(descent)?.ceil(), glyphs: first..glyphs.len(),
            });
        }
        let mut selection = Self {
            instance: spot.instance, identity, text: spot.text, lines, glyphs, unit,
            anchor: 0..0, range: 0..0, press: Some(at), dragged: false,
        };
        let p = spot.point;
        let line = selection.line(p)?;
        if p.y < top || p.y > top + height || p.x < line.left || p.x > line.left + line.width {
            return None;
        }
        selection.anchor = selection.span(line, p.x);
        selection.range = selection.anchor.clone();
        Some(selection)
    }

    fn line(&self, p: Point) -> Option<&Line> {
        let index = self.lines.windows(2).rposition(|pair| pair[0].middle + pair[1].middle <= 2. * p.y);
        self.lines.get(index.map_or(0, |i| i + 1))
    }

    fn span(&self, line: &Line, x: f64) -> Range<usize> {
        let at = line.offset(&self.glyphs, x, !matches!(self.unit, Unit::Character));
        match self.unit {
            Unit::Character => at..at,
            Unit::Paragraph => {
                if at == self.text.len() { return at..at; }
                if self.text.as_bytes()[at] == b'\n' { return at + 1..at + 1; }
                let a = self.text[..at].rfind('\n').map_or(0, |i| i + 1);
                let b = self.text[at..].find('\n').map_or(self.text.len(), |i| at + i);
                a..b
            }
            Unit::Whole => 0..self.text.len(),
            Unit::Word => self.word(at),
        }
    }

    fn extend(&mut self, p: Point, shift: bool) {
        let Some(line) = self.line(p) else { return };
        let (anchor, reached) = if shift {
            if p.x >= line.left + line.width { return; }
            let at = line.offset(&self.glyphs, p.x, false);
            (&self.range, at..at)
        } else {
            (&self.anchor, self.span(line, p.x))
        };
        self.range = anchor.start.min(reached.start)..anchor.end.max(reached.end);
    }

    fn write(&self, w: &mut Writer, copy: &str) -> Option<()> {
        w.put(b"LPT1")?;
        w.string(copy)?;
        w.u32(self.instance)?;
        let text = self.text.get(self.range.clone())?;
        let start = self.text[..self.range.start].encode_utf16().count();
        w.count(start)?;
        w.count(start + text.encode_utf16().count())?;
        w.string(text)?;
        let mut rects = Vec::new();
        for (i, line) in self.lines.iter().enumerate() {
            let mut spans: Vec<_> = self.glyphs[line.glyphs.clone()].iter()
                .filter(|g| self.range.contains(&g.bytes.start))
                .map(|g| g.left..g.right).collect();
            if spans.is_empty() && self.range.contains(&line.end)
                && self.lines.get(i + 1).is_some_and(|next| next.start > line.end)
            {
                spans.push(line.end_x..line.end_x);
            }
            spans.sort_by(|a, b| a.start.total_cmp(&b.start));
            spans.dedup_by(|next, last| {
                let joins = next.start - last.end < 0.01;
                if joins { last.end = last.end.max(next.end); }
                joins
            });
            for part in spans {
                rects.push([line.left + part.start, line.y, part.end - part.start, line.height]);
            }
        }
        w.count(rects.len())?;
        for rect in rects { w.floats(&rect)?; }
        Some(())
    }
}

pub(super) fn check(selection: &mut Option<Selection>, s: &Snapshot<'_, '_>) {
    if let Some(selected) = selection {
        let valid = selectable(s, selected.instance).is_some_and(|(id, _)| id == selected.identity)
            && s.layout.content(s.session, selected.instance).is_ok_and(|(text, _)| text == selected.text);
        if !valid { *selection = None; }
    }
}

impl LivePage {
    fn press_text(&mut self, index: usize, point: Point, clicks: u32, shift: bool) -> Option<Selection> {
        let spot = self.metrics.presses.get_mut(index).and_then(Option::take);
        if shift && let Some(mut selection) = self.selection.take()
            && (!selection.range.is_empty() || spot.as_ref().is_some_and(|h| h.instance == selection.instance))
        {
            if let Some(local) = self.page.text_point(point, selection.instance) {
                selection.extend(local, true);
            }
            selection.press = None;
            return Some(selection);
        }
        let spot = spot?;
        let (identity, whole) = selectable(&self.page.snapshot().ok()?, spot.instance)?;
        let unit = match clicks {
            0 | 1 => Unit::Character,
            3 => Unit::Paragraph,
            _ if whole => Unit::Whole,
            _ => Unit::Word,
        };
        let mut query = spot.instance.to_le_bytes().to_vec();
        self.metrics.hosted.as_ref()?.asker.ask_with(GLYPHS, &mut query, |answer| {
            packet(answer, |v| Selection::read(v, spot, identity, unit, point))
        })
    }

    pub(super) fn select_text(&mut self, events: &[TimedInput<'_>], modifiers: u32, w: &mut Writer) -> Option<()> {
        let mut copy = String::new();
        let mut index = 0;
        for input in events {
            match input.event {
                Control::ClickPress { point, clicks } => {
                    self.selection = self.press_text(index, point, clicks, modifiers & 1 != 0);
                    index += 1;
                }
                Control::MovePress { point, .. } => {
                    if let Some(s) = &mut self.selection && let Some(start) = s.press
                        && (s.dragged || (point.x - start.x).hypot(point.y - start.y) > 2.)
                        && let Some(local) = self.page.text_point(point, s.instance)
                    {
                        s.dragged = true;
                        s.extend(local, false);
                    }
                }
                Control::Release { .. } | Control::CancelPress => {
                    if let Some(s) = &mut self.selection { s.press = None; }
                }
                Control::Key("c") => {
                    if let Some(s) = &self.selection { copy = s.text.get(s.range.clone())?.to_owned(); }
                }
                _ => {}
            }
        }
        self.metrics.presses.clear();
        if let Some(s) = &self.selection { s.write(w, &copy)?; }
        Some(())
    }
}

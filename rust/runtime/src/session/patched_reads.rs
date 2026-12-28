use super::changes::identical;
use super::{Instance, Turn};
use crate::document::{Document, Instruction};
use crate::hashing::Map;
use crate::model::{ExprId, NodeId, PropertyValue, SlotId, StringId, TableRange, Value};
use crate::values::{DYNAMIC, Error, Result, STRING_BYTES, Values};
use crate::vm::IMAGE_SIZE;
use std::ops::Range;

#[inline]
pub(crate) fn low_bits(n: usize) -> u64 {
    if n >= 64 {
        u64::MAX
    } else {
        (1u64 << n) - 1
    }
}

#[inline]
pub(crate) fn slot_bit(slot: SlotId) -> u64 {
    1u64 << slot.0.min(63)
}

#[derive(Clone, Copy, Debug)]
pub(crate) struct FieldRead {
    pub(crate) local: u8,
    pub(crate) word: u16,
    pub(crate) mask: u64,
}

#[derive(Clone, Copy, Debug, Default)]
pub(crate) struct PropRead {
    pub(crate) whole_locals: u64,
    pub(crate) slots: u64,
    pub(crate) fields_start: u32,
    pub(crate) fields_len: u16,
    pub(crate) alias_of: u8,
    pub(crate) outside: bool,
}

#[derive(Clone, Copy, Debug, Default)]
pub(crate) struct NodeRead {
    pub(crate) whole_locals: u64,
    pub(crate) slots: u64,
    pub(crate) fields_start: u32,
    pub(crate) fields_len: u16,
    pub(crate) unsafe_sub: bool,
    pub(crate) has_watch: bool,
}

#[derive(Debug, Default)]
pub(crate) struct RowFieldReads {
    field_by_id: Map<u32, u32>,
    field_by_name: Map<Box<str>, u32>,
    pub(crate) props: Vec<PropRead>,
    pub(crate) nodes: Vec<NodeRead>,
    fields: Vec<FieldRead>,
}

pub(crate) struct SavedPatched {
    old_start: u32,
    old_end: u32,
    whole_dirty: u64,
    field_dirty: u64,
    words_len: usize,
    slots_start: u8,
    slots_len: u8,
    saved_slots: [(u32, u16); 16],
    saved_extra: Vec<(u32, u16)>,
}

pub(crate) struct PatchedRow<'a> {
    pub(crate) reads: &'a RowFieldReads,
    pub(crate) old_start: u32,
    pub(crate) old_end: u32,
    pub(crate) written_slot_bit: u64,
    pub(crate) whole_dirty: u64,
    pub(crate) field_dirty: u64,
    pub(crate) local_words: [(u32, u16); 64],
    pub(crate) changed_words: Vec<(u16, u64)>,
    pub(crate) kept_new: Vec<Range<u32>>,
}

impl<'a> PatchedRow<'a> {
    pub(crate) fn new(
        reads: &'a RowFieldReads,
        old_start: u32,
        old_end: u32,
        written_slot_bit: u64,
        kept_new: Vec<Range<u32>>,
    ) -> Self {
        Self {
            reads,
            old_start,
            old_end,
            written_slot_bit,
            whole_dirty: 0,
            field_dirty: 0,
            local_words: [(0, 0); 64],
            changed_words: Vec::with_capacity(16),
            kept_new,
        }
    }

    #[inline]
    pub(crate) fn set_clean(&mut self, dst: usize) {
        if dst < 64 {
            let bit = 1u64 << dst;
            self.whole_dirty &= !bit;
            self.field_dirty &= !bit;
        }
    }

    #[inline]
    pub(crate) fn set_whole(&mut self, dst: usize) {
        if dst < 64 {
            let bit = 1u64 << dst;
            self.whole_dirty |= bit;
            self.field_dirty &= !bit;
        }
    }

    #[inline]
    pub(crate) fn set_field(&mut self, dst: usize, range: (u32, u16)) {
        if dst < 64 {
            let bit = 1u64 << dst;
            self.whole_dirty &= !bit;
            self.field_dirty |= bit;
            self.local_words[dst] = range;
        }
    }

    #[inline]
    pub(crate) fn copy_alias(&mut self, dst: usize, src: usize) {
        if dst >= 64 {
            return;
        }
        if src >= 64 {
            self.set_whole(dst);
            return;
        }
        let sbit = 1u64 << src;
        if self.whole_dirty & sbit != 0 {
            self.set_whole(dst);
        } else if self.field_dirty & sbit != 0 {
            self.set_field(dst, self.local_words[src]);
        } else {
            self.set_clean(dst);
        }
    }

    pub(crate) fn save_scope(&self, from: usize, count: usize) -> SavedPatched {
        let start = from.min(64);
        let len = count.min(64 - start);
        let mut saved_slots = [(0, 0); 16];
        let mut saved_extra = Vec::new();
        if len <= 16 {
            saved_slots[..len].copy_from_slice(&self.local_words[start..start + len]);
        } else {
            saved_slots.copy_from_slice(&self.local_words[start..start + 16]);
            saved_extra.extend_from_slice(&self.local_words[start + 16..start + len]);
        }
        SavedPatched {
            old_start: self.old_start,
            old_end: self.old_end,
            whole_dirty: self.whole_dirty,
            field_dirty: self.field_dirty,
            words_len: self.changed_words.len(),
            slots_start: start as u8,
            slots_len: len as u8,
            saved_slots,
            saved_extra,
        }
    }

    pub(crate) fn restore_scope(&mut self, saved: SavedPatched) {
        self.old_start = saved.old_start;
        self.old_end = saved.old_end;
        self.whole_dirty = saved.whole_dirty;
        self.field_dirty = saved.field_dirty;
        self.changed_words.truncate(saved.words_len);
        let start = saved.slots_start as usize;
        let len = saved.slots_len as usize;
        if len <= 16 {
            self.local_words[start..start + len].copy_from_slice(&saved.saved_slots[..len]);
        } else {
            self.local_words[start..start + 16].copy_from_slice(&saved.saved_slots);
            self.local_words[start + 16..start + len].copy_from_slice(&saved.saved_extra);
        }
    }

    #[inline]
    fn fields_dirty(&self, start: u32, len: u16) -> bool {
        let s = start as usize;
        let e = s + len as usize;
        for entry in &self.reads.fields[s..e] {
            if entry.local >= 64 {
                return true;
            }
            let bit = 1u64 << entry.local;
            if self.whole_dirty & bit != 0 {
                return true;
            }
            if self.field_dirty & bit != 0 {
                let (ws, wl) = self.local_words[entry.local as usize];
                let words = &self.changed_words[ws as usize..ws as usize + wl as usize];
                if words
                    .iter()
                    .any(|&(w, m)| w == entry.word && (m & entry.mask) != 0)
                {
                    return true;
                }
            }
        }
        false
    }

    #[inline]
    pub(crate) fn node_dirty(&self, node: NodeId, has_active_watches: bool) -> bool {
        let Some(nr) = self.reads.nodes.get(node.0 as usize) else {
            return true;
        };
        if nr.unsafe_sub
            || (nr.has_watch && has_active_watches)
            || (nr.slots & self.written_slot_bit) != 0
        {
            return true;
        }
        let dirty_locals = self.whole_dirty | self.field_dirty;
        if (nr.whole_locals & dirty_locals) != 0 {
            return true;
        }
        self.fields_dirty(nr.fields_start, nr.fields_len)
    }

    #[inline]
    pub(crate) fn prop_dirty(&self, prop_idx: usize) -> bool {
        let Some(pr) = self.reads.props.get(prop_idx) else {
            return true;
        };
        if pr.outside || (pr.slots & self.written_slot_bit) != 0 {
            return true;
        }
        let dirty_locals = self.whole_dirty | self.field_dirty;
        if (pr.whole_locals & dirty_locals) != 0 {
            return true;
        }
        self.fields_dirty(pr.fields_start, pr.fields_len)
    }
}

fn add_field(map: &mut Vec<FieldRead>, local: u8, word: u16, bit: u64) {
    if bit == 0 {
        return;
    }
    for entry in map.iter_mut() {
        if entry.local == local && entry.word == word {
            entry.mask |= bit;
            return;
        }
    }
    map.push(FieldRead {
        local,
        word,
        mask: bit,
    });
}

fn intern_field(names: &mut Vec<StringId>, by_id: &mut Map<u32, u32>, id: StringId) -> (u16, u64) {
    let pos = *by_id.entry(id.0).or_insert_with(|| {
        let next = names.len() as u32;
        names.push(id);
        next
    });
    let word = (pos / 64).min(u16::MAX as u32) as u16;
    let bit = if pos / 64 > u16::MAX as u32 {
        1u64 << 63
    } else {
        1u64 << (pos % 64)
    };
    (word, bit)
}

fn is_pure_math_host(doc: &Document<'_>, fn_idx: u32) -> bool {
    let Some(&id) = doc.functions.get(fn_idx as usize) else {
        return false;
    };
    matches!(
        doc.constants.string(id),
        Some(
            "motion.ease"
                | "motion.springRemaining"
                | "motion.springImpulse"
                | "motion.springSettle"
                | "motion.springSamples"
        )
    )
}

struct ExprScan<'a, 'd> {
    doc: &'a Document<'d>,
    field_names: Vec<StringId>,
    field_by_id: Map<u32, u32>,
    callee_cache: Vec<Option<(u64, bool)>>,
    callee_visiting: Vec<bool>,
}

impl<'a, 'd> ExprScan<'a, 'd> {
    fn new(doc: &'a Document<'d>) -> Self {
        let count = doc.program.expressions.len();
        Self {
            doc,
            field_names: Vec::new(),
            field_by_id: Map::default(),
            callee_cache: vec![None; count],
            callee_visiting: vec![false; count],
        }
    }

    fn callee_effects(&mut self, expr: ExprId) -> (u64, bool) {
        let idx = expr.0 as usize;
        if idx >= self.callee_cache.len() {
            return (0, true);
        }
        if let Some(cached) = self.callee_cache[idx] {
            return cached;
        }
        if self.callee_visiting[idx] {
            return (0, false);
        }
        self.callee_visiting[idx] = true;
        let mut slots = 0u64;
        let mut outside = false;
        if let Some(code) = self
            .doc
            .program
            .expressions
            .get(idx)
            .and_then(|r| r.slice(&self.doc.program.instructions))
        {
            for op in code {
                match *op {
                    Instruction::Slot(s) => slots |= slot_bit(s),
                    Instruction::Host(f, _) if !is_pure_math_host(self.doc, f) => outside = true,
                    Instruction::Call(IMAGE_SIZE, _) => outside = true,
                    Instruction::Apply(next, _) | Instruction::Each(_, next, _) => {
                        let (ns, no) = self.callee_effects(next);
                        slots |= ns;
                        outside |= no;
                    }
                    _ => {}
                }
            }
        } else {
            outside = true;
        }
        self.callee_visiting[idx] = false;
        self.callee_cache[idx] = Some((slots, outside));
        (slots, outside)
    }

    fn scan_expr(
        &mut self,
        expr: ExprId,
        whole: &mut u64,
        slots: &mut u64,
        outside: &mut bool,
        fmap: &mut Vec<FieldRead>,
        seen: &mut Vec<ExprId>,
    ) {
        if seen.contains(&expr) {
            return;
        }
        seen.push(expr);
        let Some(code) = self
            .doc
            .program
            .expressions
            .get(expr.0 as usize)
            .and_then(|r| r.slice(&self.doc.program.instructions))
        else {
            *outside = true;
            return;
        };
        for (i, op) in code.iter().enumerate() {
            match *op {
                Instruction::Slot(s) => *slots |= slot_bit(s),
                Instruction::Local(k) => {
                    if k >= 64 {
                        *outside = true;
                    } else if let Some(Instruction::Field(f)) = code.get(i + 1) {
                        let (word, bit) =
                            intern_field(&mut self.field_names, &mut self.field_by_id, *f);
                        add_field(fmap, k, word, bit);
                    } else {
                        *whole |= 1u64 << k;
                    }
                }
                Instruction::Store(k) => {
                    if k >= 64 {
                        *outside = true;
                    } else {
                        *whole |= 1u64 << k;
                    }
                }
                Instruction::Host(f, _) if !is_pure_math_host(self.doc, f) => *outside = true,
                Instruction::Call(IMAGE_SIZE, _) => *outside = true,
                Instruction::Apply(callee, _) => {
                    let (cs, co) = self.callee_effects(callee);
                    *slots |= cs;
                    *outside |= co;
                }
                Instruction::Each(_, body, _) => {
                    self.scan_expr(body, whole, slots, outside, fmap, seen);
                }
                _ => {}
            }
        }
    }
}

impl RowFieldReads {
    pub(crate) fn build(doc: &Document<'_>) -> Self {
        let mut scan = ExprScan::new(doc);
        let mut props = Vec::with_capacity(doc.tree.properties.len());
        let mut fields: Vec<FieldRead> = Vec::new();
        let mut fmap: Vec<FieldRead> = Vec::new();
        let mut seen: Vec<ExprId> = Vec::new();

        for prop in &doc.tree.properties {
            fmap.clear();
            let mut whole = 0u64;
            let mut slots = 0u64;
            let mut outside = false;
            let mut alias_of = u8::MAX;
            match prop.value {
                PropertyValue::Expression(expr) => {
                    if let Some(&[Instruction::Local(src)]) = doc
                        .program
                        .expressions
                        .get(expr.0 as usize)
                        .and_then(|r| r.slice(&doc.program.instructions))
                        && src < 64
                    {
                        alias_of = src;
                    }
                    seen.clear();
                    scan.scan_expr(expr, &mut whole, &mut slots, &mut outside, &mut fmap, &mut seen);
                }
                PropertyValue::Binding(s) => {
                    slots |= slot_bit(s);
                }
                PropertyValue::Constant(_) | PropertyValue::Action(_) => {}
            }
            let fields_start = fields.len() as u32;
            fields.extend_from_slice(&fmap);
            let fields_len = fmap.len().min(u16::MAX as usize) as u16;
            if fmap.len() > u16::MAX as usize {
                outside = true;
            }
            props.push(PropRead {
                whole_locals: whole,
                slots,
                fields_start,
                fields_len,
                alias_of,
                outside,
            });
        }

        let node_count = doc.tree.nodes.len();
        let mut nodes = vec![NodeRead::default(); node_count];
        let mut state = vec![0u8; node_count];

        fn visit(
            id: NodeId,
            doc: &Document<'_>,
            props: &[PropRead],
            nodes: &mut [NodeRead],
            fields: &mut Vec<FieldRead>,
            state: &mut [u8],
        ) {
            let idx = id.0 as usize;
            if idx >= nodes.len() || state[idx] == 2 {
                return;
            }
            if state[idx] == 1 {
                nodes[idx].unsafe_sub = true;
                return;
            }
            state[idx] = 1;
            let node = doc.tree.nodes[idx];
            let mut whole = 0u64;
            let mut slots = 0u64;
            let mut unsafe_sub = false;
            let mut has_watch = false;
            let mut fmap: Vec<FieldRead> = Vec::new();

            if let Some(children) = node.children.slice(&doc.tree.children) {
                for &child in children {
                    visit(child, doc, props, nodes, fields, state);
                    if let Some(&cn) = nodes.get(child.0 as usize) {
                        whole |= cn.whole_locals;
                        slots |= cn.slots;
                        unsafe_sub |= cn.unsafe_sub;
                        has_watch |= cn.has_watch;
                        let s = cn.fields_start as usize;
                        let e = s + cn.fields_len as usize;
                        for entry in &fields[s..e] {
                            add_field(&mut fmap, entry.local, entry.word, entry.mask);
                        }
                    } else {
                        unsafe_sub = true;
                    }
                }
            } else {
                unsafe_sub = true;
            }

            if matches!(node.kind, 28 | 16) {
                let keep = low_bits(node.locals as usize);
                whole &= keep;
                fmap.retain(|entry| entry.local < node.locals);
            }

            let p_start = node.properties.start as usize;
            let p_end = p_start + node.properties.count as usize;
            if let Some(raw_props) = doc.tree.properties.get(p_start..p_end) {
                for (off, raw) in raw_props.iter().enumerate() {
                    if raw.key == 276 {
                        has_watch = true;
                    }
                    let pr = props[p_start + off];
                    slots |= pr.slots;
                    unsafe_sub |= pr.outside;
                    let mask_locals = node.kind == 28 || (node.kind == 16 && raw.key == 40);
                    let keep = if mask_locals {
                        low_bits(node.locals as usize)
                    } else {
                        u64::MAX
                    };
                    whole |= pr.whole_locals & keep;
                    let s = pr.fields_start as usize;
                    let e = s + pr.fields_len as usize;
                    for entry in &fields[s..e] {
                        if !mask_locals || entry.local < node.locals {
                            add_field(&mut fmap, entry.local, entry.word, entry.mask);
                        }
                    }
                }
            } else {
                unsafe_sub = true;
            }

            let fields_start = fields.len() as u32;
            fields.extend_from_slice(&fmap);
            let fields_len = if fmap.len() > u16::MAX as usize {
                unsafe_sub = true;
                0
            } else {
                fmap.len() as u16
            };
            nodes[idx] = NodeRead {
                whole_locals: whole,
                slots,
                fields_start,
                fields_len,
                unsafe_sub,
                has_watch,
            };
            state[idx] = 2;
        }

        for i in 0..node_count {
            if state[i] == 0 {
                visit(NodeId(i as u32), doc, &props, &mut nodes, &mut fields, &mut state);
            }
        }

        let mut field_by_name = Map::default();
        field_by_name.reserve(scan.field_names.len());
        for (pos, &id) in scan.field_names.iter().enumerate() {
            if let Some(name) = doc.constants.string(id) {
                field_by_name.entry(name.into()).or_insert(pos as u32);
            }
        }

        Self {
            field_by_id: scan.field_by_id,
            field_by_name,
            props,
            nodes,
            fields,
        }
    }

    #[inline]
    pub(crate) fn field_word_bit(
        &self,
        values: Values<'_>,
        key: StringId,
    ) -> Result<Option<(u16, u64)>> {
        let pos = if key.0 < DYNAMIC {
            self.field_by_id.get(&key.0).copied().or_else(|| {
                let name = values.constants.string(key)?;
                self.field_by_name.get(name).copied()
            })
        } else {
            let name = values.key(key)?;
            self.field_by_name.get(name.as_ref()).copied()
        };
        Ok(pos.map(|p| {
            let word = (p / 64).min(u16::MAX as u32) as u16;
            let bit = if p / 64 > u16::MAX as u32 {
                1u64 << 63
            } else {
                1u64 << (p % 64)
            };
            (word, bit)
        }))
    }
}

fn push_changed_word(out: &mut Vec<(u16, u64)>, start: usize, word: u16, bit: u64) {
    for entry in &mut out[start..] {
        if entry.0 == word {
            entry.1 |= bit;
            return;
        }
    }
    out.push((word, bit));
}

pub(crate) fn diff_record_fields_into(
    values: Values<'_>,
    before: Value,
    after: Value,
    reads: &RowFieldReads,
    out: &mut Vec<(u16, u64)>,
) -> Result<Option<(bool, u32, u16)>> {
    let (Value::Record(a), Value::Record(b)) = (before, after) else {
        return Ok(None);
    };
    let (ak, av) = values.record(a)?;
    let (bk, bv) = values.record(b)?;
    let start = out.len();
    let mut any_diff = false;
    let mut rem = STRING_BYTES;
    if ak.len() == bk.len() {
        let mut aligned = true;
        for i in 0..ak.len() {
            if ak[i] != bk[i] && values.key(ak[i])? != values.key(bk[i])? {
                aligned = false;
                break;
            }
            if av[i] != bv[i] {
                match identical(values, av[i], bv[i], &mut rem) {
                    Some(true) => {}
                    Some(false) => {
                        any_diff = true;
                        if let Some((word, bit)) = reads.field_word_bit(values, ak[i])? {
                            push_changed_word(out, start, word, bit);
                        }
                    }
                    None => {
                        out.truncate(start);
                        return Ok(None);
                    }
                }
            }
        }
        if aligned {
            let len = out.len() - start;
            if len > u16::MAX as usize {
                out.truncate(start);
                return Ok(None);
            }
            return Ok(Some((any_diff, start as u32, len as u16)));
        }
    }
    out.truncate(start);
    any_diff = false;
    for (i, &k) in ak.iter().enumerate() {
        let name = values.key(k)?;
        let mut found = None;
        for (j, &kb) in bk.iter().enumerate() {
            if kb == k || values.key(kb)? == name {
                found = Some(bv[j]);
                break;
            }
        }
        match found {
            Some(vb) if av[i] == vb => {}
            Some(vb) => match identical(values, av[i], vb, &mut rem) {
                Some(true) => {}
                Some(false) => {
                    any_diff = true;
                    if let Some((word, bit)) = reads.field_word_bit(values, k)? {
                        push_changed_word(out, start, word, bit);
                    }
                }
                None => {
                    out.truncate(start);
                    return Ok(None);
                }
            },
            None => {
                any_diff = true;
                if let Some((word, bit)) = reads.field_word_bit(values, k)? {
                    push_changed_word(out, start, word, bit);
                }
            }
        }
    }
    for &kb in bk {
        let name = values.key(kb)?;
        let mut present = false;
        for &ka in ak {
            if ka == kb || values.key(ka)? == name {
                present = true;
                break;
            }
        }
        if !present {
            any_diff = true;
            if let Some((word, bit)) = reads.field_word_bit(values, kb)? {
                push_changed_word(out, start, word, bit);
            }
        }
    }
    let len = out.len() - start;
    if len > u16::MAX as usize {
        out.truncate(start);
        return Ok(None);
    }
    Ok(Some((any_diff, start as u32, len as u16)))
}

impl<'a> Turn<'a, '_> {
    pub(super) fn patched_old_instance(&self, index: NodeId, scope_len: usize, prop_count: usize) -> Option<usize> {
        let patched = self.patched.as_ref()?;
        let old_inst = self.ids.found_origin()?;
        if old_inst < patched.old_start as usize || old_inst >= patched.old_end as usize {
            return None;
        }
        let inst = self.state.instances[old_inst];
        (inst.node == index
            && inst.locals.count as usize == scope_len
            && inst.properties.count as usize == prop_count)
            .then_some(old_inst)
    }

    pub(super) fn keep_patched_property(
        &mut self,
        old_inst: Option<usize>,
        doc_prop: usize,
        at: usize,
    ) -> Option<Value> {
        let old_inst = old_inst?;
        let patched = self.patched.as_ref()?;
        if patched.prop_dirty(doc_prop) {
            return None;
        }
        let old_prop_idx = self.state.instances[old_inst].properties.start as usize + at;
        for consumer in self.state.dependencies.within(old_prop_idx..old_prop_idx + 1) {
            self.state.reads.extend_from_slice(consumer.slots());
        }
        Some(self.state.properties[old_prop_idx].value)
    }

    pub(super) fn keep_patched_subtree(
        &mut self,
        id: u32,
        index: NodeId,
        scope: &[Value],
    ) -> Result<bool> {
        let has_active_watches = !self.state.watches.is_empty();
        let (old_start, old_end, root_mask) = {
            let Some(patched) = self.patched.as_ref() else {
                return Ok(false);
            };
            if patched.node_dirty(index, has_active_watches) {
                return Ok(false);
            }
            (
                patched.old_start as usize,
                patched.old_end as usize,
                (patched.whole_dirty | patched.field_dirty) & low_bits(scope.len()),
            )
        };
        let Some(known_at) = self.ids.found() else {
            return Ok(false);
        };
        let Some(old_inst) = self.ids.found_origin() else {
            return Ok(false);
        };
        if old_inst < old_start || old_inst >= old_end {
            return Ok(false);
        }
        let old_root = self.state.instances[old_inst];
        if old_root.node != index || old_root.locals.count as usize != scope.len() {
            return Ok(false);
        }
        let inside = |i: &&Instance| i.parent.is_some_and(|parent| parent as usize >= old_inst);
        let to = old_inst
            + 1
            + self.state.instances[old_inst + 1..old_end]
                .iter()
                .take_while(inside)
                .count();
        let count = to - old_inst;
        self.budget.charge(count - 1)?;
        if self.state.instances.len() + count - 1 > self.hosts.element_limit + self.state.leaving {
            return Err(Error::Limit("element count"));
        }
        let mut prop_start = usize::MAX;
        let mut prop_end = 0usize;
        for inst in &self.state.instances[old_inst..to] {
            if inst.properties.count > 0 {
                let s = inst.properties.start as usize;
                prop_start = prop_start.min(s);
                prop_end = prop_end.max(s + inst.properties.count as usize);
            }
        }
        let prop_span = if prop_start <= prop_end {
            prop_start..prop_end
        } else {
            0..0
        };
        let mut loc_start = usize::MAX;
        let mut loc_end = 0usize;
        for inst in &self.state.instances[old_inst + 1..to] {
            if inst.locals.count > 0 {
                let s = inst.locals.start as usize;
                loc_start = loc_start.min(s);
                loc_end = loc_end.max(s + inst.locals.count as usize);
            }
        }
        let loc_span = if loc_start <= loc_end {
            loc_start..loc_end
        } else {
            0..0
        };
        let prop_shift = self.state.properties.len() as i64 - prop_span.start as i64;
        let loc_shift = self.state.locals.len() as i64 - loc_span.start as i64;
        let inst_shift = i64::from(id) - old_inst as i64;
        let shifted = |range: TableRange, by: i64| TableRange {
            start: if range.count == 0 {
                0
            } else {
                (i64::from(range.start) + by) as u32
            },
            count: range.count,
        };
        if !prop_span.is_empty() {
            self.state.properties.extend_from_within(prop_span.clone());
        }
        if !loc_span.is_empty() {
            self.state.locals.extend_from_within(loc_span);
        }
        self.state.instances[id as usize].properties = shifted(old_root.properties, prop_shift);
        let mut stack_masks = [0u64; 64];
        let mut heap_masks = Vec::new();
        let masks: &mut [u64] = if count <= 64 {
            &mut stack_masks[..count]
        } else {
            heap_masks.resize(count, 0);
            &mut heap_masks
        };
        masks[0] = if matches!(old_root.kind, 28 | 16) {
            root_mask & low_bits(self.doc.tree.nodes[old_root.node.0 as usize].locals as usize)
        } else {
            root_mask
        };
        self.state.instances.reserve(count - 1);
        for off in 1..count {
            let src = old_inst + off;
            let inst = self.state.instances[src];
            let parent_off = inst.parent.unwrap() as usize - old_inst;
            let my_mask = masks[parent_off];
            masks[off] = if matches!(inst.kind, 28 | 16) {
                my_mask & low_bits(self.doc.tree.nodes[inst.node.0 as usize].locals as usize)
            } else {
                my_mask
            };
            let locals = shifted(inst.locals, loc_shift);
            let mut bits = my_mask;
            while bits != 0 {
                let at = bits.trailing_zeros() as usize;
                bits &= bits - 1;
                if at < locals.count as usize {
                    self.state.locals[locals.start as usize + at] = scope[at];
                }
            }
            self.state.instances.push(Instance {
                parent: inst.parent.map(|p| (i64::from(p) + inst_shift) as u32),
                properties: shifted(inst.properties, prop_shift),
                locals,
                ..inst
            });
        }
        if !prop_span.is_empty() {
            self.state
                .dependencies
                .copy_within(prop_span, inst_shift, prop_shift);
        }
        for at in id..self.state.instances.len() as u32 {
            let kept = self.state.instances[at as usize];
            if kept.kind == 16
                && let Some(list) = self.state.lists.get_mut(&kept.identity)
            {
                list.instance = at;
            }
        }
        self.ids.skip_known(known_at, count);
        if let Some(patched) = self.patched.as_mut() {
            patched.kept_new.push(id..self.state.instances.len() as u32);
        }
        Ok(true)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::binary::{Constants, StateSlot};
    use crate::document::{Document, Instruction, Program};
    use crate::model::{Node, NodeTable, Property, Trust};
    use crate::session::{Event, Input, ListOp, Session};

    #[test]
    fn patched_row_skips_unchanged_subtrees_through_let_alias_and_matches_fresh_build() {
        let r = |start: u32, count: u32| TableRange { start, count };
        let constants = Constants::from_strings(vec!["chats", "id", "title", "unread", "online"]);
        let mut instructions = Vec::new();
        let mut expressions = Vec::new();
        let mut push_expr = |code: Vec<Instruction>| -> ExprId {
            let start = instructions.len() as u32;
            let len = code.len() as u32;
            instructions.extend(code);
            let id = ExprId(expressions.len() as u32);
            expressions.push(r(start, len));
            id
        };
        let e_chats = push_expr(vec![Instruction::Slot(SlotId(0))]);
        let e_key = push_expr(vec![Instruction::Local(0), Instruction::Field(StringId(1))]);
        let e_alias = push_expr(vec![Instruction::Local(0)]);
        let e_title = push_expr(vec![Instruction::Local(1), Instruction::Field(StringId(2))]);
        let e_unread = push_expr(vec![Instruction::Local(1), Instruction::Field(StringId(3))]);
        let e_online = push_expr(vec![Instruction::Local(1), Instruction::Field(StringId(4))]);
        let e_inner_title = push_expr(vec![Instruction::Local(2)]);

        let mut properties = Vec::new();
        let mut children = Vec::new();
        let mut nodes = Vec::new();
        let mut add_node = |kind: u8, locals: u8, props: &[Property], kids: &[NodeId]| -> NodeId {
            let p_start = properties.len() as u32;
            properties.extend_from_slice(props);
            let c_start = children.len() as u32;
            children.extend_from_slice(kids);
            let id = NodeId(nodes.len() as u32);
            nodes.push(Node {
                kind,
                locals,
                properties: r(p_start, props.len() as u32),
                children: r(c_start, kids.len() as u32),
            });
            id
        };

        let avatar_text = add_node(4, 0, &[Property { key: 0, value: PropertyValue::Expression(e_inner_title) }], &[]);
        let avatar_let = add_node(
            28,
            2,
            &[
                Property { key: 39, value: PropertyValue::Expression(e_title) },
                Property { key: 39, value: PropertyValue::Expression(e_online) },
            ],
            &[avatar_text],
        );
        let badge = add_node(4, 0, &[Property { key: 0, value: PropertyValue::Expression(e_unread) }], &[]);
        let row_stack = add_node(1, 0, &[], &[avatar_let, badge]);
        let row_let = add_node(28, 1, &[Property { key: 39, value: PropertyValue::Expression(e_alias) }], &[row_stack]);
        let foreach = add_node(
            16,
            0,
            &[
                Property { key: 39, value: PropertyValue::Expression(e_chats) },
                Property { key: 40, value: PropertyValue::Expression(e_key) },
            ],
            &[row_let],
        );
        let list = add_node(13, 0, &[], &[foreach]);
        let root = add_node(12, 0, &[], &[list]);

        let doc = Document {
            title: StringId(0),
            slots: vec![StateSlot {
                name: StringId(0),
                initial: Value::Null,
            }],
            functions: Vec::new(),
            constants,
            program: Program {
                expressions,
                instructions,
                ..Program::default()
            },
            tree: NodeTable { nodes, children, properties },
            root,
            handlers: Vec::new(),
            sources: Vec::new(),
            meta: None,
        };

        let reads = doc.row_reads();
        let row_let_prop = doc.tree.nodes[row_let.0 as usize].properties.start as usize;
        assert_eq!(reads.props[row_let_prop].alias_of, 0);
        let mut patched_probe = PatchedRow::new(reads, 0, 0, slot_bit(SlotId(0)), Vec::new());
        let (w, b) = reads
            .field_word_bit(
                Values {
                    constants: &doc.constants,
                    arena: &crate::values::Arena::default(),
                },
                StringId(3),
            )
            .unwrap()
            .unwrap();
        patched_probe.changed_words.push((w, b));
        patched_probe.set_field(0, (0, 1));
        patched_probe.copy_alias(1, 0);
        assert!(!patched_probe.node_dirty(avatar_let, false));
        assert!(patched_probe.node_dirty(badge, false));

        let rows = [
            Input::Record(&[
                ("id", Input::Int(1)),
                ("title", Input::Text("Alice")),
                ("unread", Input::Int(0)),
                ("online", Input::Bool(false)),
            ]),
            Input::Record(&[
                ("id", Input::Int(2)),
                ("title", Input::Text("Bob")),
                ("unread", Input::Int(3)),
                ("online", Input::Bool(true)),
            ]),
        ];
        let mut session = Session::open_with_state(doc, Trust::App, &[(SlotId(0), Input::List(&rows))]).unwrap();
        let list_id = session.instances().iter().find(|i| i.kind == 16).unwrap().identity;
        session.step(&[Event::Rows(list_id, 0..2)]).unwrap();
        session
            .step(&[Event::ListOps {
                slot: SlotId(0),
                field: None,
                generation: None,
                ops: &[ListOp::Patch {
                    key: Input::Int(1),
                    fields: &[("unread", Input::Int(42))],
                    at: Some(0),
                }],
            }])
            .unwrap();
        let vals = session.values();
        let texts: Vec<String> = session
            .instances()
            .iter()
            .filter(|i| i.kind == 4)
            .map(|i| {
                let p = i.properties.slice(session.properties()).unwrap()[0].value;
                vals.text(p).unwrap()
            })
            .collect();
        assert_eq!(texts, vec!["Alice", "42", "Bob", "3"]);

        session
            .step(&[Event::ListOps {
                slot: SlotId(0),
                field: None,
                generation: None,
                ops: &[ListOp::Patch {
                    key: Input::Int(1),
                    fields: &[("title", Input::Text("Alicia"))],
                    at: Some(0),
                }],
            }])
            .unwrap();
        let vals = session.values();
        let texts2: Vec<String> = session
            .instances()
            .iter()
            .filter(|i| i.kind == 4)
            .map(|i| {
                let p = i.properties.slice(session.properties()).unwrap()[0].value;
                vals.text(p).unwrap()
            })
            .collect();
        assert_eq!(texts2, vec!["Alicia", "42", "Bob", "3"]);
    }

    #[test]
    fn patched_row_diffs_let_record_fields_beyond_63_and_reuses_nested_rows() {
        use crate::environment::Environment;
        use crate::host::{Binding, Kind as HostKind, LibraryCall, LibraryHost};
        use std::sync::{Arc, RwLock};

        #[derive(Clone)]
        struct RowData {
            f69: String,
            text: String,
            read: bool,
            chips: Vec<(String, String, i64)>,
        }

        struct Store(RwLock<RowData>);

        impl LibraryHost for Store {
            fn resolve(
                &self,
                name: &str,
                _args: &[Value],
                call: &mut LibraryCall<'_, '_>,
            ) -> Result<()> {
                if name != "app.rowData" {
                    return call.answer(Input::Null);
                }
                let data = self.0.read().unwrap().clone();
                let fnames: Vec<String> = (0..70).map(|i| format!("f{i}")).collect();
                let fvals: Vec<String> = (0..70)
                    .map(|i| if i == 69 { data.f69.clone() } else { format!("v{i}") })
                    .collect();
                let chip_fields: Vec<[(&str, Input<'_>); 3]> = data
                    .chips
                    .iter()
                    .map(|(id, emoji, count)| {
                        [
                            ("id", Input::Text(id.as_str())),
                            ("emoji", Input::Text(emoji.as_str())),
                            ("count", Input::Int(*count)),
                        ]
                    })
                    .collect();
                let chip_inputs: Vec<Input<'_>> =
                    chip_fields.iter().map(|f| Input::Record(f)).collect();
                let mut fields: Vec<(&str, Input<'_>)> = Vec::with_capacity(74);
                for i in 0..70 {
                    fields.push((fnames[i].as_str(), Input::Text(fvals[i].as_str())));
                }
                fields.push(("text", Input::Text(data.text.as_str())));
                fields.push(("read", Input::Bool(data.read)));
                fields.push(("chips", Input::List(&chip_inputs)));
                call.answer(Input::Record(&fields))
            }
        }

        let mut strings: Vec<String> = vec![
            "rows".into(),
            "k".into(),
            "r".into(),
            "app.rowData".into(),
            "text".into(),
            "read".into(),
            "chips".into(),
            "id".into(),
            "emoji".into(),
            "count".into(),
            "read-mark".into(),
        ];
        let f_start = strings.len();
        for i in 0..70 {
            strings.push(format!("f{i}"));
        }
        let make_doc = || {
            let r = |start: u32, count: u32| TableRange { start, count };
            let constants = Constants::from_strings(strings.iter().map(String::as_str).collect());
            let mut instructions = Vec::new();
            let mut expressions = Vec::new();
            let mut push_expr = |code: Vec<Instruction>| -> ExprId {
                let start = instructions.len() as u32;
                let len = code.len() as u32;
                instructions.extend(code);
                let id = ExprId(expressions.len() as u32);
                expressions.push(r(start, len));
                id
            };
            let e_rows = push_expr(vec![Instruction::Slot(SlotId(0))]);
            let e_key = push_expr(vec![Instruction::Local(0), Instruction::Field(StringId(1))]);
            let e_row_data = push_expr(vec![
                Instruction::Local(0),
                Instruction::Field(StringId(1)),
                Instruction::Local(0),
                Instruction::Field(StringId(2)),
                Instruction::Host(0, 2),
            ]);
            let e_b_alias = push_expr(vec![Instruction::Local(2)]);
            let e_b_text = push_expr(vec![Instruction::Local(3), Instruction::Field(StringId(4))]);
            let e_b_read = push_expr(vec![Instruction::Local(3), Instruction::Field(StringId(5))]);
            let e_b_chips = push_expr(vec![Instruction::Local(3), Instruction::Field(StringId(6))]);
            let e_chip_key = push_expr(vec![Instruction::Local(4), Instruction::Field(StringId(7))]);
            let e_chip_emoji = push_expr(vec![Instruction::Local(4), Instruction::Field(StringId(8))]);
            let e_chip_count = push_expr(vec![Instruction::Local(4), Instruction::Field(StringId(9))]);
            let f_exprs: Vec<ExprId> = (0..70)
                .map(|i| {
                    push_expr(vec![
                        Instruction::Local(3),
                        Instruction::Field(StringId((f_start + i) as u32)),
                    ])
                })
                .collect();

            let mut properties = Vec::new();
            let mut children = Vec::new();
            let mut nodes = Vec::new();
            let mut add_node = |kind: u8, locals: u8, props: &[Property], kids: &[NodeId]| -> NodeId {
                let p_start = properties.len() as u32;
                properties.extend_from_slice(props);
                let c_start = children.len() as u32;
                children.extend_from_slice(kids);
                let id = NodeId(nodes.len() as u32);
                nodes.push(Node {
                    kind,
                    locals,
                    properties: r(p_start, props.len() as u32),
                    children: r(c_start, kids.len() as u32),
                });
                id
            };

            let mut body_kids = Vec::new();
            for &fe in &f_exprs {
                body_kids.push(add_node(4, 0, &[Property { key: 0, value: PropertyValue::Expression(fe) }], &[]));
            }
            body_kids.push(add_node(4, 0, &[Property { key: 0, value: PropertyValue::Expression(e_b_text) }], &[]));
            let read_leaf = add_node(4, 0, &[Property { key: 0, value: PropertyValue::Constant(Value::String(StringId(10))) }], &[]);
            body_kids.push(add_node(15, 0, &[Property { key: 38, value: PropertyValue::Expression(e_b_read) }], &[read_leaf]));

            let chip_emoji = add_node(4, 0, &[Property { key: 0, value: PropertyValue::Expression(e_chip_emoji) }], &[]);
            let chip_count = add_node(4, 0, &[Property { key: 0, value: PropertyValue::Expression(e_chip_count) }], &[]);
            let chip_box = add_node(1, 0, &[], &[chip_emoji, chip_count]);
            let chip_foreach = add_node(
                16,
                4,
                &[
                    Property { key: 39, value: PropertyValue::Expression(e_b_chips) },
                    Property { key: 40, value: PropertyValue::Expression(e_chip_key) },
                ],
                &[chip_box],
            );
            body_kids.push(chip_foreach);

            let bubble_stack = add_node(1, 0, &[], &body_kids);
            let alias_let = add_node(28, 3, &[Property { key: 39, value: PropertyValue::Expression(e_b_alias) }], &[bubble_stack]);
            let row_let = add_node(28, 2, &[Property { key: 39, value: PropertyValue::Expression(e_row_data) }], &[alias_let]);
            let outer_foreach = add_node(
                16,
                0,
                &[
                    Property { key: 39, value: PropertyValue::Expression(e_rows) },
                    Property { key: 40, value: PropertyValue::Expression(e_key) },
                ],
                &[row_let],
            );
            let list = add_node(13, 0, &[], &[outer_foreach]);
            let root = add_node(12, 0, &[], &[list]);

            Document {
                title: StringId(0),
                slots: vec![StateSlot { name: StringId(0), initial: Value::Null }],
                functions: vec![StringId(3)],
                constants,
                program: Program {
                    expressions,
                    instructions,
                    ..Program::default()
                },
                tree: NodeTable {
                    nodes,
                    children,
                    properties,
                },
                root,
                handlers: Vec::new(),
                sources: Vec::new(),
                meta: None,
            }
        };

        let initial_chips: Vec<(String, String, i64)> = (0..10)
            .map(|i| (format!("c{i}"), format!("e{i}"), (i + 1) as i64))
            .collect();
        let store = Arc::new(Store(RwLock::new(RowData {
            f69: "v69".into(),
            text: "hello".into(),
            read: false,
            chips: initial_chips,
        })));
        let binding = [Binding {
            name: "app.rowData",
            kind: crate::host::Kind::Pure,
            access: Trust::App,
            min_arguments: 2,
            max_arguments: 2,
            replies: &[],
        }];
        let _ = HostKind::Pure;
        let row0 = [("k", Input::Int(1)), ("r", Input::Int(1))];
        let initial_rows = [Input::Record(&row0)];
        let open_one = || {
            let env = Environment::default().with_library_host(store.clone());
            let mut s = Session::open_with_environment(
                make_doc(),
                Trust::App,
                &[(SlotId(0), Input::List(&initial_rows))],
                &binding,
                env,
            )
            .unwrap();
            let list_id = s.instances().iter().find(|i| i.kind == 16).unwrap().identity;
            s.step(&[Event::Rows(list_id, 0..1)]).unwrap();
            s
        };
        let mut page = open_one();
        let mut fresh = open_one();

        let texts_of = |s: &Session<'_>| -> Vec<String> {
            let vals = s.values();
            s.instances()
                .iter()
                .filter(|i| i.kind == 4)
                .map(|i| {
                    let p = i.properties.slice(s.properties()).unwrap()[0].value;
                    vals.text(p).unwrap()
                })
                .collect()
        };

        let mut rev = 1i64;
        let mut step_both = |mutate: &dyn Fn(&mut RowData)| -> usize {
            rev += 1;
            mutate(&mut store.0.write().unwrap());
            let rec = [("k", Input::Int(1)), ("r", Input::Int(rev))];
            let ops = [ListOp::Update {
                key: Input::Int(1),
                record: Input::Record(&rec),
                at: Some(0),
            }];
            let ev = Event::ListOps {
                slot: SlotId(0),
                field: None,
                generation: None,
                ops: &ops,
            };
            let _ = crate::session::take_test_evals();
            page.step(&[ev.clone()]).unwrap();
            let evals = crate::session::take_test_evals();
            fresh.step(&[ev, Event::Refresh]).unwrap();
            assert_eq!(texts_of(&page), texts_of(&fresh));
            evals
        };

        let evals_f69 = step_both(&|d| d.f69 = "v69-next".into());
        assert!(evals_f69 <= 8, "expected <= 8 evals for field #69 change, got {evals_f69}");

        let evals_text = step_both(&|d| d.text = "world".into());
        assert!(evals_text <= 8, "expected <= 8 evals for text change, got {evals_text}");

        let evals_chip = step_both(&|d| d.chips[0].2 = 99);
        assert!(evals_chip <= 20, "expected <= 20 evals for 1 chip count change, got {evals_chip}");

        let evals_read = step_both(&|d| d.read = true);
        assert!(evals_read <= 8, "expected <= 8 evals for read toggle, got {evals_read}");

        let evals_reorder = step_both(&|d| {
            d.chips.remove(2);
            d.chips.swap(0, 4);
            d.chips.push(("c10".into(), "e10".into(), 50));
            d.chips[0].2 = 77;
        });
        assert!(evals_reorder < 60, "expected nested reorder/insert/remove to skip unchanged fields, got {evals_reorder}");
    }
}

//! Changes to the app's text, inside an edit session: text committed, and the text being typed as a composition with
//! the caret in it.
//!
//! The steps (composition range, display attribute, selection) follow azooKey-Windows
//! crates/client/src/tsf/edit_session.rs (MIT, Copyright (c) 2026 fkunn1326).

use std::mem::ManuallyDrop;

use windows::core::{Interface, Result, BOOL};
use windows::Win32::Foundation::{HWND, RECT};
use windows::Win32::System::Variant::VARIANT;
use windows::Win32::UI::TextServices::{
    ITfComposition, ITfCompositionSink, ITfContext, ITfContextComposition, ITfInsertAtSelection, ITfRange,
    GUID_PROP_ATTRIBUTE, TF_AE_NONE, TF_ANCHOR_END, TF_ANCHOR_START, TF_IAS_QUERYONLY, TF_SELECTION,
    TF_SELECTIONSTYLE, TF_ST_CORRECTION,
};

/// What to put in the app now
pub struct Change {
    /// Text to commit first (empty: none)
    pub commit: String,
    /// The text being typed after it (empty: none, the composition ends)
    pub preedit: String,
    /// The caret in `preedit`, in UTF-16 code units
    pub caret: usize,
    /// The look of each piece of `preedit`: start and length in UTF-16 code units, and the display attribute's atom
    pub attributes: Vec<(usize, usize, u32)>,
}

/// Applies `change` with the edit cookie `ec`. Returns the composition that is open afterwards
pub fn apply(
    ec: u32,
    context: &ITfContext,
    sink: &ITfCompositionSink,
    mut composition: Option<ITfComposition>,
    change: &Change,
) -> Result<Option<ITfComposition>> {
    if !change.commit.is_empty() {
        let text: Vec<u16> = change.commit.encode_utf16().collect();
        match composition.take() {
            Some(open) => unsafe {
                let range = open.GetRange()?;
                range.SetText(ec, 0, &text)?;
                clear_attribute(ec, context, &range)?;
                caret_at_end(ec, context, &range)?;
                open.EndComposition(ec)?;
            },
            None => unsafe {
                let range = context.cast::<ITfInsertAtSelection>()?.InsertTextAtSelection(ec, Default::default(), &text)?;
                caret_at_end(ec, context, &range)?;
            },
        }
    }
    if change.preedit.is_empty() {
        if let Some(open) = composition.take() {
            unsafe {
                let range = open.GetRange()?;
                range.SetText(ec, 0, &[])?;
                open.EndComposition(ec)?;
            }
        }
        return Ok(None);
    }
    let open = match composition {
        Some(open) => open,
        None => unsafe {
            let at = context.cast::<ITfInsertAtSelection>()?.InsertTextAtSelection(ec, TF_IAS_QUERYONLY, &[])?;
            context.cast::<ITfContextComposition>()?.StartComposition(ec, &at, sink)?
        },
    };
    let text: Vec<u16> = change.preedit.encode_utf16().collect();
    unsafe {
        let range = open.GetRange()?;
        range.SetText(ec, TF_ST_CORRECTION, &text)?;
        let property = context.GetProperty(&GUID_PROP_ATTRIBUTE)?;
        property.Clear(ec, &range)?;
        for &(start, length, atom) in &change.attributes {
            let piece = piece(ec, &range, start, length)?;
            property.SetValue(ec, &piece, &VARIANT::from(atom as i32))?;
        }
        let caret = range.Clone()?;
        caret.Collapse(ec, TF_ANCHOR_START)?;
        let mut shifted = 0i32;
        caret.ShiftEnd(ec, change.caret.min(text.len()) as i32, &mut shifted, std::ptr::null())?;
        caret.Collapse(ec, TF_ANCHOR_END)?;
        select(ec, context, &caret)?;
    }
    Ok(Some(open))
}

/// The piece of `range` from `start`, `length` long (UTF-16 code units)
pub fn piece(ec: u32, range: &ITfRange, start: usize, length: usize) -> Result<ITfRange> {
    unsafe {
        let piece = range.Clone()?;
        piece.Collapse(ec, TF_ANCHOR_START)?;
        let mut shifted = 0i32;
        piece.ShiftEnd(ec, (start + length) as i32, &mut shifted, std::ptr::null())?;
        piece.ShiftStart(ec, start as i32, &mut shifted, std::ptr::null())?;
        Ok(piece)
    }
}

/// Where the text of `range` is on the screen, in the app's coordinates. None while the app has not laid it out
pub fn screen_rect(ec: u32, context: &ITfContext, range: &ITfRange) -> Option<(RECT, Option<HWND>)> {
    unsafe {
        let view = context.GetActiveView().ok()?;
        let mut rect = RECT::default();
        let mut clipped = BOOL::default();
        view.GetTextExt(ec, range, &mut rect, &mut clipped).ok()?;
        // An empty rectangle at the origin: no layout
        if rect == RECT::default() {
            return None;
        }
        Some((rect, view.GetWnd().ok().filter(|window| !window.is_invalid())))
    }
}

/// Ends the open composition leaving its text where it is (the app has it)
pub fn end(ec: u32, context: &ITfContext, composition: &ITfComposition) -> Result<()> {
    unsafe {
        let range = composition.GetRange()?;
        clear_attribute(ec, context, &range)?;
        caret_at_end(ec, context, &range)?;
        composition.EndComposition(ec)
    }
}

fn clear_attribute(ec: u32, context: &ITfContext, range: &ITfRange) -> Result<()> {
    unsafe { context.GetProperty(&GUID_PROP_ATTRIBUTE)?.Clear(ec, range) }
}

fn caret_at_end(ec: u32, context: &ITfContext, range: &ITfRange) -> Result<()> {
    unsafe {
        let end = range.Clone()?;
        end.Collapse(ec, TF_ANCHOR_END)?;
        select(ec, context, &end)
    }
}

fn select(ec: u32, context: &ITfContext, range: &ITfRange) -> Result<()> {
    let selection = TF_SELECTION {
        range: ManuallyDrop::new(Some(range.clone())),
        style: TF_SELECTIONSTYLE { ase: TF_AE_NONE, fInterimChar: false.into() },
    };
    let result = unsafe { context.SetSelection(ec, std::slice::from_ref(&selection)) };
    drop(ManuallyDrop::into_inner(selection.range));
    result
}

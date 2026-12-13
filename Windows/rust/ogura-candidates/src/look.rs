//! The window's look: sizes and colours, taken from the Mac's candidate window for horizontal text
//! (`CandidateWindowStyle` in Ogura's `BaseCandidateViewController.swift`). The Mac's points are Windows'
//! device-independent pixels (1/96 inch); `Metrics::at` scales them for a monitor's dots per inch.

use crate::scale;

/// Sizes in pixels
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Metrics {
    /// The candidates' text, the numbers and the notes: the fonts' em height
    pub text_size: i32,
    pub number_size: i32,
    pub note_size: i32,
    pub row_height: i32,
    /// Above the first row and below the last
    pub vertical_padding: i32,
    /// From a row's sides to the selection
    pub selection_inset: i32,
    /// The selection's height; its ends are fully rounded
    pub selection_thickness: i32,
    /// From a row's sides to the separator below it
    pub separator_side_inset: i32,
    pub separator_width: i32,
    /// From the window's left edge to the number, or to the text when there are no numbers
    pub leading_inset: i32,
    /// The numbers' column, up to where the text starts
    pub number_column_width: i32,
    /// Between the text and a note
    pub note_gap: i32,
    pub trailing_inset: i32,
    /// The rows' width when the candidates are narrower
    pub minimum_width: i32,
    /// The scroll indicator's area at the right, which the rows leave free when there are more candidates than shown
    pub indicator_area_width: i32,
    pub indicator_thickness: i32,
    /// From the window's top and bottom edges to the scroll indicator's ends
    pub indicator_end_inset: i32,
    pub corner_radius: i32,
    /// The line round the window. Not on the Mac, whose window has a shadow: a layered window has none on Windows, and
    /// the light window would hardly stand out from a white page
    pub border_width: i32,
}

impl Metrics {
    /// At 96 dots per inch: the Mac's values
    pub const BASE: Metrics = Metrics {
        text_size: 16,
        number_size: 10,
        note_size: 11,
        row_height: 28,
        vertical_padding: 2,
        selection_inset: 4,
        selection_thickness: 24,
        separator_side_inset: 8,
        separator_width: 1,
        leading_inset: 12,
        number_column_width: 14,
        note_gap: 16,
        trailing_inset: 12,
        minimum_width: 96,
        indicator_area_width: 12,
        indicator_thickness: 6,
        indicator_end_inset: 8,
        corner_radius: 12,
        border_width: 1,
    };

    /// At `dpi` dots per inch, each size rounded as Windows' MulDiv rounds
    pub fn at(dpi: u32) -> Self {
        let base = Self::BASE;
        Self {
            text_size: scale(base.text_size, dpi),
            number_size: scale(base.number_size, dpi),
            note_size: scale(base.note_size, dpi),
            row_height: scale(base.row_height, dpi),
            vertical_padding: scale(base.vertical_padding, dpi),
            selection_inset: scale(base.selection_inset, dpi),
            selection_thickness: scale(base.selection_thickness, dpi),
            separator_side_inset: scale(base.separator_side_inset, dpi),
            separator_width: scale(base.separator_width, dpi),
            leading_inset: scale(base.leading_inset, dpi),
            number_column_width: scale(base.number_column_width, dpi),
            note_gap: scale(base.note_gap, dpi),
            trailing_inset: scale(base.trailing_inset, dpi),
            minimum_width: scale(base.minimum_width, dpi),
            indicator_area_width: scale(base.indicator_area_width, dpi),
            indicator_thickness: scale(base.indicator_thickness, dpi),
            indicator_end_inset: scale(base.indicator_end_inset, dpi),
            corner_radius: scale(base.corner_radius, dpi),
            border_width: scale(base.border_width, dpi),
        }
    }
}

/// Colours as 0xRRGGBB, all opaque: GDI draws text without alpha, so the Mac's translucent colours are laid on the
/// window's background here
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Palette {
    pub background: u32,
    pub border: u32,
    pub text: u32,
    pub number: u32,
    pub note: u32,
    pub separator: u32,
    pub indicator_track: u32,
    pub indicator_thumb: u32,
    /// The selected row: Windows' selection colours in place of the Mac's
    pub selection: u32,
    pub selected_text: u32,
    pub selected_number: u32,
    pub selected_note: u32,
}

const BLACK: u32 = 0x000000;
const WHITE: u32 = 0xFFFFFF;

impl Palette {
    /// For Windows' light or dark app mode, with Windows' selection colours (`COLOR_HIGHLIGHT`,
    /// `COLOR_HIGHLIGHTTEXT`) for the selected row. The Mac's colours: the background white 0.973 (light) or 0.17
    /// (dark); the text, numbers and notes the label colours (black or white at 0.85, 0.26 or 0.25, 0.5 or 0.55); the
    /// separators and the indicator's track black 0.045 and 0.05, white 0.08; the thumb black or white 0.38; the
    /// selected row's numbers and notes its text colour at 0.7 and 0.85
    pub fn new(dark: bool, selection: u32, selected_text: u32) -> Self {
        let (background, ink) = if dark { (0x2B2B2B, WHITE) } else { (0xF8F8F8, BLACK) };
        let on = |alpha_light: f32, alpha_dark: f32| blend(ink, background, if dark { alpha_dark } else { alpha_light });
        Self {
            background,
            border: on(0.15, 0.15),
            text: on(0.85, 0.85),
            number: on(0.26, 0.25),
            note: on(0.5, 0.55),
            separator: on(0.045, 0.08),
            indicator_track: on(0.05, 0.08),
            indicator_thumb: on(0.38, 0.38),
            selection,
            selected_text,
            selected_number: blend(selected_text, selection, 0.7),
            selected_note: blend(selected_text, selection, 0.85),
        }
    }
}

/// `top` laid over `bottom` at `alpha` (0 to 1), both 0xRRGGBB
pub fn blend(top: u32, bottom: u32, alpha: f32) -> u32 {
    let alpha = alpha.clamp(0.0, 1.0);
    let channel = |shift: u32| {
        let (top, bottom) = (((top >> shift) & 0xFF) as f32, ((bottom >> shift) & 0xFF) as f32);
        ((top * alpha + bottom * (1.0 - alpha)).round() as u32).min(255) << shift
    };
    channel(16) | channel(8) | channel(0)
}

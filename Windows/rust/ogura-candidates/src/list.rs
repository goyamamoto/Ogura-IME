//! The list: one candidate a row, the number at the left, the text, a note at the right; the selected row marked by a
//! fully rounded bar, thin separators between the other rows, and a scroll indicator down the right edge when there are
//! more candidates than the page shows. As the Mac's window for horizontal text (`BaseCandidateViewController.swift`;
//! the thumb and the separators are `CandidateListGeometry` in Ogura's Core, ported with its tests).
//!
//! Everything is in pixels, from the window's top-left; the text's widths come in measured with the window's fonts.

use crate::look::Metrics;
use crate::Rect;

/// A rectangle in fractions of a pixel: left and top inside, right and bottom outside
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Area {
    pub left: f64,
    pub top: f64,
    pub right: f64,
    pub bottom: f64,
}

impl Area {
    pub fn height(&self) -> f64 {
        self.bottom - self.top
    }
}

impl From<Rect> for Area {
    fn from(rect: Rect) -> Self {
        Self { left: rect.left.into(), top: rect.top.into(), right: rect.right.into(), bottom: rect.bottom.into() }
    }
}

/// The thumb's place along a scroll indicator's track, from the end where the list starts
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Thumb {
    /// From the track's start to the thumb's start
    pub offset: f64,
    pub length: f64,
}

/// The thumb for `shown` candidates from the `first` of `total`, on a track `track_length` long; None when every
/// candidate is shown (there is nothing to scroll)
pub fn thumb(track_length: f64, first: i64, shown: i64, total: i64) -> Option<Thumb> {
    if total <= shown || total <= 0 || shown <= 0 {
        return None;
    }
    let first = first.max(0).min(total - shown);
    Some(Thumb {
        offset: track_length * first as f64 / total as f64,
        length: track_length * shown as f64 / total as f64,
    })
}

/// Whether the separator between the candidate at `index` and the next one is drawn: there is a next one, and neither
/// of the two is the selected candidate (the selection stands on its own, as in the system's input method)
pub fn shows_separator(after: i64, count: i64, selected: Option<i64>) -> bool {
    if after < 0 || after + 1 >= count {
        return false;
    }
    selected != Some(after) && selected != Some(after + 1)
}

/// A scroll indicator: its bar and the thumb on it
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Indicator {
    pub track: Area,
    pub thumb: Area,
}

/// The scroll indicator of a window `width` × `height`: a bar down the right edge, `thickness` wide, centered in an
/// area `area_width` wide that the rows leave free, its ends `end_inset` from the window's top and bottom, with the
/// thumb for the `shown` rows from the `first` of `total`; None when every row is shown
#[allow(clippy::too_many_arguments)]
pub fn rows_scroll_indicator(
    width: f64,
    height: f64,
    area_width: f64,
    thickness: f64,
    end_inset: f64,
    first: i64,
    shown: i64,
    total: i64,
) -> Option<Indicator> {
    let left = width - area_width + (area_width - thickness) / 2.0;
    let track = Area { left, top: end_inset, right: left + thickness, bottom: end_inset + (height - 2.0 * end_inset).max(0.0) };
    let thumb = thumb(track.height(), first, shown, total)?;
    Some(Indicator {
        track,
        thumb: Area { top: track.top + thumb.offset, bottom: track.top + thumb.offset + thumb.length, ..track },
    })
}

/// One candidate's text and note as measured with the window's fonts, in pixels (0: no note)
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct Measured {
    pub text: i32,
    pub note: i32,
}

/// One row as laid out
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Row {
    /// The whole row, across the rows' width
    pub bounds: Rect,
    /// The number's column, when the candidates are numbered
    pub number: Option<Rect>,
    /// Where the text goes: as wide as the text, or the room there is
    pub text: Rect,
    /// Whether the text is wider than its room: drawn cut at the tail, with an ellipsis
    pub cut: bool,
    /// The note, at the row's right
    pub note: Option<Rect>,
}

/// The window as laid out
#[derive(Clone, Debug, PartialEq)]
pub struct Layout {
    pub width: i32,
    pub height: i32,
    pub rows: Vec<Row>,
    /// The selected row's bar, when a candidate is selected; its ends are fully rounded
    pub selection: Option<Rect>,
    pub separators: Vec<Rect>,
    pub indicator: Option<Indicator>,
}

/// Lays out the candidates of a page, `measured`, the `selected` one among them: the window as wide as the widest
/// candidate and its note, but at least `metrics.minimum_width` (the rows) and at most `maximum_width` (the whole
/// window); a text wider than that is cut. The rows are the page's; when the page starts at `first` of `total`
/// candidates and does not show them all, the scroll indicator's area is added at the right
pub fn lay_out(
    measured: &[Measured],
    numbered: bool,
    selected: Option<usize>,
    first: usize,
    total: usize,
    maximum_width: i32,
    metrics: &Metrics,
) -> Layout {
    let scrolls = total > measured.len();
    let indicator_area = if scrolls { metrics.indicator_area_width } else { 0 };
    let text_left = metrics.leading_inset + if numbered { metrics.number_column_width } else { 0 };
    let note_part = |note: i32| if note > 0 { metrics.note_gap + note } else { 0 };
    let widest = measured.iter().map(|row| row.text + note_part(row.note)).max().unwrap_or(0);
    let content = text_left + widest + metrics.trailing_inset;
    let rows_width = content.max(metrics.minimum_width).min((maximum_width - indicator_area).max(0));
    let width = rows_width + indicator_area;
    let height = 2 * metrics.vertical_padding + measured.len() as i32 * metrics.row_height;

    let rows: Vec<Row> = measured
        .iter()
        .enumerate()
        .map(|(index, row)| {
            let top = metrics.vertical_padding + index as i32 * metrics.row_height;
            let bounds = Rect::new(0, top, rows_width, top + metrics.row_height);
            let number = numbered.then(|| Rect::new(metrics.leading_inset, top, text_left, bounds.bottom));
            let note = (row.note > 0).then(|| {
                let right = rows_width - metrics.trailing_inset;
                Rect::new(right - row.note, top, right, bounds.bottom)
            });
            let end = match note {
                Some(note) => note.left - metrics.note_gap,
                None => rows_width - metrics.trailing_inset,
            }
            .max(text_left);
            let right = (text_left + row.text).min(end);
            Row { bounds, number, text: Rect::new(text_left, top, right, bounds.bottom), cut: row.text > end - text_left, note }
        })
        .collect();

    let selection = selected.and_then(|index| rows.get(index)).map(|row| {
        let top = row.bounds.top + (metrics.row_height - metrics.selection_thickness) / 2;
        Rect::new(metrics.selection_inset, top, rows_width - metrics.selection_inset, top + metrics.selection_thickness)
    });
    let count = rows.len() as i64;
    let separators = rows
        .iter()
        .enumerate()
        .filter(|(index, _)| shows_separator(*index as i64, count, selected.map(|selected| selected as i64)))
        .map(|(_, row)| {
            let bottom = row.bounds.bottom;
            Rect::new(metrics.separator_side_inset, bottom - metrics.separator_width, rows_width - metrics.separator_side_inset, bottom)
        })
        .collect();
    let indicator = scrolls
        .then(|| {
            rows_scroll_indicator(
                width.into(),
                height.into(),
                metrics.indicator_area_width.into(),
                metrics.indicator_thickness.into(),
                metrics.indicator_end_inset.into(),
                first as i64,
                count,
                total as i64,
            )
        })
        .flatten();
    Layout { width, height, rows, selection, separators, indicator }
}

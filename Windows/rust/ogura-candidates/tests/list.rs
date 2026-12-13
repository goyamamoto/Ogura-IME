use ogura_candidates::list::*;
use ogura_candidates::look::{blend, Metrics, Palette};
use ogura_candidates::raster::{Canvas, Shape};
use ogura_candidates::{page, Rect};

fn area(left: f64, top: f64, right: f64, bottom: f64) -> Area {
    Area { left, top, right, bottom }
}

fn texts(widths: &[i32]) -> Vec<Measured> {
    widths.iter().map(|&text| Measured { text, note: 0 }).collect()
}

const BASE: Metrics = Metrics::BASE;

// From Ogura's Core (CandidateListGeometryTests.swift): the thumb is as long as the shown part of the track and starts
// where the shown candidates start; nothing to scroll, no thumb
#[test]
fn the_thumb() {
    assert_eq!(thumb(180.0, 0, 9, 18), Some(Thumb { offset: 0.0, length: 90.0 }));
    assert_eq!(thumb(180.0, 9, 9, 18), Some(Thumb { offset: 90.0, length: 90.0 }));
    assert_eq!(thumb(180.0, 3, 9, 36), Some(Thumb { offset: 15.0, length: 45.0 }));
    // A first past the end is held so that the thumb ends at the track's end
    assert_eq!(thumb(180.0, 30, 9, 18), Some(Thumb { offset: 90.0, length: 90.0 }));
    assert_eq!(thumb(180.0, -2, 9, 18), Some(Thumb { offset: 0.0, length: 90.0 }));
    assert_eq!(thumb(180.0, 0, 9, 9), None);
    assert_eq!(thumb(180.0, 0, 0, 0), None);
}

// From Ogura's Core: a separator between each two neighbouring candidates, except beside the selected one
#[test]
fn the_separators() {
    let shown: Vec<bool> = (0..5).map(|index| shows_separator(index, 5, None)).collect();
    assert_eq!(shown, [true, true, true, true, false]);
    let selected_second: Vec<bool> = (0..5).map(|index| shows_separator(index, 5, Some(1))).collect();
    assert_eq!(selected_second, [false, false, true, true, false]);
    let selected_first: Vec<bool> = (0..5).map(|index| shows_separator(index, 5, Some(0))).collect();
    assert_eq!(selected_first, [false, true, true, true, false]);
    assert!(!shows_separator(-1, 5, None));
    assert!(!shows_separator(0, 1, None));
}

// From Ogura's Core: a bar down the right edge, centered in its area, the thumb at the top for the first rows and at the
// bottom for the last; none when every row is shown
#[test]
fn the_rows_scroll_indicator() {
    let first = rows_scroll_indicator(200.0, 256.0, 12.0, 6.0, 8.0, 0, 9, 18).unwrap();
    assert_eq!(first.track, area(191.0, 8.0, 197.0, 248.0));
    assert_eq!(first.thumb, area(191.0, 8.0, 197.0, 128.0));
    let last = rows_scroll_indicator(200.0, 256.0, 12.0, 6.0, 8.0, 9, 9, 18).unwrap();
    assert_eq!(last.thumb.bottom, last.track.bottom);
    assert_eq!(rows_scroll_indicator(200.0, 256.0, 12.0, 6.0, 8.0, 0, 9, 9), None);
}

// A short word: the window as wide as the widest candidate, a row each, the number before the text, the selected row's
// bar inside it, a separator only where neither neighbour is selected
#[test]
fn a_few_short_candidates() {
    let layout = lay_out(&texts(&[40, 60, 50]), true, Some(0), 0, 3, 400, &BASE);
    // 12 + 14 before the text, 12 after it
    assert_eq!((layout.width, layout.height), (26 + 60 + 12, 2 + 3 * 28 + 2));
    let row = layout.rows[0];
    assert_eq!(row.bounds, Rect::new(0, 2, 98, 30));
    assert_eq!(row.number, Some(Rect::new(12, 2, 26, 30)));
    assert_eq!(row.text, Rect::new(26, 2, 66, 30));
    assert!(!row.cut);
    assert_eq!(layout.rows[2].bounds, Rect::new(0, 58, 98, 86));
    assert_eq!(layout.selection, Some(Rect::new(4, 4, 94, 28)));
    assert_eq!(layout.separators, [Rect::new(8, 57, 90, 58)]);
    assert_eq!(layout.indicator, None);
}

// Narrow candidates: the rows are the minimum's width; without numbers the text starts at the leading inset
#[test]
fn narrow_candidates_take_the_minimum_width() {
    let layout = lay_out(&texts(&[20]), false, None, 0, 1, 400, &BASE);
    assert_eq!((layout.width, layout.height), (96, 32));
    assert_eq!(layout.rows[0].number, None);
    assert_eq!(layout.rows[0].text, Rect::new(12, 2, 32, 30));
    assert_eq!((layout.selection, layout.separators.len()), (None, 0));
}

// A candidate wider than the maximum: the window is the maximum, the text is cut where its room ends, one line each
#[test]
fn a_candidate_wider_than_the_maximum_is_cut() {
    let layout = lay_out(&texts(&[30, 2000]), true, Some(1), 0, 2, 400, &BASE);
    assert_eq!(layout.width, 400);
    assert_eq!((layout.rows[1].text, layout.rows[1].cut), (Rect::new(26, 30, 388, 58), true));
    assert_eq!((layout.rows[0].text, layout.rows[0].cut), (Rect::new(26, 2, 56, 30), false));
    assert!(layout.rows.iter().all(|row| row.bounds.height() == 28));
    // Exactly fitting is not cut
    let exact = lay_out(&texts(&[400 - 26 - 12]), true, None, 0, 1, 400, &BASE);
    assert_eq!((exact.width, exact.rows[0].cut), (400, false));
    // With the scroll indicator's area the whole window is still the maximum
    let scrolled = lay_out(&texts(&[30, 2000]), true, Some(1), 0, 20, 400, &BASE);
    assert_eq!(scrolled.width, 400);
    assert_eq!((scrolled.rows[1].bounds.right, scrolled.rows[1].text.right), (388, 376));
    assert!(scrolled.indicator.unwrap().track.right <= 400.0);
}

// More candidates than a page: nine rows and the indicator; the second page's thumb in the track's middle, the last
// (shorter) page's at its end
#[test]
fn more_candidates_than_a_page() {
    let shown = page(20, Some(9), 9).unwrap();
    assert_eq!((shown.start, shown.end, shown.highlighted), (9, 18, Some(0)));
    let layout = lay_out(&texts(&[50; 9]), true, shown.highlighted, shown.start, shown.total, 400, &BASE);
    // The minimum's rows and the indicator's area
    assert_eq!((layout.width, layout.height), (96 + 12, 2 + 9 * 28 + 2));
    let indicator = layout.indicator.unwrap();
    assert_eq!(indicator.track, area(99.0, 8.0, 105.0, 248.0));
    assert_eq!(indicator.thumb, area(99.0, 116.0, 105.0, 224.0));
    assert_eq!(layout.rows[0].bounds.right, 96);

    let last = page(20, Some(19), 9).unwrap();
    let layout = lay_out(&texts(&[50; 2]), true, last.highlighted, last.start, last.total, 400, &BASE);
    assert_eq!(layout.height, 2 + 2 * 28 + 2);
    let indicator = layout.indicator.unwrap();
    assert!((indicator.thumb.bottom - indicator.track.bottom).abs() < 1e-9);

    // One page: no indicator, no area for it
    let one = lay_out(&texts(&[50; 9]), true, Some(3), 0, 9, 400, &BASE);
    assert_eq!((one.width, one.indicator), (96, None));
}

// Fewer candidates, fewer rows
#[test]
fn a_page_of_fewer_than_nine() {
    for count in 1..=9 {
        let layout = lay_out(&texts(&vec![50; count]), true, Some(0), 0, count, 400, &BASE);
        assert_eq!(layout.rows.len(), count);
        assert_eq!(layout.height, 4 + 28 * count as i32);
        assert_eq!(layout.separators.len(), count.saturating_sub(2));
    }
}

// A note goes at the row's right and keeps its width; the text is cut before it
#[test]
fn notes_at_the_right() {
    let measured = [Measured { text: 60, note: 30 }, Measured { text: 40, note: 0 }];
    let layout = lay_out(&measured, true, None, 0, 2, 400, &BASE);
    assert_eq!(layout.width, 26 + 60 + 16 + 30 + 12);
    assert_eq!(layout.rows[0].note, Some(Rect::new(102, 2, 132, 30)));
    assert_eq!((layout.rows[0].text.right, layout.rows[0].cut), (86, false));
    assert_eq!(layout.rows[1].note, None);
    let narrow = lay_out(&measured, true, None, 0, 2, 120, &BASE);
    assert_eq!(narrow.rows[0].note, Some(Rect::new(78, 2, 108, 30)));
    assert_eq!((narrow.rows[0].text, narrow.rows[0].cut), (Rect::new(26, 2, 62, 30), true));
}

// The Mac's sizes at 100, 125, 150 and 200 %
#[test]
fn sizes_scaled_by_the_dots_per_inch() {
    assert_eq!(Metrics::at(96), BASE);
    let at = |dpi| {
        let m = Metrics::at(dpi);
        [m.text_size, m.number_size, m.row_height, m.vertical_padding, m.selection_thickness, m.leading_inset,
            m.number_column_width, m.trailing_inset, m.minimum_width, m.indicator_area_width, m.indicator_thickness,
            m.corner_radius, m.separator_width]
    };
    assert_eq!(at(120), [20, 13, 35, 3, 30, 15, 18, 15, 120, 15, 8, 15, 1]);
    assert_eq!(at(144), [24, 15, 42, 3, 36, 18, 21, 18, 144, 18, 9, 18, 2]);
    assert_eq!(at(192), [32, 20, 56, 4, 48, 24, 28, 24, 192, 24, 12, 24, 2]);

    // Nine rows of the same candidates, and one too wide for half of a 1920-pixel screen
    for (dpi, height, text_left) in [(96, 256, 26), (120, 321, 33), (144, 384, 39), (192, 512, 52)] {
        let metrics = Metrics::at(dpi);
        let layout = lay_out(&texts(&[200; 9]), true, Some(0), 0, 9, 960, &metrics);
        assert_eq!(layout.height, height, "{dpi}");
        assert_eq!(layout.rows[0].text.left, text_left, "{dpi}");
        assert_eq!(layout.width, text_left + 200 + metrics.trailing_inset, "{dpi}");
        let long = lay_out(&texts(&[5000]), true, Some(0), 0, 1, 960, &metrics);
        assert_eq!((long.width, long.rows[0].cut), (960, true), "{dpi}");
    }
}

// The list placed as before: below the clause from its left, above it near the bottom, moved left at the right edge;
// with a long candidate, no wider than half the work area
#[test]
fn the_list_placed_at_the_edges() {
    let work = Rect::new(0, 0, 800, 560);
    let layout = lay_out(&texts(&[120; 9]), true, Some(0), 0, 20, work.width() / 2, &BASE);
    let (width, height) = (layout.width, layout.height);
    assert_eq!((width, height), (26 + 120 + 12 + 12, 256));
    let near_bottom = ogura_candidates::place(Rect::new(100, 500, 140, 520), width, height, work, 2);
    assert_eq!(near_bottom, Rect::new(100, 500 - 2 - 256, 100 + width, 498));
    let near_right = ogura_candidates::place(Rect::new(760, 100, 790, 120), width, height, work, 2);
    assert_eq!(near_right, Rect::new(800 - width, 122, 800, 378));
    let long = lay_out(&texts(&[3000]), true, Some(0), 0, 1, work.width() / 2, &BASE);
    let placed = ogura_candidates::place(Rect::new(700, 100, 760, 120), long.width, long.height, work, 2);
    assert_eq!(placed, Rect::new(400, 122, 800, 122 + 32));
}

#[test]
fn colours_on_the_background() {
    assert_eq!(blend(0xFFFFFF, 0x000000, 0.5), 0x808080);
    assert_eq!(blend(0x123456, 0xABCDEF, 1.0), 0x123456);
    assert_eq!(blend(0x123456, 0xABCDEF, 0.0), 0xABCDEF);
    let light = Palette::new(false, 0x0078D7, 0xFFFFFF);
    assert_eq!((light.background, light.text, light.selection), (0xF8F8F8, 0x252525, 0x0078D7));
    let dark = Palette::new(true, 0x0078D7, 0xFFFFFF);
    assert_eq!((dark.background, dark.text), (0x2B2B2B, 0xDFDFDF));
    // The numbers are quieter than the text, on both
    assert!(light.number & 0xFF > light.text & 0xFF);
    assert!(dark.number & 0xFF < dark.text & 0xFF);
}

#[test]
fn shapes_cover_pixels_by_their_edges() {
    let square = Shape::new(area(2.0, 2.0, 6.0, 6.0), 0.0);
    assert_eq!((square.coverage(2, 2), square.coverage(5, 5)), (1.0, 1.0));
    assert_eq!((square.coverage(1, 2), square.coverage(6, 5)), (0.0, 0.0));
    let half = Shape::new(area(2.5, 0.0, 6.0, 4.0), 0.0);
    assert_eq!(half.coverage(2, 1), 0.5);
    // A circle: nothing at the square's corner, all at the centre, part on the edge
    let circle = Shape::capsule(Rect::new(0, 0, 24, 24));
    assert_eq!(circle.radius, 12.0);
    assert_eq!((circle.coverage(0, 0), circle.coverage(12, 12)), (0.0, 1.0));
    let edge = circle.coverage(3, 3);
    assert!(edge > 0.0 && edge < 1.0, "{edge}");
    assert_eq!(Shape::new(area(4.0, 4.0, 4.0, 8.0), 0.0).coverage(4, 5), 0.0);
}

#[test]
fn a_canvas_fills_and_clips() {
    let mut pixels = vec![0u32; 4];
    assert!(Canvas::new(&mut pixels, 3, 1).is_none());
    let mut canvas = Canvas::new(&mut pixels, 4, 1).unwrap();
    canvas.fill_all(0xFFFFFF);
    canvas.fill(&Shape::new(area(1.0, 0.0, 2.5, 1.0), 0.0), 0x000000);
    assert_eq!([canvas.pixel(0, 0), canvas.pixel(1, 0), canvas.pixel(2, 0), canvas.pixel(3, 0)], [0xFFFFFF, 0, 0x808080, 0xFFFFFF]);

    // Alpha from the shape, the colour premultiplied; a pixel whose alpha GDI cleared inside the shape is opaque again
    let mut pixels = vec![0x00FF_FFFF, 0x00FF_FFFF, 0x0012_3456];
    let mut canvas = Canvas::new(&mut pixels, 3, 1).unwrap();
    canvas.clip(&Shape::new(area(1.0, 0.0, 3.0, 1.0), 0.0));
    assert_eq!([canvas.pixel(0, 0), canvas.pixel(1, 0), canvas.pixel(2, 0)], [0, 0xFFFF_FFFF, 0xFF12_3456]);
    let mut pixels = vec![0x00FF_FFFF];
    let mut canvas = Canvas::new(&mut pixels, 1, 1).unwrap();
    canvas.clip(&Shape::new(area(0.5, 0.0, 1.0, 1.0), 0.0));
    assert_eq!(canvas.pixel(0, 0), 0x8080_8080);
}

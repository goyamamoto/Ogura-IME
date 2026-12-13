//! The window's shapes as pixels: rounded rectangles with smooth edges (the window's corners, the selection, the scroll
//! indicator), on the pixels of a 32-bit DIB that the window then shows with per-pixel alpha (`UpdateLayeredWindow`).
//! GDI draws the text on the same pixels in between: it draws no smooth rounded shapes, and its text clears the alpha,
//! which `Canvas::clip` sets again at the end.

use crate::list::Area;

/// A rectangle with rounded corners, in fractions of a pixel
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Shape {
    pub area: Area,
    pub radius: f64,
}

impl Shape {
    pub fn new(area: impl Into<Area>, radius: f64) -> Self {
        Self { area: area.into(), radius }
    }

    /// Fully rounded ends
    pub fn capsule(area: impl Into<Area>) -> Self {
        let area = area.into();
        Self { area, radius: (area.right - area.left).min(area.bottom - area.top) / 2.0 }
    }

    /// How much of the pixel at column `x`, row `y` the shape covers, from 0 to 1: one minus the distance of the
    /// pixel's centre from the edge, half a pixel either side of it
    pub fn coverage(&self, x: i32, y: i32) -> f64 {
        let Area { left, top, right, bottom } = self.area;
        if right <= left || bottom <= top {
            return 0.0;
        }
        let (half_width, half_height) = ((right - left) / 2.0, (bottom - top) / 2.0);
        let radius = self.radius.clamp(0.0, half_width.min(half_height));
        let dx = (f64::from(x) + 0.5 - (left + half_width)).abs() - (half_width - radius);
        let dy = (f64::from(y) + 0.5 - (top + half_height)).abs() - (half_height - radius);
        let outside = dx.max(0.0).hypot(dy.max(0.0));
        let inside = dx.max(dy).min(0.0);
        (0.5 - (outside + inside - radius)).clamp(0.0, 1.0)
    }
}

/// Pixels as a top-down 32-bit DIB keeps them: 0xAARRGGBB, a row after another
pub struct Canvas<'a> {
    pixels: &'a mut [u32],
    width: usize,
    height: usize,
}

impl<'a> Canvas<'a> {
    /// None when `pixels` is not `width` × `height`
    pub fn new(pixels: &'a mut [u32], width: usize, height: usize) -> Option<Self> {
        (pixels.len() == width * height).then_some(Self { pixels, width, height })
    }

    pub fn pixel(&self, x: usize, y: usize) -> u32 {
        self.pixels[y * self.width + x]
    }

    /// Every pixel `rgb` (0xRRGGBB)
    pub fn fill_all(&mut self, rgb: u32) {
        self.pixels.fill(rgb & 0xFF_FFFF);
    }

    /// The shape in `rgb`, its edges laid over what is there by how much of each pixel it covers
    pub fn fill(&mut self, shape: &Shape, rgb: u32) {
        let (columns, rows) = self.span(shape);
        for y in rows {
            for x in columns.clone() {
                let coverage = shape.coverage(x as i32, y as i32);
                if coverage > 0.0 {
                    let pixel = &mut self.pixels[y * self.width + x];
                    *pixel = crate::look::blend(rgb, *pixel & 0xFF_FFFF, coverage as f32);
                }
            }
        }
    }

    /// Only the shape is seen: each pixel's alpha is how much of it the shape covers, and its colour is premultiplied
    /// by that, as `UpdateLayeredWindow` takes it
    pub fn clip(&mut self, shape: &Shape) {
        for y in 0..self.height {
            for x in 0..self.width {
                let alpha = (shape.coverage(x as i32, y as i32) * 255.0).round() as u32;
                let pixel = &mut self.pixels[y * self.width + x];
                let channel = |shift: u32| ((((*pixel >> shift) & 0xFF) * alpha + 127) / 255) << shift;
                *pixel = (alpha << 24) | channel(16) | channel(8) | channel(0);
            }
        }
    }

    /// The columns and rows a shape may touch, inside the canvas
    fn span(&self, shape: &Shape) -> (std::ops::Range<usize>, std::ops::Range<usize>) {
        let clamp = |value: f64, end: usize| (value.max(0.0) as usize).min(end);
        let Area { left, top, right, bottom } = shape.area;
        (
            clamp(left.floor(), self.width)..clamp(right.ceil(), self.width),
            clamp(top.floor(), self.height)..clamp(bottom.ceil(), self.height),
        )
    }
}

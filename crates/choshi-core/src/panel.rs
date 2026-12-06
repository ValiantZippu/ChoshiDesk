//! Panel metrics reported by the Android client at link start.
//!
//! The engine used to size every virtual display as 16:10 2560x1600 because it
//! only ever saw one tablet. These types turn whatever the device reports into
//! the mode the Windows display should expose, including the portrait/landscape
//! swap, so a 20:9 phone or a 4:3 tablet is matched instead of letterboxed.

use serde::{Deserialize, Serialize};

use crate::{ChoshiError, Result};

/// Refresh the virtual display is published with until a device asks otherwise.
pub const DEFAULT_REFRESH_HZ: u32 = 60;

/// Smallest mode worth creating; below this the picture is unusable.
pub const MIN_MODE_WIDTH: u32 = 320;
pub const MIN_MODE_HEIGHT: u32 = 200;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Orientation {
    Landscape,
    Portrait,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct PanelMetrics {
    pub width_px: u32,
    pub height_px: u32,
    #[serde(default)]
    pub density_dpi: u32,
    /// `Surface.ROTATION_*` in degrees: 0, 90, 180 or 270.
    #[serde(default)]
    pub rotation: u16,
    #[serde(default)]
    pub is_foldable: bool,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub fold_state: Option<String>,
}

pub fn parse_metrics(json: &str) -> Result<PanelMetrics> {
    let metrics: PanelMetrics = serde_json::from_str(json)
        .map_err(|err| ChoshiError::InvalidPanel(err.to_string()))?;
    metrics.validate()?;
    Ok(metrics)
}

impl PanelMetrics {
    pub fn validate(&self) -> Result<()> {
        if self.width_px < MIN_MODE_WIDTH || self.height_px < MIN_MODE_HEIGHT {
            return Err(ChoshiError::InvalidPanel(format!(
                "panel is {}x{}, smaller than {}x{}",
                self.width_px, self.height_px, MIN_MODE_WIDTH, MIN_MODE_HEIGHT
            )));
        }
        if !matches!(self.rotation, 0 | 90 | 180 | 270) {
            return Err(ChoshiError::InvalidPanel(format!(
                "rotation must be 0, 90, 180 or 270, got {}",
                self.rotation
            )));
        }
        Ok(())
    }

    /// The panel in its current orientation. Android reports the natural size
    /// and the rotation separately, so a portrait phone shows up as a taller
    /// mode only after this swap.
    pub fn current(&self) -> (u32, u32) {
        if matches!(self.rotation, 90 | 270) {
            (self.height_px, self.width_px)
        } else {
            (self.width_px, self.height_px)
        }
    }

    pub fn orientation(&self) -> Orientation {
        let (width, height) = self.current();
        if height > width {
            Orientation::Portrait
        } else {
            Orientation::Landscape
        }
    }

    pub fn mode(&self) -> PanelMode {
        let (width, height) = self.current();
        PanelMode {
            width,
            height,
            density_dpi: self.density_dpi,
            refresh_hz: DEFAULT_REFRESH_HZ,
        }
    }

    /// True when the panel is wider than 16:10, which is where the old fixed
    /// preset left black bars on a phone.
    pub fn wider_than_16_10(&self) -> bool {
        let (width, height) = self.current();
        width as u64 * 10 > height as u64 * 16
    }

    pub fn aspect_label(&self) -> String {
        let (width, height) = self.current();
        aspect_label(width, height)
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize)]
pub struct PanelMode {
    pub width: u32,
    pub height: u32,
    pub density_dpi: u32,
    pub refresh_hz: u32,
}

/// Named ratios people recognise, checked before falling back to the reduced
/// fraction so 2560x1600 reads `16:10` rather than `8:5`.
const NAMED_RATIOS: [(u64, u64, &str); 8] = [
    (16, 10, "16:10"),
    (16, 9, "16:9"),
    (18, 9, "18:9"),
    (19, 9, "19:9"),
    (20, 9, "20:9"),
    (21, 9, "21:9"),
    (4, 3, "4:3"),
    (3, 2, "3:2"),
];

pub fn aspect_label(width: u32, height: u32) -> String {
    if width == 0 || height == 0 {
        return "unknown".to_owned();
    }
    for (named_width, named_height, label) in NAMED_RATIOS {
        if width as u64 * named_height == height as u64 * named_width {
            return label.to_owned();
        }
    }
    let divisor = gcd(width, height);
    format!("{}:{}", width / divisor, height / divisor)
}

fn gcd(mut a: u32, mut b: u32) -> u32 {
    while b != 0 {
        let remainder = a % b;
        a = b;
        b = remainder;
    }
    a.max(1)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn panel(width: u32, height: u32, rotation: u16) -> PanelMetrics {
        PanelMetrics {
            width_px: width,
            height_px: height,
            density_dpi: 264,
            rotation,
            is_foldable: false,
            fold_state: None,
        }
    }

    #[test]
    fn natural_panels_keep_their_aspect() {
        assert_eq!(panel(2560, 1600, 0).aspect_label(), "16:10");
        assert_eq!(panel(1920, 1080, 0).aspect_label(), "16:9");
        assert_eq!(panel(2400, 1080, 0).aspect_label(), "20:9");
        assert_eq!(panel(1024, 768, 0).aspect_label(), "4:3");
    }

    #[test]
    fn rotation_swaps_the_published_mode() {
        let portrait = panel(2400, 1080, 90);
        assert_eq!(portrait.current(), (1080, 2400));
        assert_eq!(portrait.orientation(), Orientation::Portrait);
        assert_eq!(portrait.mode().width, 1080);
        assert_eq!(portrait.mode().height, 2400);
        assert_eq!(panel(1080, 2400, 270).current(), (2400, 1080));
        assert_eq!(panel(1080, 2400, 270).orientation(), Orientation::Landscape);
    }

    #[test]
    fn mode_carries_density_and_default_refresh() {
        let mode = panel(1920, 1200, 0).mode();
        assert_eq!(mode.width, 1920);
        assert_eq!(mode.height, 1200);
        assert_eq!(mode.density_dpi, 264);
        assert_eq!(mode.refresh_hz, DEFAULT_REFRESH_HZ);
    }

    #[test]
    fn metrics_json_round_trips_and_validates() {
        let json = r#"{"width_px":2560,"height_px":1600,"density_dpi":287,
            "rotation":0,"is_foldable":true,"fold_state":"unfolded"}"#;
        let metrics = parse_metrics(json).expect("valid metrics");
        assert_eq!(metrics.mode().width, 2560);
        assert!(metrics.is_foldable);
        assert_eq!(metrics.fold_state.as_deref(), Some("unfolded"));

        assert!(parse_metrics(r#"{"width_px":100,"height_px":1600}"#).is_err());
        assert!(parse_metrics(
            r#"{"width_px":1280,"height_px":800,"rotation":45}"#
        )
        .is_err());
        assert!(parse_metrics("not json").is_err());
    }

    #[test]
    fn phone_panels_are_flagged_as_wider_than_the_old_preset() {
        assert!(panel(2400, 1080, 0).wider_than_16_10());
        assert!(!panel(2560, 1600, 0).wider_than_16_10());
        assert!(!panel(2560, 1920, 0).wider_than_16_10());
        assert!(panel(2560, 1440, 0).wider_than_16_10());
    }
}

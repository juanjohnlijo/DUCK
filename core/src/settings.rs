//! User settings, persisted as JSON in ~/Library/Application Support/DUCK/settings.json.

use serde::{Deserialize, Serialize};

use crate::detect::{AppConfig, default_apps, sanitize_apps};

/// How DUCK decides when to lower the music during a call.
pub const MODE_SPEECH: u32 = 0; // duck only while the other person speaks
pub const MODE_WHOLE_CALL: u32 = 1; // duck for the entire call

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(default)]
pub struct Settings {
    /// Automatic ducking on calls.
    pub auto_enabled: bool,
    /// MODE_SPEECH or MODE_WHOLE_CALL.
    pub mode: u32,
    /// Music volume while ducked, 0.0..=1.0 (0.2 = 20 %).
    pub duck_level: f32,
    /// Speech detection sensitivity, 0.0 (strict) ..= 1.0 (very sensitive).
    pub sensitivity: f32,
    /// Fade-down time in ms (how quickly music lowers).
    pub attack_ms: f32,
    /// Fade-up time in ms (how quickly music returns).
    pub release_ms: f32,
    /// Silence needed before the music starts coming back, in ms.
    pub hold_ms: f32,
    /// Speech needed before ducking triggers, in ms.
    pub min_speech_ms: f32,
    /// Legacy (v0.1) "other call apps" switch. Only used to migrate into `apps`.
    pub other_apps: bool,
    /// The user's calling apps, in priority order. None only in files written by v0.1.
    #[serde(default)]
    pub apps: Option<Vec<AppConfig>>,
    /// Launch DUCK at login (applied by the Swift layer via SMAppService).
    pub launch_at_login: bool,
}

impl Default for Settings {
    fn default() -> Self {
        Settings {
            auto_enabled: true,
            mode: MODE_SPEECH,
            duck_level: 0.20,
            sensitivity: 0.55,
            attack_ms: 120.0,
            release_ms: 900.0,
            hold_ms: 600.0,
            min_speech_ms: 120.0,
            other_apps: false,
            apps: Some(default_apps(false)),
            launch_at_login: false,
        }
    }
}

impl Settings {
    /// Clamp every field to a safe range so a hand-edited file can't break audio.
    pub fn sanitized(mut self) -> Self {
        fn c(v: f32, lo: f32, hi: f32, d: f32) -> f32 {
            if v.is_finite() { v.clamp(lo, hi) } else { d }
        }
        let d = Settings::default();
        self.mode = if self.mode > MODE_WHOLE_CALL { MODE_SPEECH } else { self.mode };
        self.duck_level = c(self.duck_level, 0.0, 1.0, d.duck_level);
        self.sensitivity = c(self.sensitivity, 0.0, 1.0, d.sensitivity);
        self.attack_ms = c(self.attack_ms, 10.0, 5000.0, d.attack_ms);
        self.release_ms = c(self.release_ms, 10.0, 10000.0, d.release_ms);
        self.hold_ms = c(self.hold_ms, 0.0, 5000.0, d.hold_ms);
        self.min_speech_ms = c(self.min_speech_ms, 0.0, 2000.0, d.min_speech_ms);
        let apps = self.apps.take().unwrap_or_else(|| default_apps(self.other_apps));
        self.apps = Some(sanitize_apps(apps));
        self
    }

    pub fn from_json(s: &str) -> Settings {
        serde_json::from_str::<Settings>(s).unwrap_or_default().sanitized()
    }

    pub fn to_json(&self) -> String {
        serde_json::to_string_pretty(self).unwrap_or_else(|_| "{}".into())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn roundtrip_and_defaults_for_missing_keys() {
        let s = Settings { duck_level: 0.35, ..Default::default() };
        assert_eq!(Settings::from_json(&s.to_json()), s);
        let partial = Settings::from_json(r#"{"duck_level":0.5}"#);
        assert_eq!(partial.duck_level, 0.5);
        assert_eq!(partial.attack_ms, Settings::default().attack_ms);
    }

    #[test]
    fn garbage_is_clamped() {
        let s = Settings::from_json(r#"{"duck_level":7,"attack_ms":-3,"mode":9}"#);
        assert_eq!(s.duck_level, 1.0);
        assert_eq!(s.attack_ms, 10.0);
        assert_eq!(s.mode, MODE_SPEECH);
        assert_eq!(Settings::from_json("not json"), Settings::default());
    }

    #[test]
    fn v01_files_migrate_to_app_list() {
        let old = Settings::from_json(r#"{"duck_level":0.3}"#);
        assert_eq!(old.apps.as_ref().unwrap().len(), 1);
        let old_beta = Settings::from_json(r#"{"other_apps":true}"#);
        assert!(old_beta.apps.as_ref().unwrap().iter().any(|a| a.id == "discord"));
    }
}

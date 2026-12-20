//! Call detection rules.
//!
//! macOS exposes, per audio client process, whether it is capturing from a microphone
//! (`kAudioProcessPropertyIsRunningInput`). A call = an enabled calling app (or a browser
//! with an enabled calling site open) that is *capturing the microphone*. Watching Reels or
//! videos, notifications and music never open the microphone, so they never trigger.

use serde::{Deserialize, Serialize};

// ---------------------------------------------------------------- browsers

/// What a process family is, for detection purposes.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
#[repr(i32)]
pub enum Kind {
    Unknown = 0,
    /// Browser whose tab URLs can be read through AppleScript.
    Browser = 1,
    /// Browser without AppleScript tab access (Firefox): cannot confirm the site.
    OpaqueBrowser = 3,
}

pub struct Family {
    pub name: &'static str,
    /// App name used for AppleScript (`tell application "<script>"`).
    pub script: &'static str,
    /// Bundle-ID prefixes owned by this family (helpers, GPU/audio processes).
    pub prefixes: &'static [&'static str],
    pub kind: Kind,
}

pub static FAMILIES: &[Family] = &[
    Family { name: "Google Chrome", script: "Google Chrome", prefixes: &["com.google.Chrome"], kind: Kind::Browser },
    Family { name: "Safari", script: "Safari", prefixes: &["com.apple.Safari", "com.apple.WebKit"], kind: Kind::Browser },
    Family { name: "Arc", script: "Arc", prefixes: &["company.thebrowser.Browser"], kind: Kind::Browser },
    Family { name: "Brave", script: "Brave Browser", prefixes: &["com.brave.Browser"], kind: Kind::Browser },
    Family { name: "Microsoft Edge", script: "Microsoft Edge", prefixes: &["com.microsoft.edgemac"], kind: Kind::Browser },
    Family { name: "Vivaldi", script: "Vivaldi", prefixes: &["com.vivaldi.Vivaldi"], kind: Kind::Browser },
    Family { name: "Opera", script: "Opera", prefixes: &["com.operasoftware.Opera"], kind: Kind::Browser },
    Family { name: "Firefox", script: "", prefixes: &["org.mozilla.firefox"], kind: Kind::OpaqueBrowser },
];

fn owns(prefix: &str, bundle_id: &str) -> bool {
    !prefix.is_empty()
        && (bundle_id == prefix || (bundle_id.len() > prefix.len() && bundle_id.starts_with(prefix) && bundle_id.as_bytes()[prefix.len()] == b'.'))
}

/// Index of the browser family owning `bundle_id`, if any.
pub fn family_of(bundle_id: &str) -> Option<usize> {
    FAMILIES.iter().position(|f| f.prefixes.iter().any(|p| owns(p, bundle_id)))
}

// ---------------------------------------------------------------- calling apps

/// How well DUCK can support an app on macOS. Shown to the user as-is.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Support {
    /// Mic use reliably means a call, and the app's output can be tapped.
    Automatic,
    /// Detectable in principle, but the audio path is unusual (system service).
    Experimental,
    /// The service no longer exists.
    Discontinued,
    /// User-defined app or site.
    Custom,
}

pub struct CatalogApp {
    pub id: &'static str,
    pub name: &'static str,
    /// Bundle-ID prefixes of the native app and its helper processes.
    pub bundles: &'static [&'static str],
    /// (host, path prefix) of its web version.
    pub sites: &'static [(&'static str, &'static str)],
    pub support: Support,
    pub note: &'static str,
}

pub static CATALOG: &[CatalogApp] = &[
    CatalogApp { id: "instagram", name: "Instagram", bundles: &["com.burbn.instagram"], sites: &[("instagram.com", "")],
        support: Support::Automatic, note: "Calls on instagram.com in a browser, or in the Instagram app." },
    CatalogApp { id: "whatsapp", name: "WhatsApp", bundles: &["net.whatsapp.WhatsApp", "desktop.WhatsApp"], sites: &[("web.whatsapp.com", "")],
        support: Support::Automatic, note: "Recording a voice message also uses the mic. Music only ducks if WhatsApp plays speech back." },
    CatalogApp { id: "discord", name: "Discord", bundles: &["com.hnc.Discord"], sites: &[("discord.com", "/channels")],
        support: Support::Automatic, note: "Active while you're connected to a voice channel or call." },
    CatalogApp { id: "telegram", name: "Telegram", bundles: &["ru.keepcoder.Telegram", "com.tdesktop.Telegram"], sites: &[("web.telegram.org", "")],
        support: Support::Automatic, note: "Recording a voice message also uses the mic. Music only ducks if Telegram plays speech back." },
    CatalogApp { id: "messenger", name: "Messenger", bundles: &["com.facebook.archon"], sites: &[("messenger.com", ""), ("facebook.com", "/groupcall")],
        support: Support::Automatic, note: "Meta retired the Messenger desktop app. Calls now run on messenger.com." },
    CatalogApp { id: "zoom", name: "Zoom", bundles: &["us.zoom.xos"], sites: &[("app.zoom.us", "/wc")],
        support: Support::Automatic, note: "Active while you're in a meeting with audio connected." },
    CatalogApp { id: "meet", name: "Google Meet", bundles: &[], sites: &[("meet.google.com", "")],
        support: Support::Automatic, note: "Web only. Works in any supported browser." },
    CatalogApp { id: "teams", name: "Microsoft Teams", bundles: &["com.microsoft.teams2", "com.microsoft.teams"], sites: &[("teams.microsoft.com", ""), ("teams.live.com", "")],
        support: Support::Automatic, note: "Active while you're in a meeting or call." },
    CatalogApp { id: "facetime", name: "FaceTime", bundles: &["com.apple.FaceTime", "com.apple.avconferenced"], sites: &[],
        support: Support::Experimental, note: "FaceTime audio runs in a system service (avconferenced), not the FaceTime app. iPhone calls relayed to the Mac use it too. Tapping it is untested." },
    CatalogApp { id: "skype", name: "Skype", bundles: &["com.skype.skype"], sites: &[("web.skype.com", "")],
        support: Support::Discontinued, note: "Microsoft shut Skype down in May 2025. Works only if an old copy still connects." },
    CatalogApp { id: "slack", name: "Slack", bundles: &["com.tinyspeck.slackmacgap"], sites: &[("app.slack.com", "")],
        support: Support::Automatic, note: "Huddles and calls." },
    CatalogApp { id: "signal", name: "Signal", bundles: &["org.whispersystems.signal-desktop"], sites: &[],
        support: Support::Automatic, note: "Desktop app calls." },
];

pub fn catalog(id: &str) -> Option<&'static CatalogApp> { CATALOG.iter().find(|c| c.id == id) }

/// One entry of the user's calling-app list (persisted).
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(default)]
pub struct AppConfig {
    /// Catalog id, or "custom-…" for user-defined apps.
    pub id: String,
    pub enabled: bool,
    /// false = never detect automatically; only manual call mode.
    pub auto_detect: bool,
    /// -1 = global setting, 0 = when they speak, 1 = whole call.
    pub duck_mode: i32,
    /// < 0 = global duck level, else 0..=1.
    pub duck_level: f32,
    /// DUCK has heard speech in a call from this app on this Mac.
    pub verified: bool,
    // custom apps only
    pub name: String,
    pub bundle_id: String,
    pub host: String,
}

impl Default for AppConfig {
    fn default() -> Self {
        AppConfig { id: String::new(), enabled: true, auto_detect: true, duck_mode: -1, duck_level: -1.0, verified: false,
                    name: String::new(), bundle_id: String::new(), host: String::new() }
    }
}

impl AppConfig {
    pub fn builtin(id: &str) -> Self { AppConfig { id: id.into(), ..Default::default() } }
    pub fn is_custom(&self) -> bool { self.id.starts_with("custom-") }

    pub fn sanitized(mut self) -> Option<Self> {
        if !self.is_custom() && catalog(&self.id).is_none() { return None }
        if self.is_custom() {
            self.name = self.name.trim().chars().take(60).collect();
            self.bundle_id = self.bundle_id.trim().to_string();
            self.host = normalize_host(&self.host);
            if self.bundle_id.is_empty() && self.host.is_empty() { return None }
            if self.name.is_empty() { self.name = if self.host.is_empty() { self.bundle_id.clone() } else { self.host.clone() } }
        }
        if !(-1..=1).contains(&self.duck_mode) { self.duck_mode = -1 }
        if !self.duck_level.is_finite() || self.duck_level < 0.0 { self.duck_level = -1.0 } else { self.duck_level = self.duck_level.min(1.0) }
        Some(self)
    }

    pub fn name(&self) -> String {
        if self.is_custom() { self.name.clone() } else { catalog(&self.id).map(|c| c.name.to_string()).unwrap_or_default() }
    }

    pub fn bundles(&self) -> Vec<String> {
        if self.is_custom() {
            if self.bundle_id.is_empty() { vec![] } else { vec![self.bundle_id.clone()] }
        } else {
            catalog(&self.id).map(|c| c.bundles.iter().map(|s| s.to_string()).collect()).unwrap_or_default()
        }
    }

    pub fn sites(&self) -> Vec<(String, String)> {
        if self.is_custom() {
            if self.host.is_empty() { vec![] } else {
                let (h, p) = self.host.split_once('/').map(|(h, p)| (h.to_string(), format!("/{p}"))).unwrap_or((self.host.clone(), String::new()));
                vec![(h, p)]
            }
        } else {
            catalog(&self.id).map(|c| c.sites.iter().map(|(h, p)| (h.to_string(), p.to_string())).collect()).unwrap_or_default()
        }
    }

    pub fn support(&self) -> Support {
        if self.is_custom() { Support::Custom } else { catalog(&self.id).map(|c| c.support).unwrap_or(Support::Custom) }
    }

    pub fn owns_bundle(&self, bundle_id: &str) -> bool {
        self.bundles().iter().any(|p| owns(p, bundle_id))
    }

    pub fn owns_url(&self, url: &str) -> bool {
        let (host, path) = host_path(url);
        self.sites().iter().any(|(h, p)| (host == *h || host.ends_with(&format!(".{h}"))) && path.starts_with(p.as_str()))
    }
}

/// "https://Call.Example.com/x?y" → "call.example.com/x"
fn normalize_host(s: &str) -> String {
    let s = s.trim();
    let rest = s.split_once("://").map(|(_, r)| r).unwrap_or(s);
    let rest = rest.split(['?', '#']).next().unwrap_or("").trim_end_matches('/');
    let (h, p) = rest.split_once('/').unwrap_or((rest, ""));
    let h = h.to_ascii_lowercase();
    let h = h.strip_prefix("www.").unwrap_or(&h).to_string();
    if p.is_empty() { h } else { format!("{h}/{p}") }
}

/// Default list for new installs: Instagram only.
/// Migrates the old "other call apps (beta)" switch: if it was on, every automatic app is added.
pub fn default_apps(other_apps: bool) -> Vec<AppConfig> {
    let mut v = vec![AppConfig::builtin("instagram")];
    if other_apps {
        v.extend(CATALOG.iter().filter(|c| c.id != "instagram" && c.support == Support::Automatic).map(|c| AppConfig::builtin(c.id)));
    }
    v
}

/// Clean a user list: drop unknown/invalid entries and duplicates.
pub fn sanitize_apps(list: Vec<AppConfig>) -> Vec<AppConfig> {
    let mut out: Vec<AppConfig> = vec![];
    for a in list.into_iter().filter_map(AppConfig::sanitized) {
        if !out.iter().any(|o| o.id == a.id) { out.push(a) }
    }
    out
}

/// First enabled, auto-detecting app that owns this native process.
pub fn match_bundle(apps: &[AppConfig], bundle_id: &str) -> Option<usize> {
    apps.iter().position(|a| a.enabled && a.auto_detect && a.owns_bundle(bundle_id))
}

/// First enabled, auto-detecting app whose website this URL is.
pub fn match_url(apps: &[AppConfig], url: &str) -> Option<usize> {
    apps.iter().position(|a| a.enabled && a.auto_detect && a.owns_url(url))
}

/// Split a URL into (host, path) without pulling in a URL crate.
fn host_path(url: &str) -> (String, &str) {
    let rest = url.split_once("://").map(|(_, r)| r).unwrap_or(url);
    let end = rest.find(['/', '?', '#']).unwrap_or(rest.len());
    let host = rest[..end].rsplit('@').next().unwrap_or("").split(':').next().unwrap_or("").to_ascii_lowercase();
    (host, &rest[end..])
}

/// JSON view of one configured app for the UI (config + catalog facts).
#[derive(Serialize)]
pub struct AppView {
    #[serde(flatten)]
    pub config: AppConfig,
    pub display_name: String,
    pub support: Support,
    pub note: String,
    pub bundles: Vec<String>,
    pub sites: Vec<String>,
}

impl From<&AppConfig> for AppView {
    fn from(a: &AppConfig) -> Self {
        AppView {
            config: a.clone(),
            display_name: a.name(),
            support: a.support(),
            note: if a.is_custom() { "Detected when it uses the microphone.".into() } else { catalog(&a.id).map(|c| c.note.to_string()).unwrap_or_default() },
            bundles: a.bundles(),
            sites: a.sites().into_iter().map(|(h, p)| format!("{h}{p}")).collect(),
        }
    }
}

// ---------------------------------------------------------------- session

/// Debounces raw detections into stable call start / end events.
pub struct Session {
    pub active: bool,
    pub source: String,
    seen_since: Option<u64>,
    lost_since: Option<u64>,
}

pub const START_CONFIRM_MS: u64 = 800;
pub const END_CONFIRM_MS: u64 = 2500;

impl Session {
    pub fn new() -> Self { Session { active: false, source: String::new(), seen_since: None, lost_since: None } }

    /// Feed one detection sample. Returns true when `active` changed.
    pub fn update(&mut self, now_ms: u64, detected: bool, source: &str) -> bool {
        if detected {
            self.lost_since = None;
            if !source.is_empty() { self.source = source.to_string(); }
            let since = *self.seen_since.get_or_insert(now_ms);
            if !self.active && now_ms.saturating_sub(since) >= START_CONFIRM_MS {
                self.active = true;
                return true;
            }
        } else {
            self.seen_since = None;
            if self.active {
                let since = *self.lost_since.get_or_insert(now_ms);
                if now_ms.saturating_sub(since) >= END_CONFIRM_MS {
                    self.active = false;
                    self.lost_since = None;
                    return true;
                }
            }
        }
        false
    }
}

impl Default for Session { fn default() -> Self { Self::new() } }

#[cfg(test)]
mod tests {
    use super::*;

    fn all_apps() -> Vec<AppConfig> { CATALOG.iter().map(|c| AppConfig::builtin(c.id)).collect() }
    fn by_bundle(b: &str) -> Option<String> { let a = all_apps(); match_bundle(&a, b).map(|i| a[i].id.clone()) }
    fn by_url(u: &str) -> Option<String> { let a = all_apps(); match_url(&a, u).map(|i| a[i].id.clone()) }

    #[test]
    fn browsers() {
        let name = |b| family_of(b).map(|i| FAMILIES[i].name);
        assert_eq!(name("com.google.Chrome.helper"), Some("Google Chrome"));
        assert_eq!(name("com.apple.WebKit.GPU"), Some("Safari"));
        assert_eq!(name("com.google.Chromeish"), None);
        assert_eq!(name("us.zoom.xos"), None);
    }

    // One test per app: native process attribution and web URL matching.
    #[test] fn instagram() {
        assert_eq!(by_bundle("com.burbn.instagram").as_deref(), Some("instagram"));
        assert_eq!(by_url("https://www.instagram.com/call/?thread_id=1").as_deref(), Some("instagram"));
        assert_eq!(by_url("https://notinstagram.com/").as_deref(), None);
        assert_eq!(by_url("https://evil.com/?instagram.com").as_deref(), None);
    }
    #[test] fn whatsapp() {
        assert_eq!(by_bundle("net.whatsapp.WhatsApp").as_deref(), Some("whatsapp"));
        assert_eq!(by_bundle("net.whatsapp.WhatsApp.helper").as_deref(), Some("whatsapp"));
        assert_eq!(by_url("https://web.whatsapp.com/").as_deref(), Some("whatsapp"));
        assert_eq!(by_url("https://www.whatsapp.com/download").as_deref(), None);
    }
    #[test] fn discord() {
        assert_eq!(by_bundle("com.hnc.Discord.helper.Renderer").as_deref(), Some("discord"));
        assert_eq!(by_url("https://discord.com/channels/1/2").as_deref(), Some("discord"));
        assert_eq!(by_url("https://discord.com/").as_deref(), None);
    }
    #[test] fn telegram() {
        assert_eq!(by_bundle("ru.keepcoder.Telegram").as_deref(), Some("telegram"));
        assert_eq!(by_bundle("com.tdesktop.Telegram").as_deref(), Some("telegram"));
        assert_eq!(by_url("https://web.telegram.org/k/").as_deref(), Some("telegram"));
    }
    #[test] fn messenger() {
        assert_eq!(by_bundle("com.facebook.archon").as_deref(), Some("messenger"));
        assert_eq!(by_url("https://www.messenger.com/t/123").as_deref(), Some("messenger"));
        assert_eq!(by_url("https://www.facebook.com/groupcall/ROOM:1").as_deref(), Some("messenger"));
        assert_eq!(by_url("https://www.facebook.com/reel/1").as_deref(), None);
    }
    #[test] fn zoom() {
        assert_eq!(by_bundle("us.zoom.xos").as_deref(), Some("zoom"));
        assert_eq!(by_url("https://app.zoom.us/wc/123/join").as_deref(), Some("zoom"));
        assert_eq!(by_url("https://zoom.us/pricing").as_deref(), None);
    }
    #[test] fn meet() {
        assert_eq!(by_url("https://meet.google.com/abc-defg-hij").as_deref(), Some("meet"));
        assert_eq!(by_url("https://www.google.com/").as_deref(), None);
    }
    #[test] fn teams() {
        assert_eq!(by_bundle("com.microsoft.teams2").as_deref(), Some("teams"));
        assert_eq!(by_bundle("com.microsoft.teams2.helper").as_deref(), Some("teams"));
        assert_eq!(by_url("https://teams.microsoft.com/v2/").as_deref(), Some("teams"));
        assert_eq!(by_url("https://teams.live.com/meet/1").as_deref(), Some("teams"));
    }
    #[test] fn facetime() {
        assert_eq!(by_bundle("com.apple.avconferenced").as_deref(), Some("facetime"));
        assert_eq!(by_bundle("com.apple.FaceTime").as_deref(), Some("facetime"));
        assert_eq!(catalog("facetime").unwrap().support, Support::Experimental);
    }
    #[test] fn skype() {
        assert_eq!(by_bundle("com.skype.skype").as_deref(), Some("skype"));
        assert_eq!(catalog("skype").unwrap().support, Support::Discontinued);
    }

    #[test]
    fn disabled_or_manual_apps_never_auto_match() {
        let mut a = all_apps();
        let z = a.iter().position(|x| x.id == "zoom").unwrap();
        a[z].enabled = false;
        assert_eq!(match_bundle(&a, "us.zoom.xos"), None);
        a[z].enabled = true;
        a[z].auto_detect = false;
        assert_eq!(match_bundle(&a, "us.zoom.xos"), None);
        assert!(a[z].owns_bundle("us.zoom.xos")); // still resolvable for manual mode
    }

    #[test]
    fn music_and_media_apps_never_match() {
        for b in ["com.spotify.client", "com.apple.Music", "org.videolan.vlc", "com.zarz.mornye", "com.apple.WebKit.GPU", "com.google.Chrome.helper"] {
            assert_eq!(by_bundle(b), None, "{b}");
        }
    }

    #[test]
    fn custom_apps() {
        let site = AppConfig { id: "custom-1".into(), name: "Jitsi".into(), host: "https://Meet.Jit.si/".into(), ..Default::default() }.sanitized().unwrap();
        assert_eq!(site.host, "meet.jit.si");
        assert!(site.owns_url("https://meet.jit.si/MyRoom"));
        let app = AppConfig { id: "custom-2".into(), bundle_id: "com.example.Caller".into(), ..Default::default() }.sanitized().unwrap();
        assert_eq!(app.name, "com.example.Caller");
        assert!(app.owns_bundle("com.example.Caller.helper"));
        let path = AppConfig { id: "custom-3".into(), host: "example.com/call".into(), ..Default::default() }.sanitized().unwrap();
        assert!(path.owns_url("https://www.example.com/call/1"));
        assert!(!path.owns_url("https://example.com/blog"));
        assert!(AppConfig { id: "custom-4".into(), ..Default::default() }.sanitized().is_none());
        assert!(AppConfig::builtin("nope").sanitized().is_none());
    }

    #[test]
    fn defaults_and_migration() {
        assert_eq!(default_apps(false).len(), 1);
        let migrated = default_apps(true);
        assert!(migrated.iter().any(|a| a.id == "zoom"));
        assert!(!migrated.iter().any(|a| a.id == "facetime" || a.id == "skype"));
        let dup = sanitize_apps(vec![AppConfig::builtin("zoom"), AppConfig::builtin("zoom")]);
        assert_eq!(dup.len(), 1);
    }

    #[test]
    fn session_debounce() {
        let mut s = Session::new();
        assert!(!s.update(0, true, "Instagram"));
        assert!(!s.update(500, true, "Instagram"));
        assert!(s.update(900, true, "Instagram"));
        assert!(!s.update(1000, false, ""));
        assert!(!s.update(2000, true, ""));
        assert!(!s.update(3000, false, ""));
        assert!(s.update(5600, false, ""));
        assert!(!s.active);
    }
}

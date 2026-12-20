//! DUCK core: settings, call detection rules and the real-time ducking DSP.
//! The Swift app talks to this crate only through the C functions below
//! (declared in `include/duck_core.h`).

pub mod detect;
pub mod dsp;
pub mod settings;

use std::cell::UnsafeCell;
use std::ffi::{CStr, CString, c_char};
use std::sync::atomic::{AtomicBool, AtomicU32, Ordering::Relaxed};
use std::sync::{Mutex, OnceLock};

use detect::{AppConfig, AppView, CATALOG, FAMILIES, Session};
use dsp::{Dsp, Params};
use settings::Settings;

// ---------------------------------------------------------------- shared state

struct AtomicF32(AtomicU32);
impl AtomicF32 {
    const fn zero() -> Self { AtomicF32(AtomicU32::new(0)) }
    fn get(&self) -> f32 { f32::from_bits(self.0.load(Relaxed)) }
    fn set(&self, v: f32) { self.0.store(v.to_bits(), Relaxed) }
}

/// Parameters read by the audio thread. Written from the main thread.
struct LiveParams {
    auto_enabled: AtomicBool,
    call_active: AtomicBool,
    manual_session: AtomicBool,
    /// Per-app overrides for the current call (u32::MAX / negative = use global).
    profile_mode: AtomicU32,
    profile_level: AtomicF32,
    mode: AtomicU32,
    override_mode: AtomicU32,
    duck_level: AtomicF32,
    sensitivity: AtomicF32,
    attack_ms: AtomicF32,
    release_ms: AtomicF32,
    hold_ms: AtomicF32,
    min_speech_ms: AtomicF32,
}

static LIVE: LiveParams = LiveParams {
    auto_enabled: AtomicBool::new(true),
    call_active: AtomicBool::new(false),
    manual_session: AtomicBool::new(false),
    profile_mode: AtomicU32::new(u32::MAX),
    profile_level: AtomicF32(AtomicU32::new(0xBF80_0000)), // -1.0
    mode: AtomicU32::new(0),
    override_mode: AtomicU32::new(0),
    duck_level: AtomicF32::zero(),
    sensitivity: AtomicF32::zero(),
    attack_ms: AtomicF32::zero(),
    release_ms: AtomicF32::zero(),
    hold_ms: AtomicF32::zero(),
    min_speech_ms: AtomicF32::zero(),
};

impl LiveParams {
    fn snapshot(&self) -> Params {
        let pm = self.profile_mode.load(Relaxed);
        let pl = self.profile_level.get();
        Params {
            auto_enabled: self.auto_enabled.load(Relaxed),
            call_active: self.call_active.load(Relaxed),
            manual_session: self.manual_session.load(Relaxed),
            mode: if pm <= 1 { pm } else { self.mode.load(Relaxed) },
            override_mode: self.override_mode.load(Relaxed),
            duck_level: if pl >= 0.0 { pl } else { self.duck_level.get() },
            sensitivity: self.sensitivity.get(),
            attack_ms: self.attack_ms.get(),
            release_ms: self.release_ms.get(),
            hold_ms: self.hold_ms.get(),
            min_speech_ms: self.min_speech_ms.get(),
        }
    }
    fn apply(&self, s: &Settings) {
        self.auto_enabled.store(s.auto_enabled, Relaxed);
        self.mode.store(s.mode, Relaxed);
        self.duck_level.set(s.duck_level);
        self.sensitivity.set(s.sensitivity);
        self.attack_ms.set(s.attack_ms);
        self.release_ms.set(s.release_ms);
        self.hold_ms.set(s.hold_ms);
        self.min_speech_ms.set(s.min_speech_ms);
    }
}

/// Meters published by the audio thread for the UI.
struct Meters { band_db: AtomicF32, floor_db: AtomicF32, gain_db: AtomicF32, speaking: AtomicBool, voiced: AtomicBool, music_zero_ms: AtomicF32, wants_duck: AtomicBool }
static METERS: Meters = Meters {
    band_db: AtomicF32::zero(), floor_db: AtomicF32::zero(), gain_db: AtomicF32::zero(),
    speaking: AtomicBool::new(false), voiced: AtomicBool::new(false), music_zero_ms: AtomicF32::zero(), wants_duck: AtomicBool::new(false),
};

/// The DSP instance. Only the audio IO thread touches it while the IO proc runs;
/// `duck_dsp_init` must only be called while no IO proc is running.
struct DspCell(UnsafeCell<Option<Dsp>>);
unsafe impl Sync for DspCell {}
static DSP: DspCell = DspCell(UnsafeCell::new(None));

fn settings() -> &'static Mutex<Settings> {
    static S: OnceLock<Mutex<Settings>> = OnceLock::new();
    S.get_or_init(|| {
        let s = Settings::default();
        LIVE.apply(&s);
        Mutex::new(s)
    })
}

fn session() -> &'static Mutex<Session> {
    static S: OnceLock<Mutex<Session>> = OnceLock::new();
    S.get_or_init(|| Mutex::new(Session::new()))
}

unsafe fn cstr<'a>(p: *const c_char) -> &'a str {
    if p.is_null() { return "" }
    unsafe { CStr::from_ptr(p) }.to_str().unwrap_or("")
}

fn static_cstrs(items: impl Iterator<Item = &'static str>) -> Vec<CString> {
    items.map(|s| CString::new(s).unwrap_or_default()).collect()
}

// ---------------------------------------------------------------- settings

pub const KEY_AUTO: u32 = 0;
pub const KEY_MODE: u32 = 1;
pub const KEY_DUCK_LEVEL: u32 = 2;
pub const KEY_SENSITIVITY: u32 = 3;
pub const KEY_ATTACK: u32 = 4;
pub const KEY_RELEASE: u32 = 5;
pub const KEY_HOLD: u32 = 6;
pub const KEY_MIN_SPEECH: u32 = 7;
pub const KEY_OTHER_APPS: u32 = 8;
pub const KEY_LAUNCH_AT_LOGIN: u32 = 9;

/// Load settings from a JSON file (missing or invalid file → defaults).
#[unsafe(no_mangle)]
pub extern "C" fn duck_settings_load(path: *const c_char) {
    let path = unsafe { cstr(path) };
    let s = std::fs::read_to_string(path).map(|t| Settings::from_json(&t)).unwrap_or_default();
    LIVE.apply(&s);
    *settings().lock().unwrap() = s;
}

/// Save settings to a JSON file, creating the parent folder. Returns false on error.
#[unsafe(no_mangle)]
pub extern "C" fn duck_settings_save(path: *const c_char) -> bool {
    let path = std::path::Path::new(unsafe { cstr(path) });
    if let Some(dir) = path.parent() { let _ = std::fs::create_dir_all(dir); }
    let json = settings().lock().unwrap().to_json();
    let tmp = path.with_extension("json.tmp");
    std::fs::write(&tmp, json).and_then(|_| std::fs::rename(&tmp, path)).is_ok()
}

#[unsafe(no_mangle)]
pub extern "C" fn duck_get(key: u32) -> f32 {
    let s = settings().lock().unwrap();
    match key {
        KEY_AUTO => s.auto_enabled as u32 as f32,
        KEY_MODE => s.mode as f32,
        KEY_DUCK_LEVEL => s.duck_level,
        KEY_SENSITIVITY => s.sensitivity,
        KEY_ATTACK => s.attack_ms,
        KEY_RELEASE => s.release_ms,
        KEY_HOLD => s.hold_ms,
        KEY_MIN_SPEECH => s.min_speech_ms,
        KEY_OTHER_APPS => s.other_apps as u32 as f32,
        KEY_LAUNCH_AT_LOGIN => s.launch_at_login as u32 as f32,
        _ => 0.0,
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn duck_set(key: u32, v: f32) {
    let mut s = settings().lock().unwrap();
    let mut n = s.clone();
    match key {
        KEY_AUTO => n.auto_enabled = v != 0.0,
        KEY_MODE => n.mode = v as u32,
        KEY_DUCK_LEVEL => n.duck_level = v,
        KEY_SENSITIVITY => n.sensitivity = v,
        KEY_ATTACK => n.attack_ms = v,
        KEY_RELEASE => n.release_ms = v,
        KEY_HOLD => n.hold_ms = v,
        KEY_MIN_SPEECH => n.min_speech_ms = v,
        KEY_OTHER_APPS => n.other_apps = v != 0.0,
        KEY_LAUNCH_AT_LOGIN => n.launch_at_login = v != 0.0,
        _ => return,
    }
    *s = n.sanitized();
    LIVE.apply(&s);
}

/// Reset every setting to its default.
#[unsafe(no_mangle)]
pub extern "C" fn duck_settings_reset() {
    let mut s = settings().lock().unwrap();
    let keep_login = s.launch_at_login;
    *s = Settings { launch_at_login: keep_login, ..Settings::default() };
    LIVE.apply(&s);
}

// ---------------------------------------------------------------- state

#[unsafe(no_mangle)]
pub extern "C" fn duck_set_call_active(active: bool) { LIVE.call_active.store(active, Relaxed) }

/// 0 = automatic, 1 = manual duck, 2 = manual restore (hold music at full volume).
#[unsafe(no_mangle)]
pub extern "C" fn duck_set_override(mode: u32) { LIVE.override_mode.store(mode.min(2), Relaxed) }

#[unsafe(no_mangle)]
pub extern "C" fn duck_get_override() -> u32 { LIVE.override_mode.load(Relaxed) }

/// Whether the DSP would currently duck, given call state, speech and overrides.
/// Computed from the latest meters; usable while no IO proc is running.
#[unsafe(no_mangle)]
pub extern "C" fn duck_wants_duck() -> bool {
    let p = LIVE.snapshot();
    match p.override_mode {
        dsp::OVERRIDE_DUCK => true,
        dsp::OVERRIDE_RESTORE => false,
        _ => (p.auto_enabled || p.manual_session) && p.call_active,
    }
}

/// Effective ducking mode for the current call (per-app profile, else global): 0 speech, 1 whole call.
#[unsafe(no_mangle)]
pub extern "C" fn duck_effective_mode() -> u32 { LIVE.snapshot().mode }

/// Effective duck level for the current call.
#[unsafe(no_mangle)]
pub extern "C" fn duck_effective_level() -> f32 { LIVE.snapshot().duck_level }

/// Apply an app's overrides for the current call. mode: -1 global, 0 speech, 1 whole call; level < 0 = global.
#[unsafe(no_mangle)]
pub extern "C" fn duck_set_profile(mode: i32, level: f32) {
    LIVE.profile_mode.store(if (0..=1).contains(&mode) { mode as u32 } else { u32::MAX }, Relaxed);
    LIVE.profile_level.set(if level.is_finite() && level >= 0.0 { level.min(1.0) } else { -1.0 });
}

/// The current call was started by hand (manual call mode).
#[unsafe(no_mangle)]
pub extern "C" fn duck_set_manual_session(on: bool) { LIVE.manual_session.store(on, Relaxed) }

// ---------------------------------------------------------------- audio thread

/// Prepare the DSP for a new IO session. Call only while no IO proc is running.
#[unsafe(no_mangle)]
pub extern "C" fn duck_dsp_init(sample_rate: f32) {
    settings(); // ensure LIVE holds defaults
    // Carry the current music level over a rebuild (device change, call audio found),
    // so the music doesn't jump to 100 % and fade down again.
    let slot = unsafe { &mut *DSP.0.get() };
    let gain = slot.as_ref().map(|d| d.gain).unwrap_or(1.0);
    let mut d = Dsp::new(sample_rate);
    d.gain = gain;
    *slot = Some(d);
    METERS.gain_db.set(20.0 * gain.max(1e-6).log10());
    METERS.speaking.store(false, Relaxed);
    METERS.music_zero_ms.set(0.0);
}

/// Real-time callback body. `call` and `music` are interleaved float32 (may be null).
/// `out_ptrs[i]` holds `out_chs[i]` interleaved channels, `frames` long.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn duck_process(
    call: *const f32, call_ch: u32,
    music: *const f32, music_ch: u32,
    out_ptrs: *const *mut f32, out_chs: *const u32, n_out: u32,
    frames: u32,
) {
    let Some(d) = (unsafe { &mut *DSP.0.get() }).as_mut() else { return };
    let frames = frames as usize;
    let call = if call.is_null() || call_ch == 0 { &[][..] } else { unsafe { std::slice::from_raw_parts(call, frames * call_ch as usize) } };
    let music = if music.is_null() || music_ch == 0 { &[][..] } else { unsafe { std::slice::from_raw_parts(music, frames * music_ch as usize) } };

    // Up to 16 output buffers without allocating.
    const MAX: usize = 16;
    let n = (n_out as usize).min(MAX);
    let mut outs: [(&mut [f32], usize); MAX] = std::array::from_fn(|_| (&mut [][..], 0usize));
    for i in 0..n {
        let p = unsafe { *out_ptrs.add(i) };
        let ch = unsafe { *out_chs.add(i) } as usize;
        if !p.is_null() && ch > 0 {
            outs[i] = (unsafe { std::slice::from_raw_parts_mut(p, frames * ch) }, ch);
        }
    }

    let p = LIVE.snapshot();
    d.process(call, call_ch as usize, music, music_ch as usize, &mut outs[..n], frames, &p);

    METERS.band_db.set(d.band_db);
    METERS.floor_db.set(d.noise_floor_db);
    METERS.gain_db.set(d.gain_db());
    METERS.speaking.store(d.speaking, Relaxed);
    METERS.voiced.store(d.voiced, Relaxed);
    METERS.music_zero_ms.set(d.music_zero_ms);
    METERS.wants_duck.store(d.wants_duck(&p), Relaxed);
}

pub const METER_BAND_DB: u32 = 0;
pub const METER_FLOOR_DB: u32 = 1;
pub const METER_GAIN_DB: u32 = 2;
pub const METER_SPEAKING: u32 = 3;
pub const METER_VOICED: u32 = 4;
pub const METER_MUSIC_ZERO_MS: u32 = 5;
pub const METER_WANTS_DUCK: u32 = 6;

#[unsafe(no_mangle)]
pub extern "C" fn duck_meter(id: u32) -> f32 {
    match id {
        METER_BAND_DB => METERS.band_db.get(),
        METER_FLOOR_DB => METERS.floor_db.get(),
        METER_GAIN_DB => METERS.gain_db.get(),
        METER_SPEAKING => METERS.speaking.load(Relaxed) as u32 as f32,
        METER_VOICED => METERS.voiced.load(Relaxed) as u32 as f32,
        METER_MUSIC_ZERO_MS => METERS.music_zero_ms.get(),
        METER_WANTS_DUCK => METERS.wants_duck.load(Relaxed) as u32 as f32,
        _ => 0.0,
    }
}

// ---------------------------------------------------------------- detection

/// Family index for an audio process bundle ID, or -1.
#[unsafe(no_mangle)]
pub extern "C" fn duck_family_of(bundle_id: *const c_char) -> i32 {
    detect::family_of(unsafe { cstr(bundle_id) }).map(|i| i as i32).unwrap_or(-1)
}

#[unsafe(no_mangle)]
pub extern "C" fn duck_family_kind(idx: i32) -> i32 {
    FAMILIES.get(idx as usize).map(|f| f.kind as i32).unwrap_or(0)
}

#[unsafe(no_mangle)]
pub extern "C" fn duck_family_name(idx: i32) -> *const c_char {
    static N: OnceLock<Vec<CString>> = OnceLock::new();
    let v = N.get_or_init(|| static_cstrs(FAMILIES.iter().map(|f| f.name)));
    v.get(idx as usize).map(|c| c.as_ptr()).unwrap_or(c"".as_ptr())
}

#[unsafe(no_mangle)]
pub extern "C" fn duck_family_script(idx: i32) -> *const c_char {
    static N: OnceLock<Vec<CString>> = OnceLock::new();
    let v = N.get_or_init(|| static_cstrs(FAMILIES.iter().map(|f| f.script)));
    v.get(idx as usize).map(|c| c.as_ptr()).unwrap_or(c"".as_ptr())
}

// ---------------------------------------------------------------- calling apps

fn with_apps<R>(f: impl FnOnce(&[AppConfig]) -> R) -> R {
    let s = settings().lock().unwrap();
    f(s.apps.as_deref().unwrap_or(&[]))
}

fn json_out(s: String) -> *mut c_char { CString::new(s).unwrap_or_default().into_raw() }

/// Free a string returned by duck_apps_json / duck_catalog_json.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn duck_free_string(p: *mut c_char) {
    if !p.is_null() { drop(unsafe { CString::from_raw(p) }) }
}

/// The user's calling apps (config + catalog facts) as JSON. Free with duck_free_string.
#[unsafe(no_mangle)]
pub extern "C" fn duck_apps_json() -> *mut c_char {
    json_out(with_apps(|a| serde_json::to_string(&a.iter().map(AppView::from).collect::<Vec<_>>()).unwrap_or_else(|_| "[]".into())))
}

/// Every built-in app as JSON (for the "Add app" menu). Free with duck_free_string.
#[unsafe(no_mangle)]
pub extern "C" fn duck_catalog_json() -> *mut c_char {
    let v: Vec<AppView> = CATALOG.iter().map(|c| AppView::from(&AppConfig::builtin(c.id))).collect();
    json_out(serde_json::to_string(&v).unwrap_or_else(|_| "[]".into()))
}

/// Replace the user's app list (JSON array of app configs). Invalid entries are dropped.
/// Returns false if the JSON doesn't parse (list unchanged).
#[unsafe(no_mangle)]
pub extern "C" fn duck_apps_set_json(json: *const c_char) -> bool {
    let Ok(list) = serde_json::from_str::<Vec<AppConfig>>(unsafe { cstr(json) }) else { return false };
    settings().lock().unwrap().apps = Some(detect::sanitize_apps(list));
    true
}

#[unsafe(no_mangle)]
pub extern "C" fn duck_app_count() -> u32 { with_apps(|a| a.len() as u32) }

/// Index of the enabled, auto-detecting app that owns this native process bundle ID, or -1.
#[unsafe(no_mangle)]
pub extern "C" fn duck_match_bundle(bundle_id: *const c_char) -> i32 {
    let b = unsafe { cstr(bundle_id) };
    with_apps(|a| detect::match_bundle(a, b).map(|i| i as i32).unwrap_or(-1))
}

/// Index of the enabled, auto-detecting app whose website this URL is, or -1.
#[unsafe(no_mangle)]
pub extern "C" fn duck_match_url(url: *const c_char) -> i32 {
    let u = unsafe { cstr(url) };
    with_apps(|a| detect::match_url(a, u).map(|i| i as i32).unwrap_or(-1))
}

/// Whether app `idx` owns this bundle ID (ignores enabled / auto flags; used for manual mode).
#[unsafe(no_mangle)]
pub extern "C" fn duck_app_owns_bundle(idx: i32, bundle_id: *const c_char) -> bool {
    let b = unsafe { cstr(bundle_id) };
    with_apps(|a| a.get(idx as usize).map(|x| x.owns_bundle(b)).unwrap_or(false))
}

/// Mark app `idx` as verified (DUCK heard speech in one of its calls). Returns true if it changed.
#[unsafe(no_mangle)]
pub extern "C" fn duck_app_set_verified(idx: i32) -> bool {
    let mut s = settings().lock().unwrap();
    match s.apps.as_mut().and_then(|a| a.get_mut(idx as usize)) {
        Some(x) if !x.verified => { x.verified = true; true }
        _ => false,
    }
}

/// Feed one detection sample. Returns bit 0 = call active, bit 1 = state changed.
/// Also updates the call-active flag the DSP reads.
#[unsafe(no_mangle)]
pub extern "C" fn duck_session_update(now_ms: u64, detected: bool, source: *const c_char) -> u32 {
    let mut s = session().lock().unwrap();
    let changed = s.update(now_ms, detected, unsafe { cstr(source) });
    LIVE.call_active.store(s.active, Relaxed);
    (s.active as u32) | ((changed as u32) << 1)
}

/// End the current call now (user pressed End call mode). No debounce.
#[unsafe(no_mangle)]
pub extern "C" fn duck_session_reset() {
    *session().lock().unwrap() = Session::new();
    LIVE.call_active.store(false, Relaxed);
}

/// Copy the current call source name into `buf` (NUL-terminated). Returns bytes written.
#[unsafe(no_mangle)]
pub extern "C" fn duck_session_source(buf: *mut c_char, len: u32) -> u32 {
    if buf.is_null() || len == 0 { return 0 }
    let s = session().lock().unwrap();
    let bytes = s.source.as_bytes();
    let n = bytes.len().min(len as usize - 1);
    unsafe {
        std::ptr::copy_nonoverlapping(bytes.as_ptr(), buf as *mut u8, n);
        *buf.add(n) = 0;
    }
    n as u32
}

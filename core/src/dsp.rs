//! Real-time audio core. Runs on the CoreAudio IO thread: no allocation, no locks.
//!
//! Two inputs arrive per IO cycle:
//!  * `call`  – the call app's *output* (the remote participant's voice), from a
//!              non-muting process tap. The local microphone is never in this stream.
//!  * `music` – everything else that is playing, from a muting process tap.
//!
//! The call stream is analysed in 10 ms frames by a voice-activity detector (VAD).
//! The music stream is copied to the output device through a gain envelope that
//! ramps in the dB domain, so fades sound even rather than abrupt.
//! Nothing is recorded or stored: each frame is reduced to two energy numbers.

use crate::settings::MODE_WHOLE_CALL;

pub const OVERRIDE_AUTO: u32 = 0;
pub const OVERRIDE_DUCK: u32 = 1;
pub const OVERRIDE_RESTORE: u32 = 2;

/// Snapshot of everything the DSP needs from settings and app state.
#[derive(Debug, Clone, Copy)]
pub struct Params {
    pub auto_enabled: bool,
    pub call_active: bool,
    /// The user started this call by hand: duck even if automatic ducking is off.
    pub manual_session: bool,
    pub mode: u32,
    pub override_mode: u32,
    pub duck_level: f32,
    pub sensitivity: f32,
    pub attack_ms: f32,
    pub release_ms: f32,
    pub hold_ms: f32,
    pub min_speech_ms: f32,
}

impl Default for Params {
    fn default() -> Self {
        let s = crate::settings::Settings::default();
        Params {
            auto_enabled: s.auto_enabled,
            call_active: false,
            manual_session: false,
            mode: s.mode,
            override_mode: OVERRIDE_AUTO,
            duck_level: s.duck_level,
            sensitivity: s.sensitivity,
            attack_ms: s.attack_ms,
            release_ms: s.release_ms,
            hold_ms: s.hold_ms,
            min_speech_ms: s.min_speech_ms,
        }
    }
}

/// RBJ biquad, transposed direct form II.
#[derive(Debug, Clone, Copy, Default)]
struct Biquad { b0: f32, b1: f32, b2: f32, a1: f32, a2: f32, z1: f32, z2: f32 }

impl Biquad {
    fn new(fs: f32, f0: f32, q: f32, high: bool) -> Self {
        let w0 = 2.0 * std::f32::consts::PI * f0 / fs;
        let (sn, cs) = w0.sin_cos();
        let alpha = sn / (2.0 * q);
        let a0 = 1.0 + alpha;
        let (b0, b1, b2) = if high {
            ((1.0 + cs) / 2.0, -(1.0 + cs), (1.0 + cs) / 2.0)
        } else {
            ((1.0 - cs) / 2.0, 1.0 - cs, (1.0 - cs) / 2.0)
        };
        Biquad { b0: b0 / a0, b1: b1 / a0, b2: b2 / a0, a1: -2.0 * cs / a0, a2: (1.0 - alpha) / a0, z1: 0.0, z2: 0.0 }
    }
    #[inline]
    fn run(&mut self, x: f32) -> f32 {
        let y = self.b0 * x + self.z1;
        self.z1 = self.b1 * x - self.a1 * y + self.z2;
        self.z2 = self.b2 * x - self.a2 * y;
        y
    }
}

fn lerp(a: f32, b: f32, t: f32) -> f32 { a + (b - a) * t }
fn db(x: f64) -> f32 { (10.0 * (x + 1e-12).log10()) as f32 }

pub struct Dsp {
    fs: f32,
    hp: Biquad,
    lp: Biquad,
    frame_len: usize,
    frame_pos: usize,
    acc_full: f64,
    acc_band: f64,
    music_nonzero: bool,
    /// Last 300 ms of voice-band levels (ring buffer), to measure syllabic modulation.
    hist: [f32; HIST],
    hist_pos: usize,
    /// Voice-band signal decimated to ~8 kHz, for the pitch (periodicity) check.
    pitch_buf: [f32; PITCH_BUF],
    pitch_pos: usize,
    decim: usize,
    decim_count: usize,
    pitch_fs: f32,
    /// Peak normalized autocorrelation of the last analysis window (0..1).
    pub periodicity: f32,
    /// Last 1.5 s of voice-band levels, for the noise-floor minimum tracker.
    floor_hist: [f32; FLOOR_HIST],
    floor_pos: usize,
    pub noise_floor_db: f32,
    speech_run_ms: f32,
    silence_run_ms: f32,
    pub speaking: bool,
    pub voiced: bool,
    pub band_db: f32,
    /// Linear music gain currently applied.
    pub gain: f32,
    /// How long the music tap has delivered exact digital silence (permission watchdog).
    pub music_zero_ms: f32,
}

const FRAME_MS: f32 = 10.0;
const HIST: usize = 30;
const FLOOR_HIST: usize = 100;
const PITCH_BUF: usize = 512; // power of two, > window + max lag
const PITCH_WIN: usize = 240; // 30 ms at 8 kHz
/// Vowels score ~0.9, noise / clicks / hiss ≤ ~0.3 (measured on macOS speech and synthetic noise).
const MIN_PERIODICITY: f32 = 0.5;
/// Speech rises and falls with syllables; steady noise (fans, hum) does not.
const MIN_MODULATION_DB: f32 = 6.0;

impl Dsp {
    pub fn new(sample_rate: f32) -> Self {
        let fs = if sample_rate.is_finite() && sample_rate >= 8000.0 { sample_rate } else { 48000.0 };
        Dsp {
            fs,
            // Voice band: 250 Hz – 3.5 kHz. Rejects rumble, hum and hiss.
            hp: Biquad::new(fs, 250.0, 0.707, true),
            lp: Biquad::new(fs, 3500.0, 0.707, false),
            frame_len: (fs * FRAME_MS / 1000.0) as usize,
            frame_pos: 0,
            acc_full: 0.0,
            acc_band: 0.0,
            music_nonzero: false,
            hist: [-120.0; HIST],
            hist_pos: 0,
            pitch_buf: [0.0; PITCH_BUF],
            pitch_pos: 0,
            decim: ((fs / 8000.0).round() as usize).max(1),
            decim_count: 0,
            pitch_fs: fs / ((fs / 8000.0).round().max(1.0)),
            periodicity: 0.0,
            floor_hist: [-110.0; FLOOR_HIST],
            floor_pos: 0,
            noise_floor_db: -70.0,
            speech_run_ms: 0.0,
            silence_run_ms: 0.0,
            speaking: false,
            voiced: false,
            band_db: -120.0,
            gain: 1.0,
            music_zero_ms: 0.0,
        }
    }

    pub fn sample_rate(&self) -> f32 { self.fs }

    /// Whether the music should currently be ducked.
    pub fn wants_duck(&self, p: &Params) -> bool {
        match p.override_mode {
            OVERRIDE_DUCK => true,
            OVERRIDE_RESTORE => false,
            _ => (p.auto_enabled || p.manual_session) && p.call_active && (p.mode == MODE_WHOLE_CALL || self.speaking),
        }
    }

    /// Peak normalized autocorrelation over pitch lags 70–400 Hz, on the last 30 ms.
    /// Voiced speech (vowels) is periodic and scores high; noise, clicks and hiss score low.
    fn measure_periodicity(&self) -> f32 {
        let at = |i: usize| self.pitch_buf[(self.pitch_pos + PITCH_BUF - 1 - i) & (PITCH_BUF - 1)];
        let min_lag = (self.pitch_fs / 400.0) as usize;
        let max_lag = ((self.pitch_fs / 70.0) as usize).min(PITCH_BUF - PITCH_WIN - 1);
        let e0: f32 = (0..PITCH_WIN).map(|i| at(i) * at(i)).sum();
        if e0 <= 1e-10 { return 0.0 }
        let mut best = 0.0f32;
        for lag in min_lag..=max_lag {
            let (mut xy, mut e1) = (0.0f32, 0.0f32);
            for i in 0..PITCH_WIN {
                let b = at(i + lag);
                xy += at(i) * b;
                e1 += b * b;
            }
            if e1 > 1e-10 { best = best.max(xy / (e0 * e1).sqrt()); }
        }
        best
    }

    /// One 10 ms analysis frame has been accumulated.
    fn end_frame(&mut self, p: &Params) {
        self.periodicity = self.measure_periodicity();
        let n = self.frame_len.max(1) as f64;
        let full_db = db(self.acc_full / n);
        let band_db = db(self.acc_band / n);
        let band_ratio = self.acc_band / (self.acc_full + 1e-12);
        self.band_db = band_db;

        let sens = p.sensitivity.clamp(0.0, 1.0);
        let abs_threshold = lerp(-34.0, -62.0, sens); // quietest voice level we react to
        let snr_margin = lerp(14.0, 6.0, sens); // how far above background noise

        self.hist[self.hist_pos] = band_db;
        self.hist_pos = (self.hist_pos + 1) % HIST;
        // Syllabic modulation over the last 300 ms, looking only at frames loud enough to matter:
        // either a gap between loud frames (pause between syllables/words), or loud frames
        // whose level varies by more than MIN_MODULATION_DB. A noise that switches on and
        // stays steady has neither, so it never counts as speech.
        let active_at = abs_threshold - 6.0;
        let (mut lo, mut hi, mut count, mut seen, mut gap, mut pending_gap) = (f32::MAX, f32::MIN, 0, false, false, false);
        for i in 0..HIST {
            let v = self.hist[(self.hist_pos + i) % HIST]; // oldest first
            if v > active_at {
                if pending_gap { gap = true; }
                seen = true;
                count += 1;
                lo = lo.min(v);
                hi = hi.max(v);
            } else if seen {
                pending_gap = true;
            }
        }
        let range = if count > 0 { hi - lo } else { 0.0 };
        let modulated = gap || (count >= 6 && range > MIN_MODULATION_DB);
        let steady = !gap && count >= 10 && range < MIN_MODULATION_DB / 2.0;

        self.voiced = band_db > abs_threshold
            && modulated
            && self.periodicity > MIN_PERIODICITY
            && band_db > self.noise_floor_db + snr_margin
            && band_ratio > 0.30
            && full_db > -100.0;

        // Background-noise tracker (minimum statistics): the floor follows the quietest
        // level of the last 1.5 s, plus a small bias. Gaps between words keep it at the true
        // floor while someone talks; constant noise (fans, traffic, a noisy line) is learned
        // within ~1.5 s. Falls fast, rises at most 30 dB/s.
        self.floor_hist[self.floor_pos] = band_db.max(-110.0);
        self.floor_pos = (self.floor_pos + 1) % FLOOR_HIST;
        let quietest = self.floor_hist.iter().copied().fold(f32::MAX, f32::min);
        let target = quietest + 3.0;
        if target < self.noise_floor_db {
            self.noise_floor_db = 0.7 * self.noise_floor_db + 0.3 * target;
        } else if steady {
            self.noise_floor_db = 0.9 * self.noise_floor_db + 0.1 * band_db.min(target + 3.0);
        } else {
            self.noise_floor_db += (target - self.noise_floor_db).min(0.3);
        }
        self.noise_floor_db = self.noise_floor_db.clamp(-90.0, -20.0);

        if self.voiced {
            self.speech_run_ms += FRAME_MS;
            self.silence_run_ms = 0.0;
            if !self.speaking && self.speech_run_ms >= p.min_speech_ms {
                self.speaking = true;
            }
        } else {
            self.silence_run_ms += FRAME_MS;
            // Decay slowly so syllables separated by short gaps still add up.
            self.speech_run_ms = (self.speech_run_ms - FRAME_MS * 0.5).max(0.0);
            if self.speaking && self.silence_run_ms >= p.hold_ms {
                self.speaking = false;
                self.speech_run_ms = 0.0;
            }
        }

        if self.music_nonzero { self.music_zero_ms = 0.0 } else { self.music_zero_ms += FRAME_MS }
        self.music_nonzero = false;
        self.acc_full = 0.0;
        self.acc_band = 0.0;
        self.frame_pos = 0;
    }

    /// Process one IO cycle.
    ///
    /// `call` / `music` are interleaved with `call_ch` / `music_ch` channels (either may be empty).
    /// `outs` are the output device buffers, each interleaved with its own channel count;
    /// device channel k receives music channel k % music_ch.
    pub fn process(
        &mut self,
        call: &[f32],
        call_ch: usize,
        music: &[f32],
        music_ch: usize,
        outs: &mut [(&mut [f32], usize)],
        frames: usize,
        p: &Params,
    ) {
        let target = if self.wants_duck(p) { p.duck_level.clamp(0.001, 1.0) } else { 1.0 };
        let depth_db = -20.0 * p.duck_level.clamp(0.001, 1.0).log10(); // > 0
        // Per-sample multiplier: a full fade between 0 dB and the duck level takes
        // exactly attack_ms (down) or release_ms (up), whatever the depth.
        let per_sample_db = |ms: f32| depth_db / (ms.max(1.0) * self.fs / 1000.0);
        let down = 10f32.powf(-per_sample_db(p.attack_ms) / 20.0);
        let up = 10f32.powf(per_sample_db(p.release_ms) / 20.0);

        let call_frames = if call_ch > 0 { call.len() / call_ch } else { 0 };
        let music_frames = if music_ch > 0 { music.len() / music_ch } else { 0 };

        for f in 0..frames {
            // --- analysis of the remote voice ---
            let x = if f < call_frames {
                let base = f * call_ch;
                let mut s = 0.0;
                for c in 0..call_ch { s += call[base + c]; }
                s / call_ch as f32
            } else { 0.0 };
            let y = self.lp.run(self.hp.run(x));
            self.decim_count += 1;
            if self.decim_count >= self.decim {
                self.decim_count = 0;
                self.pitch_buf[self.pitch_pos] = y;
                self.pitch_pos = (self.pitch_pos + 1) & (PITCH_BUF - 1);
            }
            self.acc_full += (x * x) as f64;
            self.acc_band += (y * y) as f64;
            self.frame_pos += 1;

            // --- gain envelope ---
            if self.gain > target {
                self.gain = (self.gain * down).max(target);
            } else if self.gain < target {
                self.gain = (self.gain * up).min(target);
            }

            // --- render music ---
            let mut dev_ch = 0usize;
            for (buf, ch) in outs.iter_mut() {
                let ch = *ch;
                for c in 0..ch {
                    let idx = f * ch + c;
                    if idx >= buf.len() { continue; }
                    buf[idx] = if f < music_frames {
                        let m = music[f * music_ch + (dev_ch + c) % music_ch];
                        if m != 0.0 { self.music_nonzero = true; }
                        m * self.gain
                    } else { 0.0 };
                }
                dev_ch += ch;
            }

            if self.frame_pos >= self.frame_len { self.end_frame(p); }
        }
    }

    pub fn gain_db(&self) -> f32 { 20.0 * self.gain.max(1e-6).log10() }
}

#[cfg(test)]
mod tests {
    use super::*;

    const FS: f32 = 48000.0;

    /// Speech-like test signal: a 300 Hz harmonic stack, amplitude-modulated at 4 Hz like syllables.
    fn voice(n: usize, amp: f32, t0: usize) -> Vec<f32> {
        (0..n).map(|i| {
            let t = (i + t0) as f32 / FS;
            let env = 0.6 + 0.4 * (2.0 * std::f32::consts::PI * 4.0 * t).sin();
            let s: f32 = (1..=8).map(|h| (2.0 * std::f32::consts::PI * 300.0 * h as f32 * t).sin() / h as f32).sum();
            amp * env * s * 0.5
        }).collect()
    }
    fn rumble(n: usize, amp: f32) -> Vec<f32> {
        (0..n).map(|i| amp * (2.0 * std::f32::consts::PI * 60.0 * i as f32 / FS).sin()).collect()
    }

    /// Run `call` through the DSP (with a constant music signal) in 512-frame blocks.
    /// Returns the gain at the end of every block.
    fn run(d: &mut Dsp, call: &[f32], p: &Params) -> Vec<f32> {
        let mut gains = vec![];
        let music = vec![0.5f32; 1024];
        let mut out = vec![0f32; 1024];
        for chunk in call.chunks(512) {
            let mut outs = [(&mut out[..chunk.len() * 2], 2usize)];
            d.process(chunk, 1, &music[..chunk.len() * 2], 2, &mut outs, chunk.len(), p);
            gains.push(d.gain);
        }
        gains
    }

    fn call_params() -> Params { Params { call_active: true, ..Default::default() } }
    fn secs(s: f32) -> usize { (s * FS) as usize }

    #[test]
    fn silence_keeps_music_at_full_volume() {
        let mut d = Dsp::new(FS);
        let g = run(&mut d, &vec![0.0; secs(2.0)], &call_params());
        assert!(g.iter().all(|&x| x == 1.0));
        assert!(!d.speaking);
    }

    #[test]
    fn speech_ducks_then_restores() {
        let p = call_params();
        let mut d = Dsp::new(FS);
        run(&mut d, &voice(secs(1.0), 0.3, 0), &p);
        assert!(d.speaking, "should detect speech");
        assert!((d.gain - p.duck_level).abs() < 1e-3, "should reach duck level, got {}", d.gain);

        // Within the hold window the music stays down.
        run(&mut d, &vec![0.0; secs(0.4)], &p);
        assert!((d.gain - p.duck_level).abs() < 1e-3);

        // After hold + release, it is fully back.
        run(&mut d, &vec![0.0; secs(1.5)], &p);
        assert!(!d.speaking);
        assert!((d.gain - 1.0).abs() < 1e-4, "should restore, got {}", d.gain);

        // Speaks again: ducks again.
        run(&mut d, &voice(secs(0.6), 0.3, 0), &p);
        assert!(d.speaking);
    }

    #[test]
    fn speech_onset_is_fast() {
        let p = call_params();
        let mut d = Dsp::new(FS);
        let sig = voice(secs(1.0), 0.3, 0);
        let mut onset = None;
        for (i, chunk) in sig.chunks(480).enumerate() {
            run(&mut d, chunk, &p);
            if d.speaking { onset = Some(i * 10); break; }
        }
        let ms = onset.expect("speech never detected");
        assert!(ms <= 300, "onset took {ms} ms");
    }

    #[test]
    fn low_frequency_noise_does_not_trigger() {
        let mut d = Dsp::new(FS);
        run(&mut d, &rumble(secs(2.0), 0.5), &call_params());
        assert!(!d.speaking);
        assert_eq!(d.gain, 1.0);
    }

    #[test]
    fn short_click_below_min_speech_is_ignored() {
        let p = Params { min_speech_ms: 200.0, ..call_params() };
        let mut d = Dsp::new(FS);
        let mut sig = voice(secs(0.05), 0.3, 0);
        sig.extend(vec![0.0; secs(1.0)]);
        run(&mut d, &sig, &p);
        assert!(!d.speaking);
        assert_eq!(d.gain, 1.0);
    }

    #[test]
    fn steady_voice_band_noise_is_learned_and_ignored() {
        // A constant, unmodulated tone in the voice band (like a fan or hum) at -40 dB.
        let p = call_params();
        let mut d = Dsp::new(FS);
        let tone: Vec<f32> = (0..secs(8.0)).map(|i| 0.014 * (2.0 * std::f32::consts::PI * 1000.0 * i as f32 / FS).sin()).collect();
        let g = run(&mut d, &tone, &p);
        assert!(!d.speaking, "steady noise should be absorbed by the noise floor");
        // At most a brief reaction to the noise switching on, none after the first second.
        assert!(g[(secs(1.5) / 512)..].iter().all(|&x| x == 1.0));
    }

    #[test]
    fn quiet_voice_depends_on_sensitivity() {
        let quiet = voice(secs(1.0), 0.004, 0); // roughly -55 dB
        let mut strict = Dsp::new(FS);
        run(&mut strict, &quiet, &Params { sensitivity: 0.0, ..call_params() });
        assert!(!strict.speaking);
        let mut keen = Dsp::new(FS);
        run(&mut keen, &quiet, &Params { sensitivity: 1.0, ..call_params() });
        assert!(keen.speaking);
    }

    #[test]
    fn attack_time_is_respected() {
        let p = Params { mode: MODE_WHOLE_CALL, attack_ms: 500.0, ..call_params() };
        let mut d = Dsp::new(FS);
        let g = run(&mut d, &vec![0.0; secs(1.0)], &p);
        // After ~250 ms we should be about halfway in dB.
        let quarter = g[(secs(0.25) / 512) as usize];
        let half_db = 20.0 * p.duck_level.log10() / 2.0;
        assert!((20.0 * quarter.log10() - half_db).abs() < 1.0);
        assert!((g.last().unwrap() - p.duck_level).abs() < 1e-3);
    }

    #[test]
    fn whole_call_mode_ducks_without_speech_and_overrides_win() {
        let mut d = Dsp::new(FS);
        let p = Params { mode: MODE_WHOLE_CALL, ..call_params() };
        assert!(d.wants_duck(&p));
        assert!(!d.wants_duck(&Params { override_mode: OVERRIDE_RESTORE, ..p }));
        assert!(d.wants_duck(&Params { override_mode: OVERRIDE_DUCK, call_active: false, ..p }));
        assert!(!d.wants_duck(&Params { auto_enabled: false, ..p }));
        assert!(d.wants_duck(&Params { auto_enabled: false, manual_session: true, ..p }));
        d.speaking = true;
        assert!(!d.wants_duck(&Params { call_active: false, ..call_params() }));
    }

    // ---- release-test additions -------------------------------------------------------

    /// Deterministic noise (xorshift), white or crudely pink.
    fn noise(n: usize, amp: f32, pink: bool) -> Vec<f32> {
        let mut x: u32 = 0x1234_5678;
        let mut lp = 0.0f32;
        (0..n).map(|_| {
            x ^= x << 13; x ^= x >> 17; x ^= x << 5;
            let w = (x as f32 / u32::MAX as f32) * 2.0 - 1.0;
            lp = 0.97 * lp + 0.03 * w;
            amp * if pink { lp * 6.0 } else { w }
        }).collect()
    }

    #[test]
    fn steady_white_and_pink_noise_do_not_trigger() {
        for pink in [false, true] {
            let mut d = Dsp::new(FS);
            let g = run(&mut d, &noise(secs(6.0), 0.05, pink), &call_params());
            assert!(!d.speaking, "pink={pink}");
            assert!(g[(secs(1.5) / 512)..].iter().all(|&x| x == 1.0), "pink={pink}: ducked on steady noise");
        }
    }

    #[test]
    fn keyboard_clicks_do_not_trigger() {
        // 15 ms clicks every 250 ms for 4 s: impulsive, each shorter than min speech.
        let mut sig = vec![0.0f32; secs(4.0)];
        for k in 0..16 {
            let start = secs(0.25) * k;
            for (i, v) in noise(secs(0.015), 0.4, false).into_iter().enumerate() { sig[start + i] = v; }
        }
        let mut d = Dsp::new(FS);
        run(&mut d, &sig, &call_params());
        assert!(!d.speaking);
        assert_eq!(d.gain, 1.0);
    }

    #[test]
    fn rapid_turn_taking_does_not_pump() {
        // Other person: 400 ms speech / 300 ms pause, repeated. Pauses are shorter than the
        // 600 ms hold, so music must stay down the whole time instead of bouncing.
        let p = call_params();
        let mut d = Dsp::new(FS);
        let mut sig = vec![];
        for _ in 0..8 { sig.extend(voice(secs(0.4), 0.3, sig.len())); sig.extend(vec![0.0; secs(0.3)]); }
        let g = run(&mut d, &sig, &p);
        let after_onset = &g[(secs(0.6) / 512)..];
        assert!(after_onset.iter().all(|&x| (x - p.duck_level).abs() < 1e-3), "music bounced during rapid speech");
    }

    #[test]
    fn speech_during_release_reducks_immediately() {
        // They stop, music starts coming back, then they talk again mid-fade.
        let p = Params { release_ms: 2000.0, ..call_params() };
        let mut d = Dsp::new(FS);
        run(&mut d, &voice(secs(1.0), 0.3, 0), &p);
        run(&mut d, &vec![0.0; secs(0.6 + 0.5)], &p); // hold + part of release
        let mid = d.gain;
        assert!(mid > p.duck_level + 0.01 && mid < 1.0, "should be mid-release, got {mid}");
        run(&mut d, &voice(secs(0.6), 0.3, 0), &p);
        assert!((d.gain - p.duck_level).abs() < 1e-3, "should re-duck, got {}", d.gain);
    }

    #[test]
    fn gain_changes_are_smooth() {
        // No step larger than the ramp allows: with 120 ms attack and 20 % level (14 dB), each
        // sample moves at most 14 dB / 5760 samples. Check the rendered output, sample by sample.
        let p = call_params();
        let mut d = Dsp::new(FS);
        let call = voice(secs(1.5), 0.3, 0);
        let music = vec![0.5f32; call.len()];
        let mut out = vec![0f32; call.len()];
        for (i, c) in call.chunks(256).enumerate() {
            let n = c.len();
            let mut outs = [(&mut out[i * 256..i * 256 + n], 1usize)];
            d.process(c, 1, &music[i * 256..i * 256 + n], 1, &mut outs, n, &p);
        }
        let max_step_db = out.windows(2)
            .map(|w| (20.0 * (w[1] / w[0]).abs().log10()).abs())
            .fold(0.0f32, f32::max);
        let allowed = -20.0 * p.duck_level.log10() / (p.attack_ms * FS / 1000.0);
        assert!(max_step_db <= allowed * 1.01, "step {max_step_db} dB > {allowed} dB");
        assert!((out.last().unwrap() / 0.5 - p.duck_level).abs() < 1e-3);
    }

    #[test]
    fn hold_and_release_settings_are_respected() {
        let p = Params { hold_ms: 1000.0, release_ms: 500.0, ..call_params() };
        let mut d = Dsp::new(FS);
        run(&mut d, &voice(secs(1.0), 0.3, 0), &p);
        run(&mut d, &vec![0.0; secs(0.9)], &p);
        assert!((d.gain - p.duck_level).abs() < 1e-3, "released before hold elapsed");
        run(&mut d, &vec![0.0; secs(0.35)], &p); // hold over, ~250 ms into a 500 ms release
        assert!(d.gain > p.duck_level + 0.01 && d.gain < 0.99, "mid-release expected, got {}", d.gain);
        run(&mut d, &vec![0.0; secs(0.4)], &p);
        assert!((d.gain - 1.0).abs() < 1e-4);
    }

    #[test]
    fn duck_level_extremes() {
        // 100 %: nothing changes. 0 %: music goes (effectively) silent, without NaNs.
        for (level, expect) in [(1.0f32, 1.0f32), (0.0, 0.001)] {
            let p = Params { duck_level: level, ..call_params() };
            let mut d = Dsp::new(FS);
            run(&mut d, &voice(secs(1.0), 0.3, 0), &p);
            assert!(d.gain.is_finite());
            assert!((d.gain - expect).abs() < 1e-4, "level {level}: gain {}", d.gain);
        }
    }

    #[test]
    fn min_speech_zero_reacts_on_first_voiced_frames() {
        let p = Params { min_speech_ms: 0.0, ..call_params() };
        let mut d = Dsp::new(FS);
        run(&mut d, &voice(secs(0.3), 0.3, 0), &p);
        assert!(d.speaking);
    }

    #[test]
    fn manual_overrides_work_without_a_call() {
        let mut d = Dsp::new(FS);
        let p = Params { override_mode: OVERRIDE_DUCK, ..Default::default() };
        run(&mut d, &vec![0.0; secs(0.5)], &p);
        assert!((d.gain - p.duck_level).abs() < 1e-3);
        let p = Params { override_mode: OVERRIDE_RESTORE, ..call_params() };
        run(&mut d, &voice(secs(1.5), 0.3, 0), &p);
        assert!((d.gain - 1.0).abs() < 1e-4, "restore must hold full volume even while they speak");
    }

    #[test]
    fn speech_over_background_noise_is_still_detected() {
        // A noisy line: rumble running the whole time, the other person talks after 3 s.
        let p = call_params();
        let mut d = Dsp::new(FS);
        let bg = noise(secs(5.0), 0.03, true);
        run(&mut d, &bg[..secs(3.0)], &p);
        assert!(!d.speaking, "noise alone must not count as speech");
        let talk: Vec<f32> = voice(secs(2.0), 0.3, 0).iter().zip(&bg[secs(3.0)..]).map(|(v, n)| v + n).collect();
        run(&mut d, &talk, &p);
        assert!(d.speaking, "speech over noise must be detected");
    }

    #[test]
    fn music_is_copied_through_gain_and_channels_map() {
        let mut d = Dsp::new(FS);
        let music = [0.1f32, 0.2, 0.1, 0.2];
        let mut a = [0f32; 2];
        let mut b = [0f32; 2];
        let mut outs = [(&mut a[..], 1usize), (&mut b[..], 1usize)]; // non-interleaved stereo
        d.process(&[], 0, &music, 2, &mut outs, 2, &Params::default());
        assert_eq!(a, [0.1, 0.1]);
        assert_eq!(b, [0.2, 0.2]);
    }
}

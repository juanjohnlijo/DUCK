// DUCK core — C interface to the Rust library (core/src/lib.rs).
#pragma once
#include <stdbool.h>
#include <stdint.h>

// Settings keys for duck_get / duck_set.
enum {
    DUCK_KEY_AUTO = 0,
    DUCK_KEY_MODE = 1,           // 0 = speech-aware, 1 = whole call
    DUCK_KEY_DUCK_LEVEL = 2,     // 0..1
    DUCK_KEY_SENSITIVITY = 3,    // 0..1
    DUCK_KEY_ATTACK = 4,         // ms
    DUCK_KEY_RELEASE = 5,        // ms
    DUCK_KEY_HOLD = 6,           // ms
    DUCK_KEY_MIN_SPEECH = 7,     // ms
    DUCK_KEY_OTHER_APPS = 8,     // bool
    DUCK_KEY_LAUNCH_AT_LOGIN = 9 // bool
};

// Meters for duck_meter.
enum {
    DUCK_METER_BAND_DB = 0,
    DUCK_METER_FLOOR_DB = 1,
    DUCK_METER_GAIN_DB = 2,
    DUCK_METER_SPEAKING = 3,
    DUCK_METER_VOICED = 4,
    DUCK_METER_MUSIC_ZERO_MS = 5,
    DUCK_METER_WANTS_DUCK = 6
};

// Family kinds for duck_family_kind.
enum { DUCK_KIND_UNKNOWN = 0, DUCK_KIND_BROWSER = 1, DUCK_KIND_OPAQUE_BROWSER = 3 };

// Settings
void duck_settings_load(const char *path);
bool duck_settings_save(const char *path);
void duck_settings_reset(void);
float duck_get(uint32_t key);
void duck_set(uint32_t key, float value);

// State
void duck_set_call_active(bool active);
void duck_set_override(uint32_t mode); // 0 auto, 1 manual duck, 2 manual restore
uint32_t duck_get_override(void);
bool duck_wants_duck(void);
uint32_t duck_effective_mode(void);
float duck_effective_level(void);
void duck_set_profile(int32_t mode, float level); // mode -1 global; level < 0 global
void duck_set_manual_session(bool on);

// Real-time audio (IO thread)
void duck_dsp_init(float sample_rate);
void duck_process(const float *call, uint32_t call_ch,
                  const float *music, uint32_t music_ch,
                  float *const *out_ptrs, const uint32_t *out_chs, uint32_t n_out,
                  uint32_t frames);
float duck_meter(uint32_t id);

// Browsers
int32_t duck_family_of(const char *bundle_id);
int32_t duck_family_kind(int32_t idx);
const char *duck_family_name(int32_t idx);
const char *duck_family_script(int32_t idx);

// Calling apps (JSON strings must be freed with duck_free_string)
char *duck_apps_json(void);
char *duck_catalog_json(void);
bool duck_apps_set_json(const char *json);
void duck_free_string(char *s);
uint32_t duck_app_count(void);
int32_t duck_match_bundle(const char *bundle_id);
int32_t duck_match_url(const char *url);
bool duck_app_owns_bundle(int32_t idx, const char *bundle_id);
bool duck_app_set_verified(int32_t idx);

// Call session
uint32_t duck_session_update(uint64_t now_ms, bool detected, const char *source);
uint32_t duck_session_source(char *buf, uint32_t len);
void duck_session_reset(void);

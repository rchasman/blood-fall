#ifndef BLOODFALL_BF_H
#define BLOODFALL_BF_H

#include <stdint.h>
#include <stddef.h>

#define BF_OK 0
#define BF_ERR -1
#define BF_TOO_SMALL -2
#define BF_EPOCH_STALE -3
#define BF_SECURE_INPUT -4
#define BF_TAP_UNAVAILABLE -5
#define BF_AX_UNAVAILABLE -6

#define BF_SYNTHETIC_TAG ((int64_t)0x424C4F4F44464C4CLL) /* "BLOODFLL" */

typedef struct {
    uint32_t kind;
    int32_t status;
    uint64_t request_id;
    uint64_t epoch;
    uint64_t time_ns;
    uint32_t payload_len;
    uint32_t flags;
} bf_event;

_Static_assert(sizeof(bf_event) == 40, "bf_event ABI must stay 40 bytes");

typedef struct {
    uint32_t accessibility;
    uint32_t screen_recording;
    uint32_t microphone;
    uint32_t speech_recognition;
} bf_perms;

_Static_assert(sizeof(bf_perms) == 16, "bf_perms ABI must stay 16 bytes");

/* Blood clock, permissions and password-manager guard */
uint64_t bf_now_ms(void);
void bf_sleep_ms(uint64_t ms);
int32_t bf_is_password_manager_bundle(const char *bundle_id);
void bf_get_permissions(bf_perms *out);

/* HUD snapshot prefetch (out = NULL, cap = 0). */
int64_t bf_ax_capture_snapshot(uint64_t max_elements, uint64_t time_budget_ms, uint8_t *out, size_t cap);

uint64_t bf_input_last_human_key_ms(void);
void bf_input_abort_all(void);

/* Native macOS HUD, click-through overlay, menu bar & on-device voice (bf_ui.m) */
void bf_ui_init_app(void);
void bf_ui_status(const uint8_t *text, size_t len);
void bf_ui_say(const uint8_t *text, size_t len, int32_t speak);
void bf_ui_cursor(double x, double y);
void bf_ui_ripple(double x, double y, int32_t secondary);
void bf_ui_key_badge(const uint8_t *label, size_t len, double dx, double dy);
void bf_ui_annotate(uint32_t kind, double x1, double y1, double x2, double y2, double radius,
                    const uint8_t *label, size_t label_len);
void bf_ui_clear_annotations(void);
void bf_ui_telemetry(const uint8_t *badge, size_t len);
void bf_ui_show_hud(void);
void bf_ui_show_permissions(void);
void bf_ui_task_begin(uint64_t task_id, const uint8_t *label, size_t label_len);
void bf_ui_task_end(uint64_t task_id, int32_t ok, const uint8_t *summary, size_t summary_len);
void bf_ui_pump(void);
uint64_t bf_ui_cancel_epoch(void);
int64_t bf_ui_poll_barge_in(uint8_t *out, size_t cap);
int64_t bf_ui_poll_prompt(uint64_t timeout_ms, int32_t *mode_out, uint8_t *out, size_t cap);
int32_t bf_ui_should_quit(void);

#endif

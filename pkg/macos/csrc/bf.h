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

typedef struct {
    uint32_t display_id;
    uint32_t image_width;
    uint32_t image_height;
    uint32_t dirty_count;
    double bounds_x;
    double bounds_y;
    double bounds_w;
    double bounds_h;
    double scale;
    double primary_height;
    double capture_ms;
    uint64_t frame_id;
    uint64_t captured_ms;
} bf_frame_meta;

_Static_assert(sizeof(bf_frame_meta) == 88, "bf_frame_meta ABI must stay 88 bytes");

/* Core clock & password-manager guard (bf_core.m) */
uint64_t bf_now_ms(void);
void bf_sleep_ms(uint64_t ms);
int32_t bf_is_password_manager_bundle(const char *bundle_id);
void bf_get_permissions(bf_perms *out);
int32_t bf_is_app_bundle(void);
int64_t bf_read_app_notes(const uint8_t *bundle_id, size_t len, uint8_t *out, size_t cap);

uint64_t bf_ax_change_count(void);
int32_t bf_ax_wait_quiet(uint64_t after_count, uint64_t quiet_ms, uint64_t max_ms);
int32_t bf_ax_running_apps(uint8_t *out, size_t cap, size_t *out_len);
int32_t bf_ax_installed_apps(uint8_t *out, size_t cap, size_t *out_len);
int32_t bf_ax_pointed_control(uint8_t *out, size_t cap, size_t *out_len);

/* Accessibility indexer & AX execution (bf_ax.m)
 * Returns JSON UTF-8 bytes into caller-owned buffer, or negative required size / BF_ERR.
 */
int64_t bf_ax_capture_snapshot(uint64_t max_elements, uint64_t time_budget_ms, uint8_t *out, size_t cap);
int64_t bf_ax_focused_context(uint8_t *out, size_t cap);
int64_t bf_ax_revalidate(uint64_t snapshot_id, uint64_t element_id, uint8_t *out, size_t cap);
int64_t bf_ax_hit_test(double x, double y, uint8_t *out, size_t cap);
int64_t bf_ax_cursor_element(uint8_t *out, size_t cap);
int32_t bf_ax_press(uint64_t handle, uint64_t expected_epoch);
int32_t bf_ax_set_value(uint64_t handle, const uint8_t *text, size_t text_len, uint64_t expected_epoch);
int32_t bf_ax_invoke_menu(const uint8_t *name, size_t name_len, uint64_t expected_epoch);
void bf_ax_invalidate_cache(void);

/* ScreenCaptureKit capture (bf_capture.m) */
int32_t bf_capture_ocr_text(uint64_t limit_ms, uint8_t *out, size_t cap, size_t *out_len);
int32_t bf_capture_start_stream(uint32_t max_width, double jpeg_quality);
void bf_capture_stop_stream(void);
int64_t bf_capture_frame(uint32_t max_width, double jpeg_quality, bf_frame_meta *meta,
                         uint8_t *jpeg_out, size_t jpeg_cap, uint8_t *tiles_out, size_t tiles_cap);
int64_t bf_capture_crop(double x, double y, double w, double h, uint32_t max_width, double jpeg_quality,
                        bf_frame_meta *meta, uint8_t *jpeg_out, size_t jpeg_cap);
void bf_capture_set_marker(double x, double y, int32_t active);

/* Tagged CGEvent input & dedicated-thread .defaultTap takeover/confirm (bf_input.m) */
uint64_t bf_input_epoch(void);
uint64_t bf_input_last_human_key_ms(void);
int32_t bf_input_start_tap(void);
void bf_input_stop_tap(void);
int32_t bf_input_tap_operational(void);
void bf_input_set_drive_active(int32_t active);
void bf_input_abort_all(void);
int32_t bf_input_move(double x, double y, uint64_t expected_epoch);
int32_t bf_input_click(double x, double y, int32_t button, int32_t count, uint64_t expected_epoch);
int32_t bf_input_drag(double x1, double y1, double x2, double y2, uint64_t expected_epoch);
int32_t bf_input_scroll(int32_t dx, int32_t dy, double x, double y, int32_t has_point, uint64_t expected_epoch);
int32_t bf_input_type(const uint8_t *text, size_t len, uint64_t expected_epoch);
int32_t bf_input_key(const uint8_t *spec, size_t len, uint64_t expected_epoch);
int32_t bf_input_hold_key(const uint8_t *spec, size_t len, uint64_t duration_ms, uint64_t expected_epoch);
int32_t bf_input_hotkey(const uint8_t *name, size_t len, uint64_t expected_epoch);
int32_t bf_input_open_app(const uint8_t *name, size_t len, uint64_t expected_epoch);
int32_t bf_input_open_url(const uint8_t *url, size_t len, uint64_t expected_epoch);
int32_t bf_confirm_wait(uint64_t nonce, uint64_t expected_epoch, uint64_t timeout_ms,
                        const uint8_t *title, size_t title_len,
                        const uint8_t *reason, size_t reason_len,
                        double x, double y, int32_t has_point,
                        uint64_t *decided_ms_out);

/* Native Apple NSURLSession HTTP/2 SSE streaming (bf_net.m)
 * Returns request_id (>0) or 0 on error.
 * Poll returns: 1 = data chunk written to out, 2 = EOF normal stop, 3 = HTTP/network error, 0 = wait/retry.
 */
uint64_t bf_http_stream_start(const uint8_t *url, size_t url_len,
                              const uint8_t *headers_json, size_t headers_len,
                              const uint8_t *body, size_t body_len);
int64_t bf_http_stream_poll(uint64_t request_id, uint64_t timeout_ms,
                            int32_t *state_out, int32_t *http_status_out,
                            uint8_t *out, size_t cap);
void bf_http_stream_cancel(uint64_t request_id);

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

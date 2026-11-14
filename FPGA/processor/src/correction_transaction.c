#include "correction_transaction.h"
#include <string.h>

#define PENDING (LFM_DPD_CTRL_STATUS_BUSY | LFM_DPD_CTRL_STATUS_CONFIG_PENDING | \
                 LFM_DPD_CTRL_STATUS_PREFETCH | LFM_DPD_CTRL_STATUS_GUARD | \
                 LFM_DPD_CTRL_STATUS_MAILBOX_REQ_PENDING)
#define MOVING (PENDING | LFM_DPD_CTRL_STATUS_RUNNING | \
                LFM_DPD_CTRL_STATUS_STOP_PENDING | LFM_DPD_CTRL_STATUS_DRAINING | \
                LFM_DPD_CTRL_STATUS_OUTPUT_VALID)

static void stage(correction_transaction_t *m, correction_transaction_stage_t next)
{
    m->stage = next;
    if (m->trace) m->trace(m->trace_context, m->submitted ? m->frame.transaction_id : 0,
                          next, m->observation.last_status,
                          m->observation.hardware_error_code);
}

const char *correction_transaction_stage_name(correction_transaction_stage_t value)
{
    static const char *names[] = {"BOOT", "BOOT_WAIT", "IDLE", "STOP",
        "WAIT_IDLE", "BEGIN", "WAIT_BEGIN", "WRITE", "READ", "SHADOW",
        "SEAL", "WAIT_SEAL", "COMMIT", "WAIT_APPLY", "RESOLVING"};
    return (unsigned)value < sizeof(names)/sizeof(names[0]) ? names[value] : "INVALID";
}

static int safe(const correction_controller_observation_t *o)
{ return (o->last_status & (MOVING | LFM_DPD_CTRL_STATUS_SAFE_IDLE)) ==
          LFM_DPD_CTRL_STATUS_SAFE_IDLE; }

static int open_image(correction_transaction_t *m)
{
    const correction_controller_observation_t *o = &m->observation;
    return safe(o) && o->ram_generation == m->generation &&
        (o->last_status & LFM_DPD_CTRL_STATUS_LUT_WRITE_ALLOWED) &&
        o->ram_state == (LFM_DPD_CTRL_RAM_STATE_DIRTY |
                         LFM_DPD_CTRL_RAM_STATE_WRITE_SESSION_OPEN);
}

static int verified(correction_transaction_t *m)
{
    const correction_controller_observation_t *o = &m->observation;
    return !(o->last_status & (PENDING | LFM_DPD_CTRL_STATUS_LUT_WRITE_ALLOWED)) &&
        (o->ram_state & (LFM_DPD_CTRL_RAM_STATE_DIRTY |
            LFM_DPD_CTRL_RAM_STATE_WRITE_SESSION_OPEN | LFM_DPD_CTRL_RAM_STATE_VERIFIED)) ==
            LFM_DPD_CTRL_RAM_STATE_VERIFIED &&
        o->ram_generation == m->generation && o->verified_generation == m->generation;
}

static void finish(correction_transaction_t *m, dpd_status_t status, uint32_t now)
{
    correction_transaction_result_t *r = &m->result;
    r->transaction_id = m->frame.transaction_id;
    r->message_type = m->frame.message_type;
    r->nyquist[0] = m->nyquist[0]; r->nyquist[1] = m->nyquist[1];
    r->header_crc = m->frame.header_crc32;
    r->payload_crc = m->frame.payload_crc32;
    r->payload_bytes = m->frame.payload_bytes;
    r->elapsed_ms = now - m->started_ms;
    r->apply_count = m->observation.apply_count_after;
    r->generation = m->generation;
    r->status = status;
    r->valid = 1;
    /* Hardware terminal is authoritative even with no live connection. */
    if (status == DPD_STATUS_OK && !m->nyquist_pending) {
        m->history[m->history_next] = *r;
        m->history_next = (m->history_next + 1U) % DPD_TRANSACTION_HISTORY_DEPTH;
    }
    m->submitted = 0;
    m->nyquist_pending = 0;
    stage(m, DPD_TX_IDLE);
}

static void resolve(correction_transaction_t *m, dpd_status_t reason)
{
    if (m->stage != DPD_TX_RESOLVING) {
        m->failure = reason;
        stage(m, DPD_TX_RESOLVING);
    }
}

void correction_transaction_init(correction_transaction_t *m, correction_controller_t *ctrl,
                          uintptr_t lut0, uintptr_t lut1,
                          correction_transaction_trace_fn trace, void *context)
{
    memset(m, 0, sizeof(*m));
    m->ctrl = ctrl; m->lut_base[0] = lut0; m->lut_base[1] = lut1;
    m->trace = trace; m->trace_context = context;
    stage(m, DPD_TX_BOOT);
}

dpd_status_t correction_transaction_submit(correction_transaction_t *m,
                                    const dpd_frame_info_t *f,
                                    const uint8_t *payload, uint32_t now)
{
    unsigned i;
    if (!f || !payload || f->message_type != DPD_MSG_UPDATE ||
        f->payload_bytes > sizeof(m->image)) return DPD_STATUS_INTERNAL;
    if (m->nyquist_fault) return DPD_STATUS_HW_REJECTED;
    for (i = 0; i < DPD_TRANSACTION_HISTORY_DEPTH; ++i) {
        const correction_transaction_result_t *r = &m->history[i];
        if (r->valid && r->transaction_id == f->transaction_id) {
            if (r->header_crc != f->header_crc32 || r->payload_crc != f->payload_crc32)
                return DPD_STATUS_DUPLICATE_CONFLICT;
            if (m->submitted || m->result.valid) return DPD_STATUS_SERVER_BUSY;
            m->result = *r;
            return DPD_STATUS_OK;
        }
    }
    if (m->submitted && m->frame.transaction_id == f->transaction_id &&
        (m->frame.header_crc32 != f->header_crc32 || m->frame.payload_crc32 != f->payload_crc32))
        return DPD_STATUS_DUPLICATE_CONFLICT;
    if (m->stage != DPD_TX_IDLE || m->result.valid) return DPD_STATUS_SERVER_BUSY;
    memset(&m->config, 0, sizeof(m->config));
    m->config.transaction_id = f->transaction_id;
    m->config.pri_max = f->pri_max; m->config.dpd_enable = f->dpd_enable;
    m->config.lut_format = f->lut_format;
    for (i = 0; i < 2; ++i) {
        const dpd_channel_descriptor_t *c = &f->channel[i];
        correction_controller_channel_config_t *v = &m->config.channel[i];
        if (c->lut_length > DPD_MAX_LUT_ENTRIES || c->lut_payload_offset > f->payload_bytes ||
            (uint64_t)c->lut_length * 4 > f->payload_bytes - c->lut_payload_offset)
            return DPD_STATUS_BAD_LUT_LAYOUT;
        v->start_word = c->start_word; v->length_words = c->length_words;
        v->f_cw = c->f_cw; v->k_cw = c->k_cw;
        v->lut_hold_cycles = c->lut_hold_cycles;
        v->lut_length = c->lut_length; v->lut_crc = c->lut_crc32;
    }
    if (correction_controller_validate_config(&m->config) != LFM_DPD_CTRL_SUCCESS)
        return DPD_STATUS_BAD_CHANNEL_RANGE;
    memcpy(m->image, payload, f->payload_bytes);
    m->frame = *f; m->started_ms = now; m->submitted = 1;
    m->stop_sent = 0; m->commit_sent = 0; m->abort_sent = 0; m->disconnected = 0;
    m->failure = DPD_STATUS_INTERNAL;
    stage(m, DPD_TX_STOP);
    return DPD_STATUS_OK;
}

dpd_status_t correction_transaction_submit_nyquist(correction_transaction_t *m,
    const dpd_frame_info_t *f, const uint8_t *payload, uint32_t now,
    int (*setter)(uint32_t, uint32_t))
{
    uint32_t z0, z1;
    if (!f || !payload || !setter || f->message_type != DPD_MSG_NYQUIST ||
        f->payload_bytes != 8U) return DPD_STATUS_UNSUPPORTED_MESSAGE;
    z0 = dpd_get_le32(payload); z1 = dpd_get_le32(payload + 4);
    if ((z0 != 1U && z0 != 2U) || (z1 != 1U && z1 != 2U))
        return DPD_STATUS_BAD_CHANNEL_RANGE;
    if (m->stage != DPD_TX_IDLE || m->submitted || m->result.valid)
        return DPD_STATUS_SERVER_BUSY;
    m->frame = *f; m->started_ms = now; m->submitted = 1;
    m->stop_sent = 0; m->commit_sent = 0; m->abort_sent = 0; m->disconnected = 0;
    m->nyquist_pending = 1; m->nyquist[0] = z0; m->nyquist[1] = z1;
    m->set_nyquist = setter;
    stage(m, DPD_TX_STOP);
    return DPD_STATUS_OK;
}

void correction_transaction_disconnect(correction_transaction_t *m)
{
    if (m->submitted) {
        m->disconnected = 1;
        resolve(m, DPD_STATUS_CONNECTION_ABORTED);
    }
}

int correction_transaction_result(correction_transaction_t *m, correction_transaction_result_t *r)
{
    if (!m->result.valid) return 0;
    *r = m->result; m->result.valid = 0;
    return 1;
}

static int shadow_write(correction_transaction_t *m)
{
    unsigned i, j;
    uint32_t values[7];
    correction_controller_t *c = m->ctrl;
    correction_controller_config_t readback;
#define WRITE_REG(off, val) do { if (c->write32(c->io_context, c->base_address + (off), (val))) return 0; } while (0)
    if (correction_controller_probe(c, &m->observation) != LFM_DPD_CTRL_SUCCESS) return 0;
    WRITE_REG(LFM_DPD_CTRL_REG_SHADOW_PRI_MAX, m->config.pri_max);
    WRITE_REG(LFM_DPD_CTRL_REG_SHADOW_DPD_ENABLE, m->config.dpd_enable);
    WRITE_REG(LFM_DPD_CTRL_REG_SHADOW_LUT_FORMAT, m->config.lut_format);
    for (i = 0; i < 2; ++i) {
        const correction_controller_channel_config_t *v = &m->config.channel[i];
        values[0] = v->start_word; values[1] = v->length_words;
        values[2] = v->f_cw; values[3] = v->k_cw;
        values[4] = v->lut_hold_cycles; values[5] = v->lut_length; values[6] = v->lut_crc;
        for (j = 0; j < 7; ++j)
            WRITE_REG(LFM_DPD_CTRL_REG_SHADOW_CH0_START_WORD + i * 32U + j * 4U, values[j]);
    }
    WRITE_REG(LFM_DPD_CTRL_REG_SHADOW_TRANSACTION_ID, m->config.transaction_id);
#undef WRITE_REG
    return correction_controller_read_shadow(c, &readback, &m->observation) == LFM_DPD_CTRL_SUCCESS &&
           memcmp(&readback, &m->config, sizeof(readback)) == 0;
}

static uint32_t crc_word(uint32_t crc, uint32_t word)
{
    unsigned i, j;
    for (i = 0; i < 4; ++i) {
        crc ^= (word >> (8U * i)) & 255U;
        for (j = 0; j < 8; ++j)
            crc = (crc >> 1) ^ ((crc & 1U) ? 0xedb88320U : 0U);
    }
    return crc;
}

static void lut_chunk(correction_transaction_t *m, int readback)
{
    unsigned n;
    const dpd_channel_descriptor_t *c = &m->frame.channel[m->channel];
    for (n = 0; n < DPD_TRANSACTION_WORD_BUDGET && m->cursor < c->lut_length; ++n, ++m->cursor) {
        uintptr_t address = m->lut_base[m->channel] + m->cursor * 4U;
        uint32_t value;
        int error;
        if (readback) {
            error = m->ctrl->read32(m->ctrl->io_context, address, &value);
            if (!error) m->crc = crc_word(m->crc, value);
        } else {
            value = dpd_get_le32(m->image + c->lut_payload_offset + m->cursor * 4U);
            error = m->ctrl->write32(m->ctrl->io_context, address, value);
        }
        if (error) { resolve(m, DPD_STATUS_BRAM_PROGRAM); return; }
    }
    if (m->cursor != c->lut_length) return;
    if (readback && (m->crc ^ 0xffffffffU) != c->lut_crc32) {
        resolve(m, DPD_STATUS_BRAM_PROGRAM); return;
    }
    m->cursor = 0; m->crc = 0xffffffffU;
    if (++m->channel == 2) {
        m->channel = 0;
        stage(m, readback ? DPD_TX_SHADOW : DPD_TX_READ);
    }
}

static int confirm_apply(correction_transaction_t *m)
{
    correction_controller_config_t active;
    correction_controller_observation_t after = {0};
    uint32_t crc[2];
    correction_controller_result_t rc;
    if (!verified(m) || m->observation.active_generation != m->generation ||
        m->observation.active_transaction_id != m->frame.transaction_id ||
        m->observation.apply_count_after != m->count_before + 1U) return 0;
    if (correction_controller_read_active(m->ctrl, &active, &after) != LFM_DPD_CTRL_SUCCESS ||
        memcmp(&active, &m->config, sizeof(active))) return 0;
    if (m->ctrl->read32(m->ctrl->io_context, m->ctrl->base_address +
        LFM_DPD_CTRL_REG_LAST_LUT_CRC_CH0, &crc[0]) ||
        m->ctrl->read32(m->ctrl->io_context, m->ctrl->base_address +
        LFM_DPD_CTRL_REG_LAST_LUT_CRC_CH1, &crc[1]) ||
        crc[0] != m->config.channel[0].lut_crc || crc[1] != m->config.channel[1].lut_crc) return 0;
    rc = correction_controller_poll_session(m->ctrl, &after);
    if (rc != LFM_DPD_CTRL_SUCCESS && !(rc == LFM_DPD_CTRL_ERROR_HARDWARE_REJECTED &&
        after.hardware_error_code == LFM_DPD_CTRL_HW_ERROR_ABORT_TOO_LATE)) return 0;
    m->observation = after;
    return verified(m) && after.active_generation == m->generation &&
        after.active_transaction_id == m->frame.transaction_id &&
        after.apply_count_after == m->count_before + 1U;
}

void correction_transaction_tick(correction_transaction_t *m, uint32_t now)
{
    correction_controller_result_t rc;
    correction_controller_observation_t *o = &m->observation;
    if (m->stage == DPD_TX_IDLE) return;
    if (m->submitted && now - m->started_ms >= DPD_TRANSACTION_TIMEOUT_MS)
        resolve(m, m->commit_sent ? DPD_STATUS_APPLY_TIMEOUT : DPD_STATUS_HW_TIMEOUT);
    rc = correction_controller_poll_session(m->ctrl, o);
    if (rc == LFM_DPD_CTRL_IN_PROGRESS) return;
    if (rc != LFM_DPD_CTRL_SUCCESS && rc != LFM_DPD_CTRL_ERROR_HARDWARE_REJECTED) {
        if (m->submitted) resolve(m, DPD_STATUS_HW_REJECTED);
        return; /* Bus/ABI uncertainty never licenses a write or a terminal. */
    }
    if (m->stage == DPD_TX_BOOT) {
        if (correction_controller_write_control(m->ctrl, LFM_DPD_CTRL_CONTROL_STOP_REQUEST, o)) return;
        stage(m, DPD_TX_BOOT_WAIT); return;
    }
    if (m->stage == DPD_TX_BOOT_WAIT) {
        if (!m->abort_sent && (o->last_status & LFM_DPD_CTRL_STATUS_MAILBOX_REQ_PENDING)) {
            m->abort_sent = 1;
            (void)correction_controller_write_control(m->ctrl, LFM_DPD_CTRL_CONTROL_ABORT_PENDING, o);
            return;
        }
        if (!safe(o)) return;
        /* Record sticky diagnostics before explicitly clearing; no START. */
        if (rc == LFM_DPD_CTRL_ERROR_HARDWARE_REJECTED) {
            if (m->trace) m->trace(m->trace_context, 0, m->stage, o->last_status, o->hardware_error_code);
            (void)correction_controller_write_control(m->ctrl, LFM_DPD_CTRL_CONTROL_CLEAR_ERROR, o);
            return;
        }
        stage(m, DPD_TX_IDLE); return;
    }
    if (m->commit_sent && !(o->last_status & PENDING) &&
        o->apply_count_after == m->count_before + 1U && confirm_apply(m)) {
        finish(m, DPD_STATUS_OK, now); return;
    }
    if (rc == LFM_DPD_CTRL_ERROR_HARDWARE_REJECTED && m->stage != DPD_TX_STOP)
        resolve(m, DPD_STATUS_HW_REJECTED);
    if (m->stage == DPD_TX_RESOLVING) {
        if (!m->stop_sent) { finish(m, m->failure, now); return; }
        if (m->commit_sent && !m->abort_sent && (o->last_status & LFM_DPD_CTRL_STATUS_MAILBOX_REQ_PENDING)) {
            m->abort_sent = 1;
            (void)correction_controller_write_control(m->ctrl, LFM_DPD_CTRL_CONTROL_ABORT_PENDING, o);
            return;
        }
        /* Never infer a failed commit while count changed without a proven
         * success. Remain read-only resolving until reset/terminal is known. */
        if (safe(o) && (!m->commit_sent || o->apply_count_after == m->count_before))
            finish(m, m->failure, now);
        return;
    }
    switch (m->stage) {
    case DPD_TX_STOP:
        if (rc == LFM_DPD_CTRL_ERROR_HARDWARE_REJECTED) {
            if (m->trace) m->trace(m->trace_context, m->frame.transaction_id, m->stage,
                                  o->last_status, o->hardware_error_code);
            if (correction_controller_write_control(m->ctrl, LFM_DPD_CTRL_CONTROL_CLEAR_ERROR, o))
                resolve(m, DPD_STATUS_HW_REJECTED);
            return;
        }
        m->stop_sent = 1;
        if (correction_controller_write_control(m->ctrl, LFM_DPD_CTRL_CONTROL_STOP_REQUEST, o))
            resolve(m, DPD_STATUS_HW_REJECTED);
        else stage(m, DPD_TX_WAIT_IDLE);
        break;
    case DPD_TX_WAIT_IDLE:
        if (safe(o)) {
            if (m->nyquist_pending) {
                /* RFDC updates are serialized with LUT UPDATE and only after drain.
                 * No START here. Failed/partial updates require a successful new
                 * Nyquist request before any subsequent waveform can be accepted. */
                m->nyquist_fault = 1;
                if (m->set_nyquist(m->nyquist[0], m->nyquist[1]) == 0) {
                    m->nyquist_fault = 0;
                    finish(m, DPD_STATUS_OK, now);
                } else finish(m, DPD_STATUS_HW_REJECTED, now);
            } else { m->count_before = o->apply_count_after; stage(m, DPD_TX_BEGIN); }
        }
        break;
    case DPD_TX_BEGIN:
        if (!safe(o)) { resolve(m, DPD_STATUS_NOT_SAFE_IDLE); break; }
        m->generation = o->ram_generation + 1U;
        if (correction_controller_write_ram_command(m->ctrl, LFM_DPD_CTRL_RAM_COMMAND_BEGIN_WRITE, o))
            resolve(m, DPD_STATUS_HW_REJECTED);
        else stage(m, DPD_TX_WAIT_BEGIN);
        break;
    case DPD_TX_WAIT_BEGIN:
        if (open_image(m)) {
            m->channel = 0; m->cursor = 0; m->crc = 0xffffffffU;
            stage(m, DPD_TX_WRITE);
        }
        break;
    case DPD_TX_WRITE: case DPD_TX_READ:
        if (!open_image(m)) { resolve(m, DPD_STATUS_BRAM_PROGRAM); break; }
        lut_chunk(m, m->stage == DPD_TX_READ); break;
    case DPD_TX_SHADOW:
        if (!open_image(m) || !shadow_write(m)) resolve(m, DPD_STATUS_SHADOW_WRITE);
        else stage(m, DPD_TX_SEAL);
        break;
    case DPD_TX_SEAL:
        if (!open_image(m) || !(o->last_status & LFM_DPD_CTRL_STATUS_SHADOW_VALID) ||
            correction_controller_write_ram_command(m->ctrl, LFM_DPD_CTRL_RAM_COMMAND_SEAL_VERIFIED, o))
            resolve(m, DPD_STATUS_SHADOW_WRITE);
        else stage(m, DPD_TX_WAIT_SEAL);
        break;
    case DPD_TX_WAIT_SEAL:
        if (safe(o) && verified(m)) stage(m, DPD_TX_COMMIT);
        break;
    case DPD_TX_COMMIT:
        if (!safe(o) || !verified(m) || o->apply_count_after != m->count_before) {
            resolve(m, DPD_STATUS_COMMIT_REJECTED); break;
        }
        /* Set before MMIO: an uncertain bus return must not permit a retry. */
        m->commit_sent = 1;
        if (correction_controller_write_control(m->ctrl, LFM_DPD_CTRL_CONTROL_COMMIT, o))
            resolve(m, DPD_STATUS_COMMIT_REJECTED);
        else stage(m, DPD_TX_WAIT_APPLY);
        break;
    case DPD_TX_WAIT_APPLY:
        if (!(o->last_status & PENDING) && o->apply_count_after != m->count_before)
            resolve(m, DPD_STATUS_HW_REJECTED);
        break;
    default: break;
    }
}

#include "correction_transaction.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define CHECK(x) do { ++checks; if (!(x)) { fprintf(stderr,"FAIL %d: %s\n",__LINE__,#x); exit(1); } } while (0)
#define R(x) hw.reg[LFM_DPD_CTRL_REG_##x / 4]
#define CTRL_BASE 0x1000U
#define LUT0 0x100000U
#define LUT1 0x140000U
static unsigned checks, ticks, max_words_tick;
static struct {
    uint32_t reg[0x200/4], ram[2][65536];
    unsigned writes, reads, begin, seal, commit, aborts, starts, stops;
    int hold_begin, hold_commit, late_cancel, corrupt, fail_write, bad_shadow, reject_commit;
} hw;
static correction_transaction_t manager;
static correction_controller_t ctrl;
static dpd_frame_info_t frame;
static uint8_t image[DPD_MAX_PAYLOAD_BYTES];
static uint32_t now;

static void publish(void)
{
    unsigned i;
    R(STATUS) = LFM_DPD_CTRL_STATUS_RUNNING | LFM_DPD_CTRL_STATUS_SHADOW_VALID;
    R(RAM_STATE) = LFM_DPD_CTRL_RAM_STATE_VERIFIED | LFM_DPD_CTRL_RAM_STATE_START_ALLOWED;
    R(ACTIVE_GENERATION) = R(RAM_GENERATION);
    R(ACTIVE_TRANSACTION_ID) = R(SHADOW_TRANSACTION_ID);
    ++R(APPLY_COUNT);
    for (i = 0; i < 20; ++i) hw.reg[0x100/4+i] = hw.reg[0x40/4+i];
    R(LAST_LUT_CRC_CH0) = R(SHADOW_CH0_LUT_CRC);
    R(LAST_LUT_CRC_CH1) = R(SHADOW_CH1_LUT_CRC);
}

static int read32(void *context, uintptr_t address, uint32_t *value)
{
    (void)context;
    if (address >= LUT0 && address < LUT1 + 65536*4U) {
        unsigned ch = address >= LUT1;
        *value = hw.ram[ch][(address - (ch ? LUT1 : LUT0))/4];
        if (hw.corrupt && ch == 1 && address == LUT1 + 4) *value ^= 1;
        ++hw.reads; return 0;
    }
    CHECK(address >= CTRL_BASE && address < CTRL_BASE + sizeof(hw.reg));
    *value = hw.reg[(address-CTRL_BASE)/4]; return 0;
}

static int write32(void *context, uintptr_t address, uint32_t value)
{
    (void)context;
    if (address >= LUT0 && address < LUT1 + 65536*4U) {
        unsigned ch = address >= LUT1;
        CHECK(R(RAM_STATE) == (LFM_DPD_CTRL_RAM_STATE_DIRTY | LFM_DPD_CTRL_RAM_STATE_WRITE_SESSION_OPEN));
        if (hw.fail_write) return LFM_DPD_CTRL_MMIO_FAULT;
        hw.ram[ch][(address-(ch ? LUT1 : LUT0))/4] = value;
        ++hw.writes; return 0;
    }
    CHECK(address >= CTRL_BASE && address < CTRL_BASE + sizeof(hw.reg));
    address -= CTRL_BASE;
    if (address == LFM_DPD_CTRL_REG_CONTROL) {
        switch (value) {
        case LFM_DPD_CTRL_CONTROL_STOP_REQUEST:
            ++hw.stops;
            if (!(R(STATUS) & LFM_DPD_CTRL_STATUS_MAILBOX_REQ_PENDING))
                R(STATUS) = LFM_DPD_CTRL_STATUS_SAFE_IDLE | LFM_DPD_CTRL_STATUS_SHADOW_VALID;
            break;
        case LFM_DPD_CTRL_CONTROL_CLEAR_ERROR:
            R(STATUS) &= ~LFM_DPD_CTRL_STATUS_ERROR_STICKY; R(LAST_ERROR_CODE) = 0; break;
        case LFM_DPD_CTRL_CONTROL_COMMIT:
            CHECK(R(RAM_STATE) == LFM_DPD_CTRL_RAM_STATE_VERIFIED);
            if (hw.reject_commit) return LFM_DPD_CTRL_MMIO_SLVERR;
            ++hw.commit;
            R(STATUS) = LFM_DPD_CTRL_STATUS_BUSY | LFM_DPD_CTRL_STATUS_MAILBOX_REQ_PENDING;
            if (!hw.hold_commit) publish();
            break;
        case LFM_DPD_CTRL_CONTROL_ABORT_PENDING:
            ++hw.aborts;
            if (hw.late_cancel) {
                publish(); R(STATUS) |= LFM_DPD_CTRL_STATUS_ERROR_STICKY;
                R(LAST_ERROR_CODE) = LFM_DPD_CTRL_HW_ERROR_ABORT_TOO_LATE;
            } else {
                R(STATUS) = LFM_DPD_CTRL_STATUS_SAFE_IDLE;
                R(RAM_STATE) = LFM_DPD_CTRL_RAM_STATE_DIRTY;
            }
            break;
        case LFM_DPD_CTRL_CONTROL_START_IF_IDLE: ++hw.starts; break;
        default: CHECK(0);
        }
    } else if (address == LFM_DPD_CTRL_REG_RAM_COMMAND) {
        if (value == LFM_DPD_CTRL_RAM_COMMAND_BEGIN_WRITE) {
            ++hw.begin; ++R(RAM_GENERATION);
            R(RAM_STATE) = LFM_DPD_CTRL_RAM_STATE_DIRTY;
            R(STATUS) = LFM_DPD_CTRL_STATUS_SAFE_IDLE | LFM_DPD_CTRL_STATUS_BUSY;
            if (!hw.hold_begin) {
                R(RAM_STATE) |= LFM_DPD_CTRL_RAM_STATE_WRITE_SESSION_OPEN;
                R(STATUS) = LFM_DPD_CTRL_STATUS_SAFE_IDLE | LFM_DPD_CTRL_STATUS_LUT_WRITE_ALLOWED | LFM_DPD_CTRL_STATUS_SHADOW_VALID;
            }
        } else {
            CHECK(value == LFM_DPD_CTRL_RAM_COMMAND_SEAL_VERIFIED);
            ++hw.seal; R(RAM_STATE) = LFM_DPD_CTRL_RAM_STATE_VERIFIED;
            R(VERIFIED_GENERATION) = R(RAM_GENERATION);
            R(STATUS) = LFM_DPD_CTRL_STATUS_SAFE_IDLE | LFM_DPD_CTRL_STATUS_SHADOW_VALID;
        }
    } else if (!(hw.bad_shadow && address == LFM_DPD_CTRL_REG_SHADOW_TRANSACTION_ID))
        hw.reg[address/4] = value;
    return 0;
}

static void tick(void)
{
    unsigned before = hw.writes + hw.reads, delta;
    correction_transaction_tick(&manager, now++); ++ticks;
    delta = hw.writes + hw.reads - before;
    CHECK(delta <= DPD_TRANSACTION_WORD_BUDGET);
    if (delta > max_words_tick) max_words_tick = delta;
}

static void boot(void)
{
    correction_transaction_init(&manager, &ctrl, LUT0, LUT1, NULL, NULL);
    tick(); tick(); CHECK(manager.stage == DPD_TX_IDLE); CHECK(hw.starts == 0);
}

static void reset(void)
{
    memset(&hw, 0, sizeof(hw));
    R(IP_ID) = LFM_DPD_CTRL_IP_ID_VALUE; R(VERSION) = LFM_DPD_CTRL_VERSION_VALUE;
    R(CAPABILITY0) = LFM_DPD_CTRL_CAPABILITY0_VALUE;
    R(STATUS) = LFM_DPD_CTRL_STATUS_SAFE_IDLE;
    R(RAM_STATE) = LFM_DPD_CTRL_RAM_STATE_DIRTY;
    CHECK(correction_controller_init(&ctrl, CTRL_BASE, read32, write32, NULL) == 0);
    boot();
}

static void make_frame(uint32_t id, unsigned entries)
{
    unsigned i;
    memset(&frame, 0, sizeof(frame));
    frame.transaction_id = id; frame.message_type = DPD_MSG_UPDATE;
    frame.header_crc32 = 0x47110000U + id; frame.payload_bytes = entries*8;
    frame.pri_max = entries*2-1; frame.dpd_enable = 1; frame.lut_format = 1;
    for (i = 0; i < frame.payload_bytes; ++i) image[i] = (uint8_t)(i + id);
    for (i = 0; i < 2; ++i) {
        frame.channel[i].start_word = i*entries;
        frame.channel[i].length_words = entries;
        frame.channel[i].lut_length = entries;
        frame.channel[i].lut_hold_cycles = 1;
        frame.channel[i].lut_payload_offset = i*entries*4;
        frame.channel[i].lut_crc32 = dpd_crc32_iso_hdlc(image+i*entries*4,entries*4);
    }
    frame.payload_crc32 = dpd_crc32_iso_hdlc(image,frame.payload_bytes);
}

static correction_transaction_result_t run(void)
{
    unsigned guard = 2000;
    correction_transaction_result_t r;
    while (!manager.result.valid && guard--) tick();
    CHECK(correction_transaction_result(&manager,&r)); return r;
}

static void until(correction_transaction_stage_t target)
{
    unsigned guard = 2000;
    while (manager.stage != target && guard--) tick();
    CHECK(manager.stage == target);
}

int main(void)
{
    unsigned i, count;
    correction_transaction_result_t r, repeat;
    reset();
    for (i = 1; i <= 100; ++i) {
        make_frame(i, 65536);
        CHECK(correction_transaction_submit(&manager,&frame,image,now) == DPD_STATUS_OK);
        r = run(); CHECK(r.status == DPD_STATUS_OK); CHECK(r.apply_count == i);
        CHECK(hw.commit == i && hw.begin == i && hw.seal == i);
        CHECK(!memcmp(hw.ram[0], image, 262144)); CHECK(!memcmp(hw.ram[1], image+262144, 262144));
        count = hw.writes;
        CHECK(correction_transaction_submit(&manager,&frame,image,now) == DPD_STATUS_OK);
        CHECK(correction_transaction_result(&manager,&repeat));
        CHECK(!memcmp(&r,&repeat,sizeof(r))); CHECK(hw.writes == count && hw.commit == i);
        frame.header_crc32 ^= 1;
        CHECK(correction_transaction_submit(&manager,&frame,image,now) == DPD_STATUS_DUPLICATE_CONFLICT);
    }
    puts("MAX_100_AND_SUCCESS_HISTORY=PASS");
    reset(); make_frame(1001,16); hw.corrupt = 1;
    CHECK(correction_transaction_submit(&manager,&frame,image,now) == 0);
    r = run(); CHECK(r.status == DPD_STATUS_BRAM_PROGRAM); CHECK(hw.seal == 0 && hw.commit == 0);
    CHECK(R(RAM_STATE) & LFM_DPD_CTRL_RAM_STATE_DIRTY);
    hw.corrupt = 0; CHECK(correction_transaction_submit(&manager,&frame,image,now) == 0);
    r = run(); CHECK(r.status == 0 && hw.begin == 2);
    puts("READBACK_CRC_FAILURE_COMPLETE_RETRANSMISSION=PASS");
    reset(); make_frame(1002,16); hw.hold_begin = 1;
    CHECK(correction_transaction_submit(&manager,&frame,image,now) == 0);
    until(DPD_TX_WAIT_BEGIN); now += 5001; tick();
    CHECK(manager.stage == DPD_TX_RESOLVING && hw.begin == 1 && hw.writes == 0);
    tick(); CHECK(manager.stage == DPD_TX_RESOLVING);
    CHECK(correction_transaction_submit(&manager,&frame,image,now) == DPD_STATUS_SERVER_BUSY);
    R(STATUS) = LFM_DPD_CTRL_STATUS_SAFE_IDLE | LFM_DPD_CTRL_STATUS_LUT_WRITE_ALLOWED;
    R(RAM_STATE) |= LFM_DPD_CTRL_RAM_STATE_WRITE_SESSION_OPEN;
    r = run(); CHECK(r.status == DPD_STATUS_HW_TIMEOUT && hw.writes == 0 && hw.begin == 1);
    puts("BEGIN_TIMEOUT_READONLY_RESOLVING=PASS");
    for (i = 0; i < 2; ++i) {
        reset(); make_frame(1100+i,16); hw.hold_commit = 1; hw.late_cancel = (int)i;
        CHECK(correction_transaction_submit(&manager,&frame,image,now) == 0);
        until(DPD_TX_WAIT_APPLY); correction_transaction_disconnect(&manager);
        r = run(); CHECK(hw.aborts == 1 && hw.commit == 1);
        CHECK(r.status == (i ? DPD_STATUS_OK : DPD_STATUS_CONNECTION_ABORTED));
        CHECK(R(APPLY_COUNT) == i);
        if (i) {
            CHECK(correction_transaction_submit(&manager,&frame,image,now) == 0);
            CHECK(correction_transaction_result(&manager,&repeat)); CHECK(repeat.status == 0 && hw.commit == 1);
        } else CHECK(R(RAM_STATE) == LFM_DPD_CTRL_RAM_STATE_DIRTY);
    }
    puts("DISCONNECT_CANCEL_AND_TOO_LATE_AUTHORITATIVE_SUCCESS=PASS");
    reset(); make_frame(1200,16); R(STATUS) = LFM_DPD_CTRL_STATUS_RUNNING;
    CHECK(correction_transaction_submit(&manager,&frame,image,now) == 0);
    correction_transaction_disconnect(&manager); r = run();
    CHECK(r.status == DPD_STATUS_CONNECTION_ABORTED && hw.begin == 0 && hw.stops == 1);
    puts("DISCONNECT_BEFORE_HARDWARE_PRESERVES_OLD_RUN=PASS");
    reset(); make_frame(1300,16); R(RAM_GENERATION) = 0xffffffffU; R(APPLY_COUNT) = 0xffffffffU;
    CHECK(correction_transaction_submit(&manager,&frame,image,now) == 0);
    r = run(); CHECK(r.status == 0 && r.generation == 0 && r.apply_count == 0);
    boot(); CHECK(hw.starts == 0 && hw.commit == 1 && R(ACTIVE_TRANSACTION_ID) == 1300);
    CHECK(!manager.history[0].valid);
    puts("GENERATION_AND_COUNT_WRAP_PS_RESTART_NO_BLIND_START=PASS");
    for (i = 0; i < 3; ++i) {
        reset(); make_frame(1400+i,16);
        hw.fail_write = i == 0; hw.bad_shadow = i == 1; hw.reject_commit = i == 2;
        CHECK(correction_transaction_submit(&manager,&frame,image,now) == 0);
        r = run();
        CHECK(r.status == (i == 0 ? DPD_STATUS_BRAM_PROGRAM :
                           i == 1 ? DPD_STATUS_SHADOW_WRITE : DPD_STATUS_COMMIT_REJECTED));
        CHECK(R(APPLY_COUNT) == 0 && hw.commit == 0 && hw.starts == 0);
    }
    puts("RAM_SHADOW_COMMIT_ERRORS_DISTINCT_NO_APPLY=PASS");
    reset(); make_frame(1500,16); hw.hold_commit = 1;
    CHECK(correction_transaction_submit(&manager,&frame,image,now) == 0);
    until(DPD_TX_WAIT_APPLY); now += 5001;
    r = run(); CHECK(r.status == DPD_STATUS_APPLY_TIMEOUT && hw.aborts == 1 && R(APPLY_COUNT) == 0);
    puts("APPLY_TIMEOUT_CANCEL_TERMINAL=PASS");
    reset(); R(STATUS) = LFM_DPD_CTRL_STATUS_BUSY | LFM_DPD_CTRL_STATUS_MAILBOX_REQ_PENDING;
    correction_transaction_init(&manager, &ctrl, LUT0, LUT1, NULL, NULL);
    tick(); tick(); tick(); CHECK(manager.stage == DPD_TX_IDLE && hw.aborts == 1 && hw.starts == 0);
    puts("PS_RESTART_PENDING_CANCEL_BEFORE_ACCEPTING_IMAGE=PASS");
    reset(); R(VERSION) = 0x10000;
    correction_transaction_init(&manager, &ctrl, LUT0, LUT1, NULL, NULL);
    tick(); tick(); CHECK(manager.stage == DPD_TX_BOOT && hw.stops == 1);
    printf("WP7_MANAGER_PASS checks=%u ticks=%u max_lut_words_per_tick=%u ABI_WAVEFORM_NO_WRITE=PASS\n",
           checks,ticks,max_words_tick);
    return 0;
}

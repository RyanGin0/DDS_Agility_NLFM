#include "correction_controller.h"

#include <string.h>

#define PENDING_MASK (LFM_DPD_CTRL_STATUS_BUSY | \
    LFM_DPD_CTRL_STATUS_STOP_PENDING | LFM_DPD_CTRL_STATUS_DRAINING | \
    LFM_DPD_CTRL_STATUS_CONFIG_PENDING | LFM_DPD_CTRL_STATUS_PREFETCH | \
    LFM_DPD_CTRL_STATUS_GUARD | LFM_DPD_CTRL_STATUS_MAILBOX_REQ_PENDING)
#define RAM_VALID_MASK (LFM_DPD_CTRL_RAM_STATE_DIRTY | \
    LFM_DPD_CTRL_RAM_STATE_VERIFIED | LFM_DPD_CTRL_RAM_STATE_WRITE_SESSION_OPEN)

static int safe_idle(uint32_t status)
{
    return (status & (PENDING_MASK | LFM_DPD_CTRL_STATUS_RUNNING |
                     LFM_DPD_CTRL_STATUS_OUTPUT_VALID |
                     LFM_DPD_CTRL_STATUS_SAFE_IDLE)) ==
           LFM_DPD_CTRL_STATUS_SAFE_IDLE;
}

static void clear_observation(correction_controller_observation_t *observation,
                              correction_controller_stage_t stage,
                              uint32_t transaction_id)
{
    if (observation != NULL) {
        memset(observation, 0, sizeof(*observation));
        observation->stage = stage;
        observation->transaction_id = transaction_id;
    }
}

static void set_stage(correction_controller_observation_t *observation,
                      correction_controller_stage_t stage)
{
    if (observation != NULL) {
        observation->stage = stage;
    }
}

static correction_controller_result_t map_mmio_error(
    int status,
    int is_write,
    uintptr_t address,
    correction_controller_observation_t *observation)
{
    if (observation != NULL) {
        observation->mmio_address = address;
        observation->mmio_status = status;
    }
    if (status == LFM_DPD_CTRL_MMIO_SLVERR) {
        return LFM_DPD_CTRL_ERROR_MMIO_SLVERR;
    }
    return is_write ? LFM_DPD_CTRL_ERROR_MMIO_WRITE
                    : LFM_DPD_CTRL_ERROR_MMIO_READ;
}

static correction_controller_result_t read_register(
    correction_controller_t *controller,
    uint32_t offset,
    uint32_t *value,
    correction_controller_observation_t *observation)
{
    uintptr_t address;
    int status;

    if ((controller == NULL) || (controller->read32 == NULL) ||
        (value == NULL)) {
        return LFM_DPD_CTRL_ERROR_INVALID_ARGUMENT;
    }

    address = controller->base_address + (uintptr_t)offset;
    status = controller->read32(controller->io_context, address, value);
    if (status != LFM_DPD_CTRL_MMIO_OK) {
        return map_mmio_error(status, 0, address, observation);
    }
    return LFM_DPD_CTRL_SUCCESS;
}

static correction_controller_result_t write_register(
    correction_controller_t *controller,
    uint32_t offset,
    uint32_t value,
    correction_controller_observation_t *observation)
{
    uintptr_t address;
    int status;

    if ((controller == NULL) || (controller->write32 == NULL)) {
        return LFM_DPD_CTRL_ERROR_INVALID_ARGUMENT;
    }

    /* Fail closed before every write, including STOP and RAM_COMMAND. */
    {
        correction_controller_result_t result = correction_controller_probe(controller, observation);
        if (result != LFM_DPD_CTRL_SUCCESS) {
            return result;
        }
    }
    address = controller->base_address + (uintptr_t)offset;
    status = controller->write32(controller->io_context, address, value);
    if (status != LFM_DPD_CTRL_MMIO_OK) {
        return map_mmio_error(status, 1, address, observation);
    }
    return LFM_DPD_CTRL_SUCCESS;
}

static int command_is_valid(uint32_t command)
{
    if ((command & ~LFM_DPD_CTRL_CONTROL_VALID_MASK) != 0u) {
        return 0;
    }
    return (command == 0u) || ((command & (command - 1u)) == 0u);
}

static correction_controller_result_t read_status_checked(
    correction_controller_t *controller,
    uint32_t *status,
    correction_controller_observation_t *observation)
{
    correction_controller_result_t result;
    uint32_t error_code;

    result = read_register(controller, LFM_DPD_CTRL_REG_STATUS, status,
                           observation);
    if (result != LFM_DPD_CTRL_SUCCESS) {
        return result;
    }
    if (observation != NULL) {
        observation->last_status = *status;
    }
    if ((*status & LFM_DPD_CTRL_STATUS_ERROR_STICKY) == 0u) {
        return LFM_DPD_CTRL_SUCCESS;
    }

    result = read_register(controller, LFM_DPD_CTRL_REG_LAST_ERROR_CODE,
                           &error_code, observation);
    if (result != LFM_DPD_CTRL_SUCCESS) {
        return result;
    }
    if (observation != NULL) {
        observation->hardware_error_code = error_code;
    }
    return LFM_DPD_CTRL_ERROR_HARDWARE_REJECTED;
}

correction_controller_result_t correction_controller_probe(
    correction_controller_t *controller, correction_controller_observation_t *observation)
{
    uint32_t id, version, capability;
    correction_controller_result_t result;
    result = read_register(controller, LFM_DPD_CTRL_REG_IP_ID, &id, observation);
    if (result != LFM_DPD_CTRL_SUCCESS) return result;
    if (observation != NULL) observation->ip_id = id;
    result = read_register(controller, LFM_DPD_CTRL_REG_VERSION, &version,
                           observation);
    if (result != LFM_DPD_CTRL_SUCCESS) return result;
    if (observation != NULL) observation->version = version;
    result = read_register(controller, LFM_DPD_CTRL_REG_CAPABILITY0, &capability,
                           observation);
    if (result != LFM_DPD_CTRL_SUCCESS) return result;
    if (observation != NULL) observation->capability0 = capability;
    return (id == LFM_DPD_CTRL_IP_ID_VALUE &&
            version == LFM_DPD_CTRL_VERSION_VALUE &&
            capability == LFM_DPD_CTRL_CAPABILITY0_VALUE)
        ? LFM_DPD_CTRL_SUCCESS : LFM_DPD_CTRL_ERROR_ABI_MISMATCH;
}

correction_controller_result_t correction_controller_poll_session(
    correction_controller_t *controller, correction_controller_observation_t *observation)
{
    uint32_t status_before, generation_before, count_before;
    correction_controller_result_t result;
    if (observation == NULL) return LFM_DPD_CTRL_ERROR_INVALID_ARGUMENT;
    result = correction_controller_probe(controller, observation);
    if (result != LFM_DPD_CTRL_SUCCESS) return result;
#define READ_SAMPLE(offset, destination) do { \
    result = read_register(controller, (offset), &(destination), observation); \
    if (result != LFM_DPD_CTRL_SUCCESS) return result; \
} while (0)
    READ_SAMPLE(LFM_DPD_CTRL_REG_STATUS, status_before);
    READ_SAMPLE(LFM_DPD_CTRL_REG_RAM_GENERATION, generation_before);
    READ_SAMPLE(LFM_DPD_CTRL_REG_APPLY_COUNT, count_before);
    READ_SAMPLE(LFM_DPD_CTRL_REG_RAM_STATE, observation->ram_state);
    READ_SAMPLE(LFM_DPD_CTRL_REG_VERIFIED_GENERATION, observation->verified_generation);
    READ_SAMPLE(LFM_DPD_CTRL_REG_ACTIVE_GENERATION, observation->active_generation);
    READ_SAMPLE(LFM_DPD_CTRL_REG_ACTIVE_TRANSACTION_ID, observation->active_transaction_id);
    READ_SAMPLE(LFM_DPD_CTRL_REG_LAST_ERROR_CODE, observation->hardware_error_code);
    READ_SAMPLE(LFM_DPD_CTRL_REG_APPLY_COUNT, observation->apply_count_after);
    READ_SAMPLE(LFM_DPD_CTRL_REG_RAM_GENERATION, observation->ram_generation);
    READ_SAMPLE(LFM_DPD_CTRL_REG_STATUS, observation->last_status);
#undef READ_SAMPLE
    if (status_before != observation->last_status ||
        generation_before != observation->ram_generation ||
        count_before != observation->apply_count_after) {
        return LFM_DPD_CTRL_IN_PROGRESS;
    }
    if ((observation->last_status & LFM_DPD_CTRL_STATUS_ERROR_STICKY) != 0u) {
        return LFM_DPD_CTRL_ERROR_HARDWARE_REJECTED;
    }
    return LFM_DPD_CTRL_SUCCESS;
}

correction_controller_result_t correction_controller_write_ram_command(
    correction_controller_t *controller, uint32_t command,
    correction_controller_observation_t *observation)
{
    if (command != 0u && command != LFM_DPD_CTRL_RAM_COMMAND_BEGIN_WRITE &&
        command != LFM_DPD_CTRL_RAM_COMMAND_SEAL_VERIFIED) {
        return LFM_DPD_CTRL_ERROR_INVALID_ARGUMENT;
    }
    return write_register(controller, LFM_DPD_CTRL_REG_RAM_COMMAND, command,
                          observation);
}

static int ram_open(const correction_controller_observation_t *o)
{
    return safe_idle(o->last_status) &&
        (o->last_status & LFM_DPD_CTRL_STATUS_LUT_WRITE_ALLOWED) != 0u &&
        (o->ram_state & (RAM_VALID_MASK | LFM_DPD_CTRL_RAM_STATE_START_ALLOWED)) ==
        (LFM_DPD_CTRL_RAM_STATE_DIRTY | LFM_DPD_CTRL_RAM_STATE_WRITE_SESSION_OPEN);
}

static int ram_verified(const correction_controller_observation_t *o)
{
    return (o->last_status & (PENDING_MASK |
                             LFM_DPD_CTRL_STATUS_LUT_WRITE_ALLOWED)) == 0u &&
        (o->ram_state & RAM_VALID_MASK) == LFM_DPD_CTRL_RAM_STATE_VERIFIED &&
        o->ram_generation == o->verified_generation;
}

typedef struct {
    correction_controller_now_us_fn now_us;
    void *context;
    uint64_t deadline_us;
} deadline_t;

static int expired(const deadline_t *deadline)
{
    return deadline != NULL &&
        deadline->now_us(deadline->context) >= deadline->deadline_us;
}

static correction_controller_result_t resolving(
    correction_controller_observation_t *observation, correction_controller_result_t reason)
{
    observation->resolving = 1;
    observation->timeout_reason = reason;
    return LFM_DPD_CTRL_RESOLVING;
}

static correction_controller_result_t wait_ram(
    correction_controller_t *controller, int seal, uint32_t polls,
    const deadline_t *deadline, correction_controller_observation_t *o)
{
    uint32_t poll;
    correction_controller_result_t result;
    for (poll = 0u; poll < polls; ++poll) {
        if (expired(deadline)) break;
        result = correction_controller_poll_session(controller, o);
        if (seal) o->seal_polls = poll + 1u;
        else o->begin_polls = poll + 1u;
        if (result == LFM_DPD_CTRL_IN_PROGRESS) continue;
        if (result != LFM_DPD_CTRL_SUCCESS) return result;
        if (o->ram_generation != o->expected_generation)
            return LFM_DPD_CTRL_ERROR_GENERATION;
        if (seal && (o->ram_state & RAM_VALID_MASK) == LFM_DPD_CTRL_RAM_STATE_VERIFIED &&
            o->verified_generation != o->expected_generation)
            return LFM_DPD_CTRL_ERROR_GENERATION;
        if (seal ? (safe_idle(o->last_status) && ram_verified(o)) : ram_open(o))
            return LFM_DPD_CTRL_SUCCESS;
        /* Accepted is not completed. In-flight operations may be stuck forever. */
        if ((o->last_status & PENDING_MASK) == 0u)
            return LFM_DPD_CTRL_ERROR_RAM_STATE;
    }
    return resolving(o, seal ? LFM_DPD_CTRL_ERROR_SEAL_TIMEOUT
                             : LFM_DPD_CTRL_ERROR_BEGIN_TIMEOUT);
}

static int configs_equal(const correction_controller_config_t *left,
                         const correction_controller_config_t *right)
{
    unsigned channel;

    if ((left->transaction_id != right->transaction_id) ||
        (left->pri_max != right->pri_max) ||
        (left->dpd_enable != right->dpd_enable) ||
        (left->lut_format != right->lut_format)) {
        return 0;
    }
    for (channel = 0u; channel < 2u; ++channel) {
        const correction_controller_channel_config_t *a = &left->channel[channel];
        const correction_controller_channel_config_t *b = &right->channel[channel];

        if ((a->start_word != b->start_word) ||
            (a->length_words != b->length_words) ||
            (a->f_cw != b->f_cw) || (a->k_cw != b->k_cw) ||
            (a->lut_hold_cycles != b->lut_hold_cycles) ||
            (a->lut_length != b->lut_length) ||
            (a->lut_crc != b->lut_crc)) {
            return 0;
        }
    }
    return 1;
}

static correction_controller_result_t write_shadow(
    correction_controller_t *controller,
    const correction_controller_config_t *config,
    correction_controller_observation_t *observation)
{
    static const uint32_t channel_offsets[2][7] = {
        {
            LFM_DPD_CTRL_REG_SHADOW_CH0_START_WORD,
            LFM_DPD_CTRL_REG_SHADOW_CH0_LENGTH_WORDS,
            LFM_DPD_CTRL_REG_SHADOW_CH0_F_CW,
            LFM_DPD_CTRL_REG_SHADOW_CH0_K_CW,
            LFM_DPD_CTRL_REG_SHADOW_CH0_LUT_HOLD,
            LFM_DPD_CTRL_REG_SHADOW_CH0_LUT_LENGTH,
            LFM_DPD_CTRL_REG_SHADOW_CH0_LUT_CRC
        },
        {
            LFM_DPD_CTRL_REG_SHADOW_CH1_START_WORD,
            LFM_DPD_CTRL_REG_SHADOW_CH1_LENGTH_WORDS,
            LFM_DPD_CTRL_REG_SHADOW_CH1_F_CW,
            LFM_DPD_CTRL_REG_SHADOW_CH1_K_CW,
            LFM_DPD_CTRL_REG_SHADOW_CH1_LUT_HOLD,
            LFM_DPD_CTRL_REG_SHADOW_CH1_LUT_LENGTH,
            LFM_DPD_CTRL_REG_SHADOW_CH1_LUT_CRC
        }
    };
    uint32_t channel_values[7];
    correction_controller_result_t result;
    unsigned channel;
    unsigned field;

    result = write_register(controller, LFM_DPD_CTRL_REG_SHADOW_PRI_MAX,
                            config->pri_max, observation);
    if (result != LFM_DPD_CTRL_SUCCESS) {
        return result;
    }
    result = write_register(controller, LFM_DPD_CTRL_REG_SHADOW_DPD_ENABLE,
                            config->dpd_enable, observation);
    if (result != LFM_DPD_CTRL_SUCCESS) {
        return result;
    }
    result = write_register(controller, LFM_DPD_CTRL_REG_SHADOW_LUT_FORMAT,
                            config->lut_format, observation);
    if (result != LFM_DPD_CTRL_SUCCESS) {
        return result;
    }

    for (channel = 0u; channel < 2u; ++channel) {
        channel_values[0] = config->channel[channel].start_word;
        channel_values[1] = config->channel[channel].length_words;
        channel_values[2] = config->channel[channel].f_cw;
        channel_values[3] = config->channel[channel].k_cw;
        channel_values[4] = config->channel[channel].lut_hold_cycles;
        channel_values[5] = config->channel[channel].lut_length;
        channel_values[6] = config->channel[channel].lut_crc;
        for (field = 0u; field < 7u; ++field) {
            result = write_register(controller, channel_offsets[channel][field],
                                    channel_values[field], observation);
            if (result != LFM_DPD_CTRL_SUCCESS) {
                return result;
            }
        }
    }

    return write_register(controller,
                          LFM_DPD_CTRL_REG_SHADOW_TRANSACTION_ID,
                          config->transaction_id, observation);
}

static correction_controller_result_t read_config(
    correction_controller_t *controller,
    int active,
    correction_controller_config_t *config,
    correction_controller_observation_t *observation)
{
    static const uint32_t shadow_channel_offsets[2][7] = {
        {
            LFM_DPD_CTRL_REG_SHADOW_CH0_START_WORD,
            LFM_DPD_CTRL_REG_SHADOW_CH0_LENGTH_WORDS,
            LFM_DPD_CTRL_REG_SHADOW_CH0_F_CW,
            LFM_DPD_CTRL_REG_SHADOW_CH0_K_CW,
            LFM_DPD_CTRL_REG_SHADOW_CH0_LUT_HOLD,
            LFM_DPD_CTRL_REG_SHADOW_CH0_LUT_LENGTH,
            LFM_DPD_CTRL_REG_SHADOW_CH0_LUT_CRC
        },
        {
            LFM_DPD_CTRL_REG_SHADOW_CH1_START_WORD,
            LFM_DPD_CTRL_REG_SHADOW_CH1_LENGTH_WORDS,
            LFM_DPD_CTRL_REG_SHADOW_CH1_F_CW,
            LFM_DPD_CTRL_REG_SHADOW_CH1_K_CW,
            LFM_DPD_CTRL_REG_SHADOW_CH1_LUT_HOLD,
            LFM_DPD_CTRL_REG_SHADOW_CH1_LUT_LENGTH,
            LFM_DPD_CTRL_REG_SHADOW_CH1_LUT_CRC
        }
    };
    static const uint32_t active_channel_offsets[2][7] = {
        {
            LFM_DPD_CTRL_REG_ACTIVE_CH0_START_WORD,
            LFM_DPD_CTRL_REG_ACTIVE_CH0_LENGTH_WORDS,
            LFM_DPD_CTRL_REG_ACTIVE_CH0_F_CW,
            LFM_DPD_CTRL_REG_ACTIVE_CH0_K_CW,
            LFM_DPD_CTRL_REG_ACTIVE_CH0_LUT_HOLD,
            LFM_DPD_CTRL_REG_ACTIVE_CH0_LUT_LENGTH,
            LFM_DPD_CTRL_REG_ACTIVE_CH0_LUT_CRC
        },
        {
            LFM_DPD_CTRL_REG_ACTIVE_CH1_START_WORD,
            LFM_DPD_CTRL_REG_ACTIVE_CH1_LENGTH_WORDS,
            LFM_DPD_CTRL_REG_ACTIVE_CH1_F_CW,
            LFM_DPD_CTRL_REG_ACTIVE_CH1_K_CW,
            LFM_DPD_CTRL_REG_ACTIVE_CH1_LUT_HOLD,
            LFM_DPD_CTRL_REG_ACTIVE_CH1_LUT_LENGTH,
            LFM_DPD_CTRL_REG_ACTIVE_CH1_LUT_CRC
        }
    };
    const uint32_t (*offsets)[7] =
        active ? active_channel_offsets : shadow_channel_offsets;
    uint32_t channel_values[7];
    correction_controller_result_t result;
    unsigned channel;
    unsigned field;

    if (config == NULL) {
        return LFM_DPD_CTRL_ERROR_INVALID_ARGUMENT;
    }
    memset(config, 0, sizeof(*config));

    result = read_register(
        controller,
        active ? LFM_DPD_CTRL_REG_ACTIVE_TRANSACTION_ID
               : LFM_DPD_CTRL_REG_SHADOW_TRANSACTION_ID,
        &config->transaction_id, observation);
    if (result != LFM_DPD_CTRL_SUCCESS) {
        return result;
    }
    result = read_register(controller,
                           active ? LFM_DPD_CTRL_REG_ACTIVE_PRI_MAX
                                  : LFM_DPD_CTRL_REG_SHADOW_PRI_MAX,
                           &config->pri_max, observation);
    if (result != LFM_DPD_CTRL_SUCCESS) {
        return result;
    }
    result = read_register(controller,
                           active ? LFM_DPD_CTRL_REG_ACTIVE_DPD_ENABLE
                                  : LFM_DPD_CTRL_REG_SHADOW_DPD_ENABLE,
                           &config->dpd_enable, observation);
    if (result != LFM_DPD_CTRL_SUCCESS) {
        return result;
    }
    result = read_register(controller,
                           active ? LFM_DPD_CTRL_REG_ACTIVE_LUT_FORMAT
                                  : LFM_DPD_CTRL_REG_SHADOW_LUT_FORMAT,
                           &config->lut_format, observation);
    if (result != LFM_DPD_CTRL_SUCCESS) {
        return result;
    }

    for (channel = 0u; channel < 2u; ++channel) {
        for (field = 0u; field < 7u; ++field) {
            result = read_register(controller, offsets[channel][field],
                                   &channel_values[field], observation);
            if (result != LFM_DPD_CTRL_SUCCESS) {
                return result;
            }
        }
        config->channel[channel].start_word = channel_values[0];
        config->channel[channel].length_words = channel_values[1];
        config->channel[channel].f_cw = channel_values[2];
        config->channel[channel].k_cw = channel_values[3];
        config->channel[channel].lut_hold_cycles = channel_values[4];
        config->channel[channel].lut_length = channel_values[5];
        config->channel[channel].lut_crc = channel_values[6];
    }
    return LFM_DPD_CTRL_SUCCESS;
}

correction_controller_result_t correction_controller_init(
    correction_controller_t *controller,
    uintptr_t base_address,
    correction_controller_read32_fn read32,
    correction_controller_write32_fn write32,
    void *io_context)
{
    if ((controller == NULL) || (read32 == NULL) || (write32 == NULL) ||
        ((base_address & (uintptr_t)3u) != 0u) ||
        (base_address > UINTPTR_MAX -
                            (uintptr_t)(LFM_DPD_CTRL_APERTURE_BYTES - 1u))) {
        return LFM_DPD_CTRL_ERROR_INVALID_ARGUMENT;
    }

    controller->base_address = base_address;
    controller->read32 = read32;
    controller->write32 = write32;
    controller->io_context = io_context;
    return LFM_DPD_CTRL_SUCCESS;
}

correction_controller_result_t correction_controller_validate_config(
    const correction_controller_config_t *config)
{
    uint64_t pri_words;
    uint64_t channel_end[2];
    unsigned channel;

    if (config == NULL) {
        return LFM_DPD_CTRL_ERROR_INVALID_ARGUMENT;
    }
    if ((config->transaction_id == 0u) ||
        (config->pri_max > LFM_DPD_CTRL_MAX_PRI_MAX) ||
        ((config->dpd_enable & ~UINT32_C(1)) != 0u) ||
        (config->lut_format !=
         LFM_DPD_CTRL_LUT_FORMAT_COMPOSITE_AMPLITUDE_PHASE)) {
        return LFM_DPD_CTRL_ERROR_INVALID_CONFIG;
    }

    pri_words = (uint64_t)config->pri_max + UINT64_C(1);
    for (channel = 0u; channel < 2u; ++channel) {
        const correction_controller_channel_config_t *value =
            &config->channel[channel];
        uint64_t lut_coverage;

        if ((value->length_words == 0u) ||
            (value->length_words > LFM_DPD_CTRL_MAX_LENGTH_WORDS) ||
            (value->lut_hold_cycles == 0u) ||
            (value->lut_length == 0u) ||
            (value->lut_length > LFM_DPD_CTRL_MAX_LUT_LENGTH)) {
            return LFM_DPD_CTRL_ERROR_INVALID_CONFIG;
        }

        lut_coverage = (uint64_t)value->lut_length *
                       (uint64_t)value->lut_hold_cycles;
        if (lut_coverage < (uint64_t)value->length_words) {
            return LFM_DPD_CTRL_ERROR_INVALID_CONFIG;
        }

        channel_end[channel] = (uint64_t)value->start_word +
                               (uint64_t)value->length_words;
        if (channel_end[channel] > pri_words) {
            return LFM_DPD_CTRL_ERROR_INVALID_CONFIG;
        }
    }

    if (channel_end[0] > (uint64_t)config->channel[1].start_word) {
        return LFM_DPD_CTRL_ERROR_INVALID_CONFIG;
    }
    return LFM_DPD_CTRL_SUCCESS;
}

correction_controller_result_t correction_controller_write_control(
    correction_controller_t *controller,
    uint32_t command,
    correction_controller_observation_t *observation)
{
    correction_controller_observation_t local;
    correction_controller_result_t result;
    if (observation == NULL) observation = &local;
    clear_observation(observation, LFM_DPD_CTRL_STAGE_NONE, 0u);
    if (!command_is_valid(command)) {
        return LFM_DPD_CTRL_ERROR_INVALID_ARGUMENT;
    }
    if (command == LFM_DPD_CTRL_CONTROL_START_IF_IDLE ||
        command == LFM_DPD_CTRL_CONTROL_COMMIT) {
        result = correction_controller_poll_session(controller, observation);
        if (result != LFM_DPD_CTRL_SUCCESS) return result;
        if (!safe_idle(observation->last_status) || !ram_verified(observation))
            return LFM_DPD_CTRL_ERROR_RAM_STATE;
        if (command == LFM_DPD_CTRL_CONTROL_START_IF_IDLE &&
            ((observation->ram_state & LFM_DPD_CTRL_RAM_STATE_START_ALLOWED) == 0u ||
             observation->active_transaction_id == 0u ||
             observation->active_generation != observation->ram_generation))
            return LFM_DPD_CTRL_ERROR_RAM_STATE;
    }
    return write_register(controller, LFM_DPD_CTRL_REG_CONTROL, command,
                          observation);
}

correction_controller_result_t correction_controller_read_status(
    correction_controller_t *controller,
    uint32_t *status,
    correction_controller_observation_t *observation)
{
    clear_observation(observation, LFM_DPD_CTRL_STAGE_NONE, 0u);
    return read_status_checked(controller, status, observation);
}

correction_controller_result_t correction_controller_read_shadow(
    correction_controller_t *controller,
    correction_controller_config_t *config,
    correction_controller_observation_t *observation)
{
    clear_observation(observation, LFM_DPD_CTRL_STAGE_SHADOW_READBACK, 0u);
    return read_config(controller, 0, config, observation);
}

correction_controller_result_t correction_controller_read_active(
    correction_controller_t *controller,
    correction_controller_config_t *config,
    correction_controller_observation_t *observation)
{
    clear_observation(observation, LFM_DPD_CTRL_STAGE_ACTIVE_READBACK, 0u);
    return read_config(controller, 1, config, observation);
}

static correction_controller_result_t apply_transaction(
    correction_controller_t *controller,
    const correction_controller_config_t *config,
    const correction_controller_poll_limits_t *limits,
    const deadline_t *deadline,
    correction_controller_program_luts_fn program_luts,
    void *program_luts_context,
    correction_controller_observation_t *observation)
{
    correction_controller_config_t readback;
    correction_controller_result_t result;
    uint32_t status;
    uint32_t apply_count;
    uint32_t apply_count_before;
    uint32_t active_transaction_id;
    uint32_t expected_apply_count;
    uint32_t poll;
    correction_controller_observation_t local;

    if (observation == NULL) observation = &local;
    clear_observation(observation, LFM_DPD_CTRL_STAGE_VALIDATE,
                      (config != NULL) ? config->transaction_id : 0u);
    if ((controller == NULL) || (limits == NULL) || (program_luts == NULL)) {
        return LFM_DPD_CTRL_ERROR_INVALID_ARGUMENT;
    }
    result = correction_controller_validate_config(config);
    if (result != LFM_DPD_CTRL_SUCCESS) {
        return result;
    }

    set_stage(observation, LFM_DPD_CTRL_STAGE_PROBE);
    result = correction_controller_probe(controller, observation);
    if (result != LFM_DPD_CTRL_SUCCESS) return result;
    if (expired(deadline))
        return resolving(observation, LFM_DPD_CTRL_ERROR_SAFE_IDLE_TIMEOUT);
    set_stage(observation, LFM_DPD_CTRL_STAGE_STOP_REQUEST);
    result = write_register(controller, LFM_DPD_CTRL_REG_CONTROL,
                            LFM_DPD_CTRL_CONTROL_STOP_REQUEST, observation);
    if (result != LFM_DPD_CTRL_SUCCESS) {
        return result;
    }

    set_stage(observation, LFM_DPD_CTRL_STAGE_WAIT_SAFE_IDLE);
    for (poll = 0u; poll < limits->safe_idle_polls; ++poll) {
        if (expired(deadline)) break;
        result = read_status_checked(controller, &status, observation);
        if (observation != NULL) {
            observation->safe_idle_polls = poll + 1u;
        }
        if (result != LFM_DPD_CTRL_SUCCESS) {
            return result;
        }
        if (safe_idle(status)) {
            break;
        }
    }
    if (poll == limits->safe_idle_polls || expired(deadline)) {
        return resolving(observation, LFM_DPD_CTRL_ERROR_SAFE_IDLE_TIMEOUT);
    }

    set_stage(observation, LFM_DPD_CTRL_STAGE_BEGIN_WRITE);
    result = read_register(controller, LFM_DPD_CTRL_REG_RAM_GENERATION,
                           &observation->ram_generation, observation);
    if (result != LFM_DPD_CTRL_SUCCESS) return result;
    observation->expected_generation = observation->ram_generation + 1u;
    observation->expected_generation_valid = 1;
    if (expired(deadline))
        return resolving(observation, LFM_DPD_CTRL_ERROR_BEGIN_TIMEOUT);
    result = correction_controller_write_ram_command(controller,
        LFM_DPD_CTRL_RAM_COMMAND_BEGIN_WRITE, observation);
    if (result != LFM_DPD_CTRL_SUCCESS) return result;
    set_stage(observation, LFM_DPD_CTRL_STAGE_WAIT_BEGIN);
    result = wait_ram(controller, 0, limits->safe_idle_polls, deadline, observation);
    if (result != LFM_DPD_CTRL_SUCCESS) return result;

    set_stage(observation, LFM_DPD_CTRL_STAGE_LUT_PROGRAM);
    if (expired(deadline))
        return resolving(observation, LFM_DPD_CTRL_ERROR_BEGIN_TIMEOUT);
    {
        int callback_status = program_luts(program_luts_context);

        if (observation != NULL) {
            observation->callback_status = callback_status;
        }
        if (callback_status != 0) {
            return LFM_DPD_CTRL_ERROR_LUT_PROGRAM;
        }
    }

    if (expired(deadline))
        return resolving(observation, LFM_DPD_CTRL_ERROR_SEAL_TIMEOUT);
    result = correction_controller_poll_session(controller, observation);
    if (result != LFM_DPD_CTRL_SUCCESS) return result;
    if (!ram_open(observation)) return LFM_DPD_CTRL_ERROR_RAM_STATE;
    if (observation->ram_generation != observation->expected_generation)
        return LFM_DPD_CTRL_ERROR_GENERATION;
    set_stage(observation, LFM_DPD_CTRL_STAGE_SHADOW_WRITE);
    result = write_shadow(controller, config, observation);
    if (result != LFM_DPD_CTRL_SUCCESS) {
        return result;
    }

    set_stage(observation, LFM_DPD_CTRL_STAGE_SHADOW_READBACK);
    result = read_config(controller, 0, &readback, observation);
    if (result != LFM_DPD_CTRL_SUCCESS) {
        return result;
    }
    if (!configs_equal(config, &readback)) {
        return LFM_DPD_CTRL_ERROR_SHADOW_READBACK;
    }

    set_stage(observation, LFM_DPD_CTRL_STAGE_SHADOW_VALID);
    result = read_status_checked(controller, &status, observation);
    if (result != LFM_DPD_CTRL_SUCCESS) {
        return result;
    }
    if ((status & LFM_DPD_CTRL_STATUS_SHADOW_VALID) == 0u) {
        return LFM_DPD_CTRL_ERROR_SHADOW_INVALID;
    }

    set_stage(observation, LFM_DPD_CTRL_STAGE_SEAL_VERIFIED);
    if (expired(deadline))
        return resolving(observation, LFM_DPD_CTRL_ERROR_SEAL_TIMEOUT);
    result = correction_controller_write_ram_command(controller,
        LFM_DPD_CTRL_RAM_COMMAND_SEAL_VERIFIED, observation);
    if (result != LFM_DPD_CTRL_SUCCESS) return result;
    set_stage(observation, LFM_DPD_CTRL_STAGE_WAIT_SEAL);
    result = wait_ram(controller, 1, limits->safe_idle_polls, deadline, observation);
    if (result != LFM_DPD_CTRL_SUCCESS) return result;

    result = read_register(controller, LFM_DPD_CTRL_REG_APPLY_COUNT,
                           &apply_count, observation);
    if (result != LFM_DPD_CTRL_SUCCESS) {
        return result;
    }
    apply_count_before = apply_count;
    expected_apply_count = apply_count_before + 1u;
    if (observation != NULL) {
        observation->apply_count_before = apply_count;
        observation->apply_count_after = apply_count;
    }

    set_stage(observation, LFM_DPD_CTRL_STAGE_COMMIT);
    if (expired(deadline))
        return resolving(observation, LFM_DPD_CTRL_ERROR_APPLY_TIMEOUT);
    result = write_register(controller, LFM_DPD_CTRL_REG_CONTROL,
                            LFM_DPD_CTRL_CONTROL_COMMIT, observation);
    if (result != LFM_DPD_CTRL_SUCCESS) {
        return result;
    }

    set_stage(observation, LFM_DPD_CTRL_STAGE_WAIT_APPLY);
    for (poll = 0u; poll < limits->apply_polls; ++poll) {
        if (expired(deadline)) break;
        result = read_status_checked(controller, &status, observation);
        if (observation != NULL) {
            observation->apply_polls = poll + 1u;
        }
        if (result != LFM_DPD_CTRL_SUCCESS &&
            !(result == LFM_DPD_CTRL_ERROR_HARDWARE_REJECTED &&
              observation->hardware_error_code == LFM_DPD_CTRL_HW_ERROR_ABORT_TOO_LATE)) {
            return result;
        }

        result = read_register(controller, LFM_DPD_CTRL_REG_APPLY_COUNT,
                               &apply_count, observation);
        if (result != LFM_DPD_CTRL_SUCCESS) {
            return result;
        }
        result = read_register(controller,
                               LFM_DPD_CTRL_REG_ACTIVE_TRANSACTION_ID,
                               &active_transaction_id, observation);
        if (result != LFM_DPD_CTRL_SUCCESS) {
            return result;
        }
        if (observation != NULL) {
            observation->apply_count_after = apply_count;
            observation->active_transaction_id = active_transaction_id;
        }

        if (apply_count == expected_apply_count) {
            if (active_transaction_id != config->transaction_id) {
                return LFM_DPD_CTRL_ERROR_ACTIVE_TRANSACTION_ID;
            }
            if ((status & PENDING_MASK) == 0u) break;
            continue;
        }
        if (apply_count != apply_count_before) {
            return LFM_DPD_CTRL_ERROR_APPLY_COUNT;
        }
    }
    if (poll == limits->apply_polls || expired(deadline)) {
        return resolving(observation, LFM_DPD_CTRL_ERROR_APPLY_TIMEOUT);
    }

    set_stage(observation, LFM_DPD_CTRL_STAGE_ACTIVE_READBACK);
    result = read_config(controller, 1, &readback, observation);
    if (result != LFM_DPD_CTRL_SUCCESS) {
        return result;
    }
    if (!configs_equal(config, &readback)) {
        return LFM_DPD_CTRL_ERROR_ACTIVE_READBACK;
    }

    result = read_register(controller, LFM_DPD_CTRL_REG_LAST_LUT_CRC_CH0,
                           &status, observation);
    if (result != LFM_DPD_CTRL_SUCCESS) {
        return result;
    }
    if (observation != NULL) {
        observation->last_lut_crc[0] = status;
    }
    if (status != config->channel[0].lut_crc) {
        return LFM_DPD_CTRL_ERROR_ACTIVE_READBACK;
    }
    result = read_register(controller, LFM_DPD_CTRL_REG_LAST_LUT_CRC_CH1,
                           &status, observation);
    if (result != LFM_DPD_CTRL_SUCCESS) {
        return result;
    }
    if (observation != NULL) {
        observation->last_lut_crc[1] = status;
    }
    if (status != config->channel[1].lut_crc) {
        return LFM_DPD_CTRL_ERROR_ACTIVE_READBACK;
    }

    result = read_register(controller, LFM_DPD_CTRL_REG_APPLY_COUNT,
                           &apply_count, observation);
    if (result != LFM_DPD_CTRL_SUCCESS) {
        return result;
    }
    if (observation != NULL) {
        observation->apply_count_after = apply_count;
    }
    if (apply_count != expected_apply_count) {
        return LFM_DPD_CTRL_ERROR_APPLY_COUNT;
    }

    /* Running OUTPUT_VALID may change between the two STATUS reads. A torn
     * observation is not a failed apply: retry reads only, using the original
     * deadline/poll bound. Never issue another COMMIT during resolution. */
    for (poll = 0u; poll < limits->apply_polls; ++poll) {
        if (expired(deadline)) break;
        result = correction_controller_poll_session(controller, observation);
        if (result != LFM_DPD_CTRL_IN_PROGRESS) break;
    }
    if (poll == limits->apply_polls || expired(deadline))
        return resolving(observation, LFM_DPD_CTRL_ERROR_APPLY_TIMEOUT);
    if (result != LFM_DPD_CTRL_SUCCESS &&
        !(result == LFM_DPD_CTRL_ERROR_HARDWARE_REJECTED &&
          observation->hardware_error_code == LFM_DPD_CTRL_HW_ERROR_ABORT_TOO_LATE))
        return result;
    if (!ram_verified(observation)) return LFM_DPD_CTRL_ERROR_RAM_STATE;
    if (observation->ram_generation != observation->expected_generation ||
        observation->active_generation != observation->expected_generation)
        return LFM_DPD_CTRL_ERROR_GENERATION;
    if (observation->apply_count_after != expected_apply_count)
        return LFM_DPD_CTRL_ERROR_APPLY_COUNT;
    if (observation->active_transaction_id != config->transaction_id)
        return LFM_DPD_CTRL_ERROR_ACTIVE_TRANSACTION_ID;
    set_stage(observation, LFM_DPD_CTRL_STAGE_COMPLETE);
    return LFM_DPD_CTRL_SUCCESS;
}

correction_controller_result_t correction_controller_apply_transaction(
    correction_controller_t *controller, const correction_controller_config_t *config,
    const correction_controller_poll_limits_t *limits,
    correction_controller_program_luts_fn program_luts, void *program_luts_context,
    correction_controller_observation_t *observation)
{
    return apply_transaction(controller, config, limits, NULL, program_luts,
                             program_luts_context, observation);
}

correction_controller_result_t correction_controller_apply_transaction_until(
    correction_controller_t *controller, const correction_controller_config_t *config,
    correction_controller_now_us_fn now_us, void *clock_context, uint64_t deadline_us,
    correction_controller_program_luts_fn program_luts, void *program_luts_context,
    correction_controller_observation_t *observation)
{
    const correction_controller_poll_limits_t limits = {UINT32_MAX, UINT32_MAX};
    deadline_t deadline;
    if (now_us == NULL) return LFM_DPD_CTRL_ERROR_INVALID_ARGUMENT;
    deadline.now_us = now_us;
    deadline.context = clock_context;
    deadline.deadline_us = deadline_us;
    return apply_transaction(controller, config, &limits, &deadline, program_luts,
                             program_luts_context, observation);
}

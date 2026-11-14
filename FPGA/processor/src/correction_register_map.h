#ifndef CORRECTION_REGISTER_MAP_H
#define CORRECTION_REGISTER_MAP_H

/*
 * Single generated-platform adapter for the frozen WP3/WP4 logical names.
 *
 * Vivado/Vitis derives the physical macro spelling from the BD instance and
 * address-block names.  Production code uses only the four logical apertures
 * below; there are deliberately no numeric address fallbacks in this file.
 */
#include "xparameters.h"

#ifndef XPAR_LFM_DPD_CTRL_BASEADDR
# if defined(XPAR_LFM_DPD_CTRL_AXI_0_BASEADDR)
#  define XPAR_LFM_DPD_CTRL_BASEADDR XPAR_LFM_DPD_CTRL_AXI_0_BASEADDR
#  define XPAR_LFM_DPD_CTRL_HIGHADDR XPAR_LFM_DPD_CTRL_AXI_0_HIGHADDR
# elif defined(XPAR_LFM_DPD_CTRL_AXI_0_S_AXI_BASEADDR)
#  define XPAR_LFM_DPD_CTRL_BASEADDR XPAR_LFM_DPD_CTRL_AXI_0_S_AXI_BASEADDR
#  define XPAR_LFM_DPD_CTRL_HIGHADDR XPAR_LFM_DPD_CTRL_AXI_0_S_AXI_HIGHADDR
# endif
#endif

#ifndef XPAR_LFM_DPD_LUT_CH0_BASEADDR
# if defined(XPAR_DPD_LUT_CH0_AXI_S_AXI_BASEADDR)
#  define XPAR_LFM_DPD_LUT_CH0_BASEADDR XPAR_DPD_LUT_CH0_AXI_S_AXI_BASEADDR
#  define XPAR_LFM_DPD_LUT_CH0_HIGHADDR XPAR_DPD_LUT_CH0_AXI_S_AXI_HIGHADDR
# elif defined(XPAR_DPD_LUT_CH0_AXI_BASEADDR)
#  define XPAR_LFM_DPD_LUT_CH0_BASEADDR XPAR_DPD_LUT_CH0_AXI_BASEADDR
#  define XPAR_LFM_DPD_LUT_CH0_HIGHADDR XPAR_DPD_LUT_CH0_AXI_HIGHADDR
# endif
#endif

#ifndef XPAR_LFM_DPD_LUT_CH1_BASEADDR
# if defined(XPAR_DPD_LUT_CH1_AXI_S_AXI_BASEADDR)
#  define XPAR_LFM_DPD_LUT_CH1_BASEADDR XPAR_DPD_LUT_CH1_AXI_S_AXI_BASEADDR
#  define XPAR_LFM_DPD_LUT_CH1_HIGHADDR XPAR_DPD_LUT_CH1_AXI_S_AXI_HIGHADDR
# elif defined(XPAR_DPD_LUT_CH1_AXI_BASEADDR)
#  define XPAR_LFM_DPD_LUT_CH1_BASEADDR XPAR_DPD_LUT_CH1_AXI_BASEADDR
#  define XPAR_LFM_DPD_LUT_CH1_HIGHADDR XPAR_DPD_LUT_CH1_AXI_HIGHADDR
# endif
#endif

/* Infer the pruned lab platform only from a complete absence of all legacy
 * apertures and presence of the generated online aperture. Partial maps fail.
 * An explicit WAVEFORM_LAB_PLATFORM=1 also selects this path; no fake addresses. */
#ifndef WAVEFORM_LAB_PLATFORM
# if defined(XPAR_LFM_DPD_CTRL_BASEADDR) && defined(XPAR_LFM_DPD_CTRL_HIGHADDR) && \
     defined(XPAR_LFM_DPD_LUT_CH0_BASEADDR) && defined(XPAR_LFM_DPD_LUT_CH0_HIGHADDR) && \
     defined(XPAR_LFM_DPD_LUT_CH1_BASEADDR) && defined(XPAR_LFM_DPD_LUT_CH1_HIGHADDR)
#  define WAVEFORM_LAB_PLATFORM 0
# elif !defined(XPAR_LFM_DPD_CTRL_BASEADDR) && !defined(XPAR_LFM_DPD_CTRL_HIGHADDR) && \
       !defined(XPAR_LFM_DPD_LUT_CH0_BASEADDR) && !defined(XPAR_LFM_DPD_LUT_CH0_HIGHADDR) && \
       !defined(XPAR_LFM_DPD_LUT_CH1_BASEADDR) && !defined(XPAR_LFM_DPD_LUT_CH1_HIGHADDR) && \
       defined(XPAR_WAVEFORM_CONTROL_BASEADDR) && defined(XPAR_WAVEFORM_CONTROL_HIGHADDR)
#  define WAVEFORM_LAB_PLATFORM 1
# else
#  error "Generated hardware map is incomplete; neither legacy nor compact lab"
# endif
#endif
#if WAVEFORM_LAB_PLATFORM != 0 && WAVEFORM_LAB_PLATFORM != 1
# error "WAVEFORM_LAB_PLATFORM must be 0 or 1"
#endif
#if WAVEFORM_LAB_PLATFORM
# if !defined(XPAR_WAVEFORM_CONTROL_BASEADDR) || !defined(XPAR_WAVEFORM_CONTROL_HIGHADDR)
#  error "Compact lab requires the generated online command aperture"
# endif
#else
#if !defined(XPAR_LFM_DPD_CTRL_BASEADDR) || \
    !defined(XPAR_LFM_DPD_CTRL_HIGHADDR)
# error "Generated xparameters.h has no WP3 control aperture"
#endif

#if !defined(XPAR_LFM_DPD_LUT_CH0_BASEADDR) || \
    !defined(XPAR_LFM_DPD_LUT_CH0_HIGHADDR) || \
    !defined(XPAR_LFM_DPD_LUT_CH1_BASEADDR) || \
    !defined(XPAR_LFM_DPD_LUT_CH1_HIGHADDR)
# error "Generated xparameters.h has no complete WP4 LUT aperture pair"
#endif
#endif /* !WAVEFORM_LAB_PLATFORM */

#endif

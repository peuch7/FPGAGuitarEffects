// highpass_alpha_table.svh - GENERATED, do not edit.
//
// One-pole highpass coefficients alpha = (sqrt((1-c)(3-c)) - c) / (3 - 4c),
// c = cos(2 pi f / fs): exactly -3 dB at f. Unsigned Q16, one entry every
// 64 Hz from 0 Hz (fs = 48000).
// Regenerate with: python3 effects/highpass/gen_alpha_table.py

`ifndef HIGHPASS_ALPHA_TABLE_SVH
`define HIGHPASS_ALPHA_TABLE_SVH

`define HIGHPASS_ALPHA_ENTRIES   33
`define HIGHPASS_ALPHA_WIDTH     17
`define HIGHPASS_ALPHA_STEP_BITS 6
`define HIGHPASS_F_TOP_HZ        2000

`define HIGHPASS_ALPHA_INIT \
    alpha_tab[0] = 17'd65536; \
    alpha_tab[1] = 17'd64994; \
    alpha_tab[2] = 17'd64465; \
    alpha_tab[3] = 17'd63949; \
    alpha_tab[4] = 17'd63445; \
    alpha_tab[5] = 17'd62954; \
    alpha_tab[6] = 17'd62474; \
    alpha_tab[7] = 17'd62005; \
    alpha_tab[8] = 17'd61548; \
    alpha_tab[9] = 17'd61101; \
    alpha_tab[10] = 17'd60664; \
    alpha_tab[11] = 17'd60237; \
    alpha_tab[12] = 17'd59819; \
    alpha_tab[13] = 17'd59411; \
    alpha_tab[14] = 17'd59012; \
    alpha_tab[15] = 17'd58622; \
    alpha_tab[16] = 17'd58240; \
    alpha_tab[17] = 17'd57867; \
    alpha_tab[18] = 17'd57501; \
    alpha_tab[19] = 17'd57144; \
    alpha_tab[20] = 17'd56793; \
    alpha_tab[21] = 17'd56451; \
    alpha_tab[22] = 17'd56115; \
    alpha_tab[23] = 17'd55786; \
    alpha_tab[24] = 17'd55464; \
    alpha_tab[25] = 17'd55149; \
    alpha_tab[26] = 17'd54840; \
    alpha_tab[27] = 17'd54537; \
    alpha_tab[28] = 17'd54241; \
    alpha_tab[29] = 17'd53950; \
    alpha_tab[30] = 17'd53665; \
    alpha_tab[31] = 17'd53385; \
    alpha_tab[32] = 17'd53111;

`endif

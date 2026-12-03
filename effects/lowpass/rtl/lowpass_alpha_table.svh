// lowpass_alpha_table.svh - GENERATED, do not edit.
//
// One-pole lowpass coefficients alpha = 1 - p, with p = b - sqrt(b^2 - 1) and
// b = 2 - cos(2 pi f / fs): exactly -3 dB at f. Unsigned Q16, one entry every
// 256 Hz from 0 Hz (fs = 48000).
// Regenerate with: python3 effects/lowpass/gen_alpha_table.py

`ifndef LOWPASS_ALPHA_TABLE_SVH
`define LOWPASS_ALPHA_TABLE_SVH

`define LOWPASS_ALPHA_ENTRIES   41
`define LOWPASS_ALPHA_WIDTH     17
`define LOWPASS_ALPHA_STEP_BITS 8

`define LOWPASS_ALPHA_INIT \
    alpha_tab[0] = 17'd0; \
    alpha_tab[1] = 17'd2160; \
    alpha_tab[2] = 17'd4247; \
    alpha_tab[3] = 17'd6263; \
    alpha_tab[4] = 17'd8210; \
    alpha_tab[5] = 17'd10088; \
    alpha_tab[6] = 17'd11900; \
    alpha_tab[7] = 17'd13648; \
    alpha_tab[8] = 17'd15331; \
    alpha_tab[9] = 17'd16953; \
    alpha_tab[10] = 17'd18515; \
    alpha_tab[11] = 17'd20019; \
    alpha_tab[12] = 17'd21466; \
    alpha_tab[13] = 17'd22857; \
    alpha_tab[14] = 17'd24196; \
    alpha_tab[15] = 17'd25483; \
    alpha_tab[16] = 17'd26720; \
    alpha_tab[17] = 17'd27908; \
    alpha_tab[18] = 17'd29050; \
    alpha_tab[19] = 17'd30147; \
    alpha_tab[20] = 17'd31200; \
    alpha_tab[21] = 17'd32212; \
    alpha_tab[22] = 17'd33183; \
    alpha_tab[23] = 17'd34115; \
    alpha_tab[24] = 17'd35010; \
    alpha_tab[25] = 17'd35869; \
    alpha_tab[26] = 17'd36693; \
    alpha_tab[27] = 17'd37484; \
    alpha_tab[28] = 17'd38243; \
    alpha_tab[29] = 17'd38971; \
    alpha_tab[30] = 17'd39670; \
    alpha_tab[31] = 17'd40340; \
    alpha_tab[32] = 17'd40983; \
    alpha_tab[33] = 17'd41600; \
    alpha_tab[34] = 17'd42192; \
    alpha_tab[35] = 17'd42760; \
    alpha_tab[36] = 17'd43305; \
    alpha_tab[37] = 17'd43828; \
    alpha_tab[38] = 17'd44329; \
    alpha_tab[39] = 17'd44810; \
    alpha_tab[40] = 17'd45272;

`endif

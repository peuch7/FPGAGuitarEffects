// fx_mix.svh - equal-power dry/wet mixing for effects with a q16 `mix` knob.
//
// Include it INSIDE a module body (it declares functions, which are local to the
// module that includes them), so it has no include guard:
//
//     module chorus (...);
//         `include "fx_mix.svh"
//
// Equal-power crossfade, as a chorus or phaser pedal is voiced:
//     wet gain = sin(mix * pi/2)        dry gain = cos(mix * pi/2) = sin((1 - mix) * pi/2)
// At mix 50% dry and wet are both 0.707: still equal, so the notches are as deep as
// with 0.5 each, but the sum is as loud as the dry signal on average instead of 3 dB
// quieter. The two gains' squares add to 1 within 0.011 dB across the knob.
//
// Gains are unsigned Q16 in 17 bits, 65536 = 1.0. The sum can reach 1.41 of full
// scale on a correlated input, so the caller saturates (fx_mix_out).

// sin(m * pi/2) for m in Q16: a 17-point table, interpolated with m's low 12 bits.
// round(65536 * sin(pi/2 * k/16)), k = 0..16.
function automatic logic [16:0] fx_eqpow_gain(input logic [15:0] m);
    logic [16:0] t0, t1;
    logic [28:0] step;
    begin
        case (m[15:12])
            4'd0:  begin t0 = 17'd0;     t1 = 17'd6424;  end
            4'd1:  begin t0 = 17'd6424;  t1 = 17'd12785; end
            4'd2:  begin t0 = 17'd12785; t1 = 17'd19024; end
            4'd3:  begin t0 = 17'd19024; t1 = 17'd25080; end
            4'd4:  begin t0 = 17'd25080; t1 = 17'd30893; end
            4'd5:  begin t0 = 17'd30893; t1 = 17'd36410; end
            4'd6:  begin t0 = 17'd36410; t1 = 17'd41576; end
            4'd7:  begin t0 = 17'd41576; t1 = 17'd46341; end
            4'd8:  begin t0 = 17'd46341; t1 = 17'd50660; end
            4'd9:  begin t0 = 17'd50660; t1 = 17'd54491; end
            4'd10: begin t0 = 17'd54491; t1 = 17'd57798; end
            4'd11: begin t0 = 17'd57798; t1 = 17'd60547; end
            4'd12: begin t0 = 17'd60547; t1 = 17'd62714; end
            4'd13: begin t0 = 17'd62714; t1 = 17'd64277; end
            4'd14: begin t0 = 17'd64277; t1 = 17'd65220; end
            default: begin t0 = 17'd65220; t1 = 17'd65536; end
        endcase
        step = 29'(t1 - t0) * 29'(m[11:0]);
        fx_eqpow_gain = t0 + 17'(step >> 12);
    end
endfunction

// dry * cos + wet * sin, rounded, saturated to 24 bits.
function automatic logic signed [23:0] fx_mix_out(
    input logic signed [23:0] dry,
    input logic signed [23:0] wet,
    input logic        [15:0] mix
);
    logic signed [17:0] gd, gw;
    logic signed [41:0] pd, pw, r;
    begin
        gd = $signed({1'b0, fx_eqpow_gain(16'hFFFF - mix)});
        gw = $signed({1'b0, fx_eqpow_gain(mix)});
        pd = dry * gd;                       // 24 x 18 bits, in a 42-bit context
        pw = wet * gw;
        r  = (pd + pw + 42'sd32768) >>> 16;
        if (r > 42'sd8388607)       fx_mix_out = 24'sh7F_FFFF;
        else if (r < -42'sd8388608) fx_mix_out = 24'sh80_0000;
        else                        fx_mix_out = r[23:0];
    end
endfunction

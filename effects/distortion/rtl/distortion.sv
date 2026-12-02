`timescale 1ns / 1ps

// Hard-clipping distortion with tone and drive-dependent output compensation.
// drive is an unsigned integer gain (1 = unity), normally controlled from 1 to 64.
// tone and level are unsigned Q0.16.
// Compensation is calibrated for a sine with 0.1 full-scale peak amplitude.
// Three registered stages support one input sample per clock.
module distortion (
    input  logic                     clk,
    input  logic                     rst_n,
    input  logic signed [23:0]       sample_in,
    input  logic                     sample_in_valid,
    input  logic [15:0]              drive,
    input  logic [15:0]              tone,
    input  logic [15:0]              level,

    output logic signed [23:0]       sample_out,
    output logic                    sample_out_valid
);

    localparam logic signed [39:0] MAX_SAMPLE = 40'sd8388607;
    localparam logic signed [39:0] MIN_SAMPLE = -40'sd8388608;

    // Match the clipped reference sine's RMS to its drive = 1 value.
    // Entries cover gain 1 through 65536 with 16 segments per octave.
    // Coefficients are Q0.16 with a seventeenth bit for exact unity (65536).
    localparam logic [16:0] NORMALIZATION_GAIN [0:256] = '{
        17'd65536, 17'd61681, 17'd58254, 17'd55188, 17'd52429, 17'd49932, 17'd47663, 17'd45590,
        17'd43691, 17'd41943, 17'd40330, 17'd38836, 17'd37449, 17'd36158, 17'd34953, 17'd33825,
        17'd32768, 17'd30840, 17'd29127, 17'd27594, 17'd26214, 17'd24966, 17'd23831, 17'd22795,
        17'd21845, 17'd20972, 17'd20165, 17'd19418, 17'd18725, 17'd18079, 17'd17476, 17'd16913,
        17'd16384, 17'd15420, 17'd14564, 17'd13797, 17'd13107, 17'd12483, 17'd11916, 17'd11398,
        17'd10923, 17'd10486, 17'd10082, 17'd9709, 17'd9362, 17'd9039, 17'd8738, 17'd8456,
        17'd8192, 17'd7710, 17'd7282, 17'd6899, 17'd6554, 17'd6319, 17'd6153, 17'd6024,
        17'd5918, 17'd5829, 17'd5752, 17'd5686, 17'd5628, 17'd5576, 17'd5530, 17'd5489,
        17'd5451, 17'd5385, 17'd5329, 17'd5282, 17'd5240, 17'd5204, 17'd5172, 17'd5143,
        17'd5118, 17'd5095, 17'd5074, 17'd5055, 17'd5037, 17'd5021, 17'd5006, 17'd4992,
        17'd4980, 17'd4957, 17'd4937, 17'd4919, 17'd4903, 17'd4889, 17'd4877, 17'd4865,
        17'd4855, 17'd4845, 17'd4836, 17'd4828, 17'd4821, 17'd4814, 17'd4808, 17'd4802,
        17'd4796, 17'd4786, 17'd4777, 17'd4769, 17'd4762, 17'd4756, 17'd4750, 17'd4745,
        17'd4740, 17'd4736, 17'd4732, 17'd4728, 17'd4725, 17'd4721, 17'd4718, 17'd4716,
        17'd4713, 17'd4708, 17'd4704, 17'd4700, 17'd4697, 17'd4694, 17'd4691, 17'd4688,
        17'd4686, 17'd4684, 17'd4682, 17'd4680, 17'd4679, 17'd4677, 17'd4676, 17'd4674,
        17'd4673, 17'd4671, 17'd4669, 17'd4667, 17'd4665, 17'd4664, 17'd4662, 17'd4661,
        17'd4660, 17'd4659, 17'd4658, 17'd4657, 17'd4656, 17'd4655, 17'd4655, 17'd4654,
        17'd4653, 17'd4652, 17'd4651, 17'd4650, 17'd4650, 17'd4649, 17'd4648, 17'd4648,
        17'd4647, 17'd4646, 17'd4646, 17'd4646, 17'd4645, 17'd4645, 17'd4644, 17'd4644,
        17'd4644, 17'd4643, 17'd4643, 17'd4642, 17'd4642, 17'd4641, 17'd4641, 17'd4641,
        17'd4641, 17'd4640, 17'd4640, 17'd4640, 17'd4640, 17'd4639, 17'd4639, 17'd4639,
        17'd4639, 17'd4639, 17'd4638, 17'd4638, 17'd4638, 17'd4638, 17'd4638, 17'd4637,
        17'd4637, 17'd4637, 17'd4637, 17'd4637, 17'd4637, 17'd4637, 17'd4637, 17'd4637,
        17'd4636, 17'd4636, 17'd4636, 17'd4636, 17'd4636, 17'd4636, 17'd4636, 17'd4636,
        17'd4636, 17'd4636, 17'd4636, 17'd4636, 17'd4635, 17'd4635, 17'd4635, 17'd4635,
        17'd4635, 17'd4635, 17'd4635, 17'd4635, 17'd4635, 17'd4635, 17'd4635, 17'd4635,
        17'd4635, 17'd4635, 17'd4635, 17'd4635, 17'd4635, 17'd4635, 17'd4635, 17'd4635,
        17'd4635, 17'd4635, 17'd4635, 17'd4635, 17'd4635, 17'd4635, 17'd4635, 17'd4635,
        17'd4634, 17'd4634, 17'd4634, 17'd4634, 17'd4634, 17'd4634, 17'd4634, 17'd4634,
        17'd4634, 17'd4634, 17'd4634, 17'd4634, 17'd4634, 17'd4634, 17'd4634, 17'd4634,
        17'd4634, 17'd4634, 17'd4634, 17'd4634, 17'd4634, 17'd4634, 17'd4634, 17'd4634,
        17'd4634
    };

    function automatic logic [16:0] normalization_gain(
        input logic [15:0] drive_value
    );
        logic [3:0] octave;
        logic [31:0] position;
        logic [7:0] index;
        logic [11:0] fraction;
        logic signed [17:0] gain0;
        logic signed [17:0] gain1;
        logic signed [17:0] difference;
        logic signed [30:0] interpolation_product;
        logic signed [30:0] interpolated_gain;

        if (drive_value <= 16'd1) begin
            normalization_gain = 17'd65536;
        end else begin
            casez (drive_value)
                16'b1???????????????: octave = 4'd15;
                16'b01??????????????: octave = 4'd14;
                16'b001?????????????: octave = 4'd13;
                16'b0001????????????: octave = 4'd12;
                16'b00001???????????: octave = 4'd11;
                16'b000001??????????: octave = 4'd10;
                16'b0000001?????????: octave = 4'd9;
                16'b00000001????????: octave = 4'd8;
                16'b000000001???????: octave = 4'd7;
                16'b0000000001??????: octave = 4'd6;
                16'b00000000001?????: octave = 4'd5;
                16'b000000000001????: octave = 4'd4;
                16'b0000000000001???: octave = 4'd3;
                16'b00000000000001??: octave = 4'd2;
                16'b000000000000001?: octave = 4'd1;
                default:             octave = 4'd0;
            endcase

            position = {drive_value, 16'b0} >> octave;
            index = {octave, position[15:12]};
            fraction = position[11:0];
            gain0 = $signed({1'b0, NORMALIZATION_GAIN[index]});
            gain1 = $signed({1'b0,
                NORMALIZATION_GAIN[{1'b0, index} + 9'd1]});
            difference = gain1 - gain0;
            interpolation_product = difference * $signed({1'b0, fraction});
            interpolated_gain = 31'(gain0) + (interpolation_product >>> 12);
            normalization_gain = 17'(interpolated_gain);
        end
    endfunction

    // Tone filter: y[n] = y[n-1] + alpha * (x[n] - y[n-1]).
    // Alpha is Q0.16, calibrated at 48 kHz for cutoff = 800 * 15^tone.
    logic signed [23:0] tone_state;

    function automatic logic [15:0] tone_alpha_lut(
        input logic [4:0] index
    );
        case (index)
            5'd0:  tone_alpha_lut = 16'd6516;
            5'd1:  tone_alpha_lut = 16'd7645;
            5'd2:  tone_alpha_lut = 16'd8954;
            5'd3:  tone_alpha_lut = 16'd10466;
            5'd4:  tone_alpha_lut = 16'd12205;
            5'd5:  tone_alpha_lut = 16'd14194;
            5'd6:  tone_alpha_lut = 16'd16454;
            5'd7:  tone_alpha_lut = 16'd19003;
            5'd8:  tone_alpha_lut = 16'd21850;
            5'd9:  tone_alpha_lut = 16'd24999;
            5'd10: tone_alpha_lut = 16'd28435;
            5'd11: tone_alpha_lut = 16'd32131;
            5'd12: tone_alpha_lut = 16'd36035;
            5'd13: tone_alpha_lut = 16'd40073;
            5'd14: tone_alpha_lut = 16'd44147;
            5'd15: tone_alpha_lut = 16'd48138;
            5'd16: tone_alpha_lut = 16'd51912;
            default: tone_alpha_lut = 16'd51912;
        endcase
    endfunction

    logic signed [39:0] driven_wide;
    logic signed [23:0] clipped;

    assign driven_wide = sample_in * $signed({1'b0, drive});

    always_comb begin
        if (driven_wide > MAX_SAMPLE) begin
            clipped = 24'sd8388607;
        end else if (driven_wide < MIN_SAMPLE) begin
            clipped = 24'sh800000;
        end else begin
            clipped = driven_wide[23:0];
        end
    end

    logic [3:0] tone_index;
    logic [11:0] tone_fraction;
    logic [15:0] alpha_low;
    logic [15:0] alpha_high;
    logic [15:0] alpha_delta;
    logic [27:0] alpha_interp_product;
    logic [15:0] alpha;

    always_comb begin
        tone_index = tone[15:12];
        tone_fraction = tone[11:0];
        alpha_low = tone_alpha_lut({1'b0, tone_index});
        alpha_high = tone_alpha_lut({1'b0, tone_index} + 5'd1);
        alpha_delta = alpha_high - alpha_low;
        alpha_interp_product = alpha_delta * tone_fraction;
        alpha = alpha_low + alpha_interp_product[27:12];
    end

    logic signed [24:0] tone_difference;
    logic signed [41:0] tone_product;
    logic signed [41:0] tone_delta;
    logic signed [41:0] tone_next_wide;
    logic signed [23:0] tone_next;

    always_comb begin
        tone_difference = $signed({clipped[23], clipped})
            - $signed({tone_state[23], tone_state});
        tone_product = tone_difference * $signed({1'b0, alpha});
        tone_delta = tone_product >>> 16;
        tone_next_wide = $signed({{18{tone_state[23]}}, tone_state}) + tone_delta;
        tone_next = tone_next_wide[23:0];
    end

    logic signed [23:0] tone_sample;
    logic [16:0] normalization_stage1;
    logic [15:0] level_stage1;
    logic tone_valid;
    logic signed [41:0] normalization_product;
    logic signed [23:0] normalized_sample;
    logic [15:0] level_stage2;
    logic normalized_valid;
    logic signed [40:0] level_product;

    assign normalization_product = tone_sample
        * $signed({1'b0, normalization_stage1});
    assign level_product = normalized_sample * $signed({1'b0, level_stage2});

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            tone_state <= '0;
            tone_sample <= '0;
            normalization_stage1 <= 17'd65536;
            level_stage1 <= '0;
            tone_valid <= 1'b0;
            normalized_sample <= '0;
            level_stage2 <= '0;
            normalized_valid <= 1'b0;
            sample_out <= '0;
            sample_out_valid <= 1'b0;
        end else begin
            // Stage 1 updates the filter once per valid input sample and
            // captures its compensation and output-level settings.
            tone_valid <= sample_in_valid;
            if (sample_in_valid) begin
                tone_state <= tone_next;
                tone_sample <= tone_next;
                normalization_stage1 <= normalization_gain(drive);
                level_stage1 <= level;
            end

            // Stage 2 compensates for the gain added by driving the clipper.
            normalized_valid <= tone_valid;
            if (tone_valid) begin
                normalized_sample <= 24'(normalization_product >>> 16);
                level_stage2 <= level_stage1;
            end

            // Stage 3 applies the independent final output level.
            sample_out_valid <= normalized_valid;
            if (normalized_valid) begin
                sample_out <= 24'(level_product >>> 16);
            end
        end
    end

endmodule

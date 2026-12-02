`timescale 1ns / 1ps
`include "tanh_lut.svh"

// Soft-clipping overdrive with asymmetric drive into the existing tanh LUT.
// drive is Q8.8. level and asymmetry are unsigned Q0.16.
// Asymmetry increases positive-half drive and decreases negative-half drive.
// Drive-dependent output compensation is calibrated at 0.1 full-scale peak.
// The registered pipeline has four stages.
module overdrive (
    input  logic                     clk,
    input  logic                     rst_n,
    input  logic signed [23:0]       sample_in,
    input  logic                     sample_in_valid,
    input  logic [15:0]              drive,
    input  logic [15:0]              level,
    input  logic [15:0]              asymmetry,

    output logic signed [23:0]       sample_out,
    output logic                    sample_out_valid
);

    // Calibrated for a symmetric sine with 0.1 full-scale peak amplitude.
    // Each coefficient matches its RMS to drive = 1.0. No boost below 1.0.
    // 32 segments per octave cover drive = 1 through 256, with interpolation.
    localparam logic [16:0] NORMALIZATION_GAIN [0:256] = '{
        17'd65536, 17'd63560, 17'd61701, 17'd59948, 17'd58293, 17'd56727, 17'd55245, 17'd53838,
        17'd52502, 17'd51232, 17'd50022, 17'd48869, 17'd47768, 17'd46717, 17'd45711, 17'd44749,
        17'd43826, 17'd42942, 17'd42093, 17'd41278, 17'd40494, 17'd39740, 17'd39014, 17'd38315,
        17'd37641, 17'd36991, 17'd36363, 17'd35757, 17'd35171, 17'd34604, 17'd34056, 17'd33526,
        17'd33012, 17'd32032, 17'd31109, 17'd30241, 17'd29420, 17'd28645, 17'd27911, 17'd27216,
        17'd26555, 17'd25927, 17'd25330, 17'd24761, 17'd24218, 17'd23700, 17'd23204, 17'd22731,
        17'd22277, 17'd21842, 17'd21425, 17'd21025, 17'd20640, 17'd20271, 17'd19915, 17'd19573,
        17'd19243, 17'd18925, 17'd18619, 17'd18323, 17'd18037, 17'd17761, 17'd17495, 17'd17237,
        17'd16987, 17'd16511, 17'd16065, 17'd15644, 17'd15249, 17'd14875, 17'd14523, 17'd14189,
        17'd13873, 17'd13573, 17'd13288, 17'd13017, 17'd12760, 17'd12514, 17'd12280, 17'd12057,
        17'd11844, 17'd11640, 17'd11445, 17'd11258, 17'd11079, 17'd10907, 17'd10743, 17'd10585,
        17'd10433, 17'd10287, 17'd10146, 17'd10011, 17'd9881, 17'd9756, 17'd9635, 17'd9518,
        17'd9406, 17'd9192, 17'd8993, 17'd8807, 17'd8633, 17'd8469, 17'd8316, 17'd8172,
        17'd8036, 17'd7908, 17'd7787, 17'd7673, 17'd7565, 17'd7463, 17'd7367, 17'd7275,
        17'd7188, 17'd7106, 17'd7027, 17'd6953, 17'd6881, 17'd6814, 17'd6749, 17'd6688,
        17'd6629, 17'd6573, 17'd6519, 17'd6468, 17'd6419, 17'd6372, 17'd6327, 17'd6284,
        17'd6243, 17'd6165, 17'd6093, 17'd6027, 17'd5966, 17'd5909, 17'd5856, 17'd5807,
        17'd5762, 17'd5719, 17'd5679, 17'd5642, 17'd5607, 17'd5574, 17'd5543, 17'd5514,
        17'd5487, 17'd5461, 17'd5436, 17'd5413, 17'd5391, 17'd5371, 17'd5351, 17'd5333,
        17'd5315, 17'd5298, 17'd5282, 17'd5267, 17'd5252, 17'd5238, 17'd5225, 17'd5212,
        17'd5200, 17'd5177, 17'd5155, 17'd5136, 17'd5118, 17'd5101, 17'd5085, 17'd5070,
        17'd5056, 17'd5044, 17'd5032, 17'd5020, 17'd5009, 17'd4999, 17'd4990, 17'd4981,
        17'd4972, 17'd4964, 17'd4956, 17'd4949, 17'd4942, 17'd4935, 17'd4928, 17'd4922,
        17'd4916, 17'd4910, 17'd4905, 17'd4900, 17'd4894, 17'd4890, 17'd4885, 17'd4880,
        17'd4876, 17'd4868, 17'd4860, 17'd4852, 17'd4846, 17'd4839, 17'd4833, 17'd4827,
        17'd4822, 17'd4817, 17'd4812, 17'd4807, 17'd4803, 17'd4799, 17'd4795, 17'd4791,
        17'd4787, 17'd4784, 17'd4780, 17'd4777, 17'd4774, 17'd4771, 17'd4768, 17'd4765,
        17'd4763, 17'd4760, 17'd4758, 17'd4755, 17'd4753, 17'd4751, 17'd4749, 17'd4747,
        17'd4745, 17'd4741, 17'd4738, 17'd4734, 17'd4731, 17'd4728, 17'd4725, 17'd4723,
        17'd4720, 17'd4718, 17'd4716, 17'd4713, 17'd4711, 17'd4709, 17'd4708, 17'd4706,
        17'd4704, 17'd4702, 17'd4701, 17'd4699, 17'd4698, 17'd4696, 17'd4695, 17'd4694,
        17'd4693, 17'd4691, 17'd4690, 17'd4689, 17'd4688, 17'd4687, 17'd4686, 17'd4685,
        17'd4684
    };

    function automatic logic [16:0] normalization_gain(
        input logic [15:0] drive_value
    );
        logic [2:0] octave;
        logic [23:0] position;
        logic [7:0] index;
        logic [10:0] fraction;
        logic signed [17:0] gain0;
        logic signed [17:0] gain1;
        logic signed [17:0] difference;
        logic signed [29:0] interpolation_product;
        logic signed [29:0] interpolated_gain;

        if (drive_value <= 16'd256) begin
            normalization_gain = 17'd65536;
        end else begin
            casez (drive_value[15:8])
                8'b1???????: octave = 3'd7;
                8'b01??????: octave = 3'd6;
                8'b001?????: octave = 3'd5;
                8'b0001????: octave = 3'd4;
                8'b00001???: octave = 3'd3;
                8'b000001??: octave = 3'd2;
                8'b0000001?: octave = 3'd1;
                default:     octave = 3'd0;
            endcase

            position = {drive_value, 8'b0} >> octave;
            index = {octave, position[15:11]};
            fraction = position[10:0];
            gain0 = $signed({1'b0, NORMALIZATION_GAIN[index]});
            gain1 = $signed({1'b0,
                NORMALIZATION_GAIN[{1'b0, index} + 9'd1]});
            difference = gain1 - gain0;
            interpolation_product = difference * $signed({1'b0, fraction});
            interpolated_gain = 30'(gain0) + (interpolation_product >>> 11);
            normalization_gain = 17'(interpolated_gain);
        end
    endfunction

    logic signed [17:0] asymmetry_gain;
    logic signed [34:0] effective_drive;
    logic signed [23:0] input_sample;
    logic gain_valid;
    logic signed [58:0] drive_product;
    logic signed [40:0] driven_sample;
    logic driven_valid;
    logic [16:0] normalization_gain_stage1;
    logic [16:0] normalization_gain_stage2;
    logic [15:0] level_stage1;
    logic [15:0] level_stage2;
    logic [15:0] level_stage3;
    logic signed [41:0] normalization_product;
    logic signed [23:0] normalized_sample;
    logic normalized_valid;

    // Gain is Q2.16. At asymmetry = 0, both halves use exactly 1.0.
    // At maximum, positive gain approaches 1.5 and negative gain approaches 0.5.
    always_comb begin
        if (sample_in[23]) begin
            asymmetry_gain = 18'sd65536
                - $signed({3'b000, asymmetry[15:1]});
        end else begin
            asymmetry_gain = 18'sd65536
                + $signed({3'b000, asymmetry[15:1]});
        end
    end

    // effective_drive has 24 fractional bits: 8 from drive, 16 from the gain.
    assign drive_product = input_sample * effective_drive;

    logic signed [23:0] tanh_lut [0:255];
    logic signed [40:0] lut_position;
    logic [7:0] lut_index;
    logic [7:0] interp_frac;
    logic signed [23:0] y0;
    logic signed [23:0] y1;
    logic signed [24:0] delta;
    logic signed [33:0] interp_product;
    logic signed [24:0] interpolated;
    logic signed [40:0] level_product;

    initial begin
        tanh_lut = `TANH_TABLE;
    end

    always_comb begin
        lut_position = '0;
        lut_index = '0;
        interp_frac = '0;
        y0 = '0;
        y1 = '0;
        delta = '0;
        interp_product = '0;
        interpolated = '0;

        if (driven_sample <= -(41'sd1 <<< 33)) begin
            interpolated = {tanh_lut[0][23], tanh_lut[0]};
        end else if (driven_sample >= (41'sd1 <<< 33)) begin
            interpolated = {tanh_lut[255][23], tanh_lut[255]};
        end else begin
            lut_position = driven_sample + (41'sd1 <<< 33);
            lut_index = 8'(lut_position >>> 26);
            interp_frac = lut_position[25:18];

            y0 = tanh_lut[lut_index];
            if (lut_index == 8'd255) begin
                y1 = tanh_lut[255];
            end else begin
                y1 = tanh_lut[lut_index + 1'b1];
            end

            delta = $signed({y1[23], y1}) - $signed({y0[23], y0});
            interp_product = delta * $signed({1'b0, interp_frac});
            interpolated = $signed({y0[23], y0})
                + 25'(interp_product >>> 8);
        end
    end

    assign normalization_product = $signed(interpolated[23:0])
        * $signed({1'b0, normalization_gain_stage2});
    assign level_product = normalized_sample * $signed({1'b0, level_stage3});

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            effective_drive <= '0;
            input_sample <= '0;
            gain_valid <= 1'b0;
            driven_sample <= '0;
            driven_valid <= 1'b0;
            normalization_gain_stage1 <= 17'd65536;
            normalization_gain_stage2 <= 17'd65536;
            level_stage1 <= '0;
            level_stage2 <= '0;
            level_stage3 <= '0;
            normalized_sample <= '0;
            normalized_valid <= 1'b0;
            sample_out <= '0;
            sample_out_valid <= 1'b0;
        end else begin
            // Stage 1 captures the sample and its asymmetric drive coefficient.
            if (sample_in_valid) begin
                input_sample <= sample_in;
                effective_drive <= $signed({1'b0, drive}) * asymmetry_gain;
                normalization_gain_stage1 <= normalization_gain(drive);
                level_stage1 <= level;
            end
            gain_valid <= sample_in_valid;

            // Stage 2 returns to the original Q31 scale used to address the LUT.
            // The largest supported input and gains fit in signed 41 bits.
            if (gain_valid) begin
                driven_sample <= 41'(drive_product >>> 16);
                normalization_gain_stage2 <= normalization_gain_stage1;
                level_stage2 <= level_stage1;
            end
            driven_valid <= gain_valid;

            // Stage 3 applies tanh and drive-dependent output compensation.
            if (driven_valid) begin
                normalized_sample <= 24'(normalization_product >>> 16);
                level_stage3 <= level_stage2;
            end
            normalized_valid <= driven_valid;

            // Stage 4 applies the user's independent Q0.16 level control.
            if (normalized_valid) begin
                sample_out <= 24'(level_product >>> 16);
            end
            sample_out_valid <= normalized_valid;
        end
    end

endmodule

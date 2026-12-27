// Continuous real-number (SV-RNM) fine-leaf AFE behavioral model implementing
// the three xrabi lower-waist sockets: PI, ADC/Slicer + SST driver, and DiffIO/LOS.
module serdes_afe_rnm #(
  parameter int  LANES       = 1,
  parameter int  PI_BITS     = 6,          // 64..128 phase steps per UI
  parameter int  ADC_BITS    = 8,          // 1, 2, 6, or 8 bits
  parameter int  SST_SEGS    = 16,         // Thermometer segments for TX SST driver
  parameter real VREF_LSB    = 0.015625,   // 1/64 normalized voltage per Vref LSB
  parameter real LOS_THRESH  = 0.08,
  parameter real FULL_SCALE  = 1.0
) (
  input  logic                          clk,
  input  logic                          rst_n,
  // TechPiIfc
  input  logic [LANES*PI_BITS-1:0]      pi_code,
  input  logic                          pi_en,
  output logic                          pi_locked,
  // TechFrontEndIfc
  input  logic [LANES*SST_SEGS-1:0]     tx_sst_therm,
  input  logic                          tx_elec_idle,
  input  logic [LANES*6-1:0]            vref_offset,
  output logic [LANES*ADC_BITS-1:0]     rx_sample,
  // TechDiffIoIfc
  input  logic                          tx_diff_en,
  input  logic                          term50_en,
  input  logic                          cm_en,
  output logic [LANES-1:0]              los_detect,
  // Continuous channel ports
  input  real                           ch_rx_v      [LANES],
  input  real                           ch_rx_v_prev [LANES],
  input  real                           ch_rx_v_next [LANES],
  input  real                           ch_ui_phase  [LANES],
  output real                           ch_tx_v      [LANES],
  output logic                          ch_tx_en     [LANES]
);
  localparam int PI_STEPS = 1 << PI_BITS;
  localparam int ADC_MAX  = (ADC_BITS > 1) ? ((1 << (ADC_BITS - 1)) - 1) : 1;
  localparam int ADC_MIN  = (ADC_BITS > 1) ? -(1 << (ADC_BITS - 1)) : 0;

  logic [3:0] lock_cnt;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      lock_cnt  <= 4'd0;
      pi_locked <= 1'b0;
    end else if (pi_en && cm_en) begin
      if (lock_cnt < 4'd8) begin
        lock_cnt <= lock_cnt + 4'd1;
      end else begin
        pi_locked <= 1'b1;
      end
    end else begin
      lock_cnt  <= 4'd0;
      pi_locked <= 1'b0;
    end
  end

  always_comb begin
    rx_sample  = '0;
    los_detect = '0;
    for (int l = 0; l < LANES; l++) begin
      int                 seg_cnt;
      logic [PI_BITS-1:0] pcode;
      logic signed [5:0]  voff;
      real                norm_tx;
      real                sample_pos;
      real                interp_a;
      real                interp_v;
      real                sliced_v;
      real                scaled_q;
      int                 q_int;
      real                env;

      // Segmented SST TX driver (maps thermometer count [0..SST_SEGS] to [-1.0, +1.0])
      seg_cnt = 0;
      for (int s = 0; s < SST_SEGS; s++) begin
        if (tx_sst_therm[l*SST_SEGS + s]) seg_cnt = seg_cnt + 1;
      end
      norm_tx = (2.0 * real'(seg_cnt) / real'(SST_SEGS)) - 1.0;
      ch_tx_en[l] = tx_diff_en && !tx_elec_idle && term50_en;
      ch_tx_v[l]  = ch_tx_en[l] ? (norm_tx * FULL_SCALE) : 0.0;

      // PI phase interpolator: maps pi_code + channel fractional drift to waveform sample
      pcode = pi_code[l*PI_BITS +: PI_BITS];
      sample_pos = (real'(pcode) / real'(PI_STEPS)) - 0.5 + ch_ui_phase[l];
      if (sample_pos < 0.0) begin
        interp_a = -sample_pos;
        if (interp_a > 1.0) interp_a = 1.0;
        interp_v = (1.0 - interp_a) * ch_rx_v[l] + interp_a * ch_rx_v_prev[l];
      end else begin
        interp_a = sample_pos;
        if (interp_a > 1.0) interp_a = 1.0;
        interp_v = (1.0 - interp_a) * ch_rx_v[l] + interp_a * ch_rx_v_next[l];
      end

      // Vref offset subtraction + ADC/Slicer quantization
      voff = signed'(vref_offset[l*6 +: 6]);
      sliced_v = interp_v - (real'(voff) * VREF_LSB);
      if (ADC_BITS == 1) begin
        q_int = (sliced_v >= 0.0) ? 1 : 0;
      end else begin
        scaled_q = (sliced_v / FULL_SCALE) * real'(ADC_MAX);
        q_int = $rtoi(scaled_q);
        if (q_int > ADC_MAX) q_int = ADC_MAX;
        if (q_int < ADC_MIN) q_int = ADC_MIN;
      end
      rx_sample[l*ADC_BITS +: ADC_BITS] = q_int[ADC_BITS-1:0];

      // LOS envelope detector
      env = (ch_rx_v[l] >= 0.0) ? ch_rx_v[l] : -ch_rx_v[l];
      los_detect[l] = (env < LOS_THRESH) ? 1'b1 : 1'b0;
    end
  end
endmodule

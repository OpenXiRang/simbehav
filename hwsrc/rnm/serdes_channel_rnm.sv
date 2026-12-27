// Continuous real-number (SV-RNM) lossy high-speed SerDes physical channel model.
// Models multi-tap FIR ISI (0/-6/-12/-20 dB), Gaussian RJ, sinusoidal DJ,
// continuous fractional-UI clock drift (+/-500 ppm), and NEXT/FEXT crosstalk.
module serdes_channel_rnm #(
  parameter int  LANES        = 1,
  parameter int  LOSS_PROFILE = 0,          // 0=0dB, 1=-6dB, 2=-12dB, 3=-20dB
  parameter int  NUM_TAPS     = 6,
  parameter real RJ_RMS_UI    = 0.0,
  parameter real DJ_PP_UI     = 0.0,
  parameter real DJ_FREQ_DIV  = 64.0,
  parameter real PPM_OFFSET   = 0.0,        // +/-500.0 ppm continuous drift
  parameter real XTALK_GAIN   = 0.0,
  parameter int  SEED         = 32'h5EED_0001
) (
  input  logic clk,
  input  logic rst_n,
  input  real  tx_v      [LANES],
  input  logic tx_en     [LANES],
  output real  rx_v      [LANES],
  output real  rx_v_prev [LANES],
  output real  rx_v_next [LANES],
  output real  ui_phase  [LANES],           // Fractional UI drift in [0.0, 1.0)
  output logic ui_slip   [LANES]            // Pulse when drift wraps by +/-1 UI
);
  localparam real PI = 3.14159265358979323846;

  // Deterministic FIR ISI impulse responses matching golden_serdes.py exactly.
  function automatic real get_tap(input int idx, input int profile);
    begin
      case (profile)
        0: get_tap = (idx == 0) ? 1.0 : 0.0;
        1: begin
          case (idx)
            0: get_tap = 0.72;
            1: get_tap = 0.21;
            2: get_tap = 0.05;
            3: get_tap = 0.02;
            default: get_tap = 0.0;
          endcase
        end
        2: begin
          case (idx)
            0: get_tap = 0.50;
            1: get_tap = 0.30;
            2: get_tap = 0.12;
            3: get_tap = 0.05;
            4: get_tap = 0.02;
            5: get_tap = 0.01;
            default: get_tap = 0.0;
          endcase
        end
        3: begin
          case (idx)
            0: get_tap = 0.34;
            1: get_tap = 0.30;
            2: get_tap = 0.18;
            3: get_tap = 0.10;
            4: get_tap = 0.05;
            5: get_tap = 0.03;
            default: get_tap = 0.0;
          endcase
        end
        default: get_tap = (idx == 0) ? 1.0 : 0.0;
      endcase
    end
  endfunction

  // Portable deterministic xorshift32 PRNG returning uniform real in (0, 1).
  function automatic logic [31:0] xs32(input logic [31:0] s);
    logic [31:0] x;
    begin
      x = (s == 32'd0) ? 32'h6D2B_79F5 : s;
      x = x ^ (x << 13);
      x = x ^ (x >> 17);
      x = x ^ (x << 5);
      xs32 = x;
    end
  endfunction

  real         hist      [LANES][NUM_TAPS];
  real         cur_isi   [LANES];
  real         prev_isi  [LANES];
  real         next_isi  [LANES];
  real         phase_acc [LANES];
  logic [31:0] rng_state [LANES];
  longint      ui_cnt;

  always_comb begin
    for (int l = 0; l < LANES; l++) begin
      real sum_cur;
      real xtalk;
      sum_cur = 0.0;
      if (tx_en[l]) begin
        sum_cur = sum_cur + get_tap(0, LOSS_PROFILE) * tx_v[l];
      end
      for (int t = 1; t < NUM_TAPS; t++) begin
        sum_cur = sum_cur + get_tap(t, LOSS_PROFILE) * hist[l][t-1];
      end
      xtalk = 0.0;
      if (LANES > 1 && XTALK_GAIN != 0.0) begin
        if (l > 0) xtalk = xtalk + XTALK_GAIN * tx_v[l-1];
        if (l + 1 < LANES) xtalk = xtalk + XTALK_GAIN * tx_v[l+1];
      end
      next_isi[l] = sum_cur + xtalk;
      rx_v[l]      = cur_isi[l];
      rx_v_prev[l] = prev_isi[l];
      rx_v_next[l] = next_isi[l];
      ui_phase[l]  = phase_acc[l];
    end
  end

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      ui_cnt <= 64'd0;
      for (int l = 0; l < LANES; l++) begin
        for (int t = 0; t < NUM_TAPS; t++) begin
          hist[l][t] <= 0.0;
        end
        cur_isi[l]   <= 0.0;
        prev_isi[l]  <= 0.0;
        phase_acc[l] <= 0.0;
        ui_slip[l]   <= 1'b0;
        rng_state[l] <= SEED ^ (32'h9E37_79B9 * (l + 1));
      end
    end else begin
      ui_cnt <= ui_cnt + 64'd1;
      for (int l = 0; l < LANES; l++) begin
        real r_u1, r_u2, rj, dj, p_next, jitter;
        logic [31:0] s1, s2;

        // Shift tap delay line
        for (int t = NUM_TAPS - 1; t > 0; t--) begin
          hist[l][t] <= hist[l][t-1];
        end
        hist[l][0] <= tx_en[l] ? tx_v[l] : 0.0;

        prev_isi[l] <= cur_isi[l];
        cur_isi[l]  <= next_isi[l];

        // Box-Muller Gaussian RJ + sinusoidal DJ
        s1 = xs32(rng_state[l]);
        s2 = xs32(s1);
        rng_state[l] <= s2;
        r_u1 = (real'(s1) + 1.0) / 4294967297.0;
        r_u2 = (real'(s2) + 1.0) / 4294967297.0;
        rj = (RJ_RMS_UI != 0.0)
          ? RJ_RMS_UI * $sqrt(-2.0 * $ln(r_u1)) * $cos(2.0 * PI * r_u2)
          : 0.0;
        dj = (DJ_PP_UI != 0.0 && DJ_FREQ_DIV > 0.0)
          ? 0.5 * DJ_PP_UI * $sin(2.0 * PI * real'(ui_cnt) / DJ_FREQ_DIV)
          : 0.0;
        jitter = rj + dj;

        // Continuous ppm phase accumulation
        p_next = phase_acc[l] + (PPM_OFFSET * 1.0e-6) + jitter;
        if (p_next >= 1.0) begin
          phase_acc[l] <= p_next - 1.0;
          ui_slip[l]   <= 1'b1;
        end else if (p_next < 0.0) begin
          phase_acc[l] <= p_next + 1.0;
          ui_slip[l]   <= 1'b1;
        end else begin
          phase_acc[l] <= p_next;
          ui_slip[l]   <= 1'b0;
        end
      end
    end
  end
endmodule

// =============================================================================
// BioRLE-2 - Adaptive Rice Encoder (serial, one code bit per clock)
// File   : biorle2_rice_enc.v
// Target : SkyWater 130nm via Tiny Tapeout (sky130_fd_sc_hd), 25 MHz
// Reset  : synchronous, active low
//
// Bit-exact reference: biorle2/tb/biorle2_model.py. Per coded sample:
//   u = zigzag(x - prev)                       (17 bits)
//   remainder : k low bits of u, LSB first     (state REM, shifts u right)
//   quotient  : q = u >> k (what remains in u) in unary, q ones then a zero;
//               escape if q >= 16: 16 ones, a zero, then q as 17 raw bits
//   update    : A += u, N += 1, halve both when N reaches 16 (done on accept)
//   next k    : smallest k <= 15 with (N << k) >= A (serial search, KSEARCH)
// Every 512 coded samples, or on flush, the block is closed: an align token
// asks the packer to pad to a byte boundary and the coder state resets.
// Bypass samples close the open block, then go out as 16 raw bits.
//
// Handshake: bit_valid/bit_data/bit_align are combinational from the state;
// a token is consumed when bit_valid && bit_ready.
//
// Accumulator width: A < 2^21 for any input (max reachable value is
// 16 * 131070 = 2,097,120), so the 21-bit register is exact.
// =============================================================================

`timescale 1ns/1ps

module biorle2_rice_enc (
    input  wire        clk,
    input  wire        rst_n,
    input  wire [15:0] sample_data,   // signed sample from the SPI receiver
    input  wire        sample_valid,  // 1-cycle pulse
    input  wire        bypass,        // synchronized level
    input  wire        flush,         // synchronized 1-cycle pulse
    output wire        bit_valid,
    output wire        bit_data,
    output wire        bit_align,     // token is "pad to byte boundary"
    input  wire        bit_ready,
    output reg         sample_drop,   // sticky: a sample arrived while busy
    output reg         block_toggle,  // toggles at every block boundary
    output wire        escape,        // high while an escape code is emitted
    output wire [3:0]  k_value        // current Rice parameter (telemetry)
);

    localparam [2:0] S_IDLE    = 3'd0,
                     S_REM     = 3'd1,
                     S_UNARY   = 3'd2,
                     S_RAW     = 3'd3,
                     S_KSEARCH = 3'd4,
                     S_ALIGN   = 3'd5;

    reg  [2:0]  state;
    reg  [15:0] prev;          // previous sample of the current block
    reg  [16:0] u;             // residual, shifted out LSB first
    reg  [20:0] acc_a;         // A: running sum of u
    reg  [3:0]  n_cnt;         // N: 1..15
    reg  [18:0] nk;            // N << k during the k search
    reg  [3:0]  kreg;          // k for the next sample
    reg  [4:0]  cnt;           // remainder / unary / raw bit counter
    reg         esc;           // current sample uses the escape code
    reg         byp;           // current sample is a bypass sample
    reg         last;          // current sample is the 512th of its block
    reg         flush_pend;    // flush requested while busy
    reg  [8:0]  blk_cnt;       // coded samples in the open block (mod 512)

    // Residual and zigzag map (combinational, used on accept only)
    wire [16:0] e      = {sample_data[15], sample_data} - {prev[15], prev};
    wire [16:0] zz     = {e[15:0], 1'b0} ^ {17{e[16]}};
    wire [21:0] a_sum  = {1'b0, acc_a} + {5'd0, zz};
    wire        n_wrap = (n_cnt == 4'd15);
    wire [3:0]  n_next = n_wrap ? 4'd8 : n_cnt + 4'd1;

    // Token outputs
    assign bit_valid = ((state == S_REM) && (cnt != 5'd0)) ||
                       (state == S_UNARY) || (state == S_RAW) ||
                       (state == S_ALIGN);
    assign bit_data  = (state == S_UNARY) ? (cnt != 5'd0) : u[0];
    assign bit_align = (state == S_ALIGN);
    wire   fire      = bit_valid && bit_ready;

    assign escape  = esc && ((state == S_UNARY) || (state == S_RAW));
    assign k_value = kreg;

    wire search_more = ({2'b00, nk} < acc_a) && (kreg != 4'd15);
    wire end_block   = last || flush_pend || flush;

    always @(posedge clk) begin
        if (!rst_n) begin
            state        <= S_IDLE;
            prev         <= 16'd0;
            u            <= 17'd0;
            acc_a        <= 21'd4;
            n_cnt        <= 4'd1;
            nk           <= 19'd0;
            kreg         <= 4'd2;
            cnt          <= 5'd0;
            esc          <= 1'b0;
            byp          <= 1'b0;
            last         <= 1'b0;
            flush_pend   <= 1'b0;
            blk_cnt      <= 9'd0;
            sample_drop  <= 1'b0;
            block_toggle <= 1'b0;
        end else begin
            if (state != S_IDLE) begin
                if (flush)        flush_pend  <= 1'b1;
                if (sample_valid) sample_drop <= 1'b1;
            end

            case (state)
            S_IDLE: begin
                if (sample_valid) begin
                    if (flush) flush_pend <= 1'b1;
                    if (bypass) begin
                        u     <= {1'b0, sample_data};
                        cnt   <= 5'd16;
                        byp   <= 1'b1;
                        esc   <= 1'b0;
                        state <= (blk_cnt != 9'd0) ? S_ALIGN : S_RAW;
                    end else begin
                        u       <= zz;
                        prev    <= sample_data;
                        acc_a   <= n_wrap ? a_sum[21:1] : a_sum[20:0];
                        n_cnt   <= n_next;
                        nk      <= {15'd0, n_next};
                        cnt     <= {1'b0, kreg};
                        kreg    <= 4'd0;
                        last    <= (blk_cnt == 9'd511);
                        blk_cnt <= blk_cnt + 9'd1;
                        state   <= S_REM;
                    end
                end else if (flush || flush_pend) begin
                    flush_pend <= 1'b0;
                    if (blk_cnt != 9'd0) state <= S_ALIGN;
                end
            end

            S_REM: begin
                if (cnt != 5'd0) begin
                    if (fire) begin
                        u   <= {1'b0, u[16:1]};
                        cnt <= cnt - 5'd1;
                    end
                end else begin
                    esc   <= |u[16:4];
                    cnt   <= (|u[16:4]) ? 5'd16 : {1'b0, u[3:0]};
                    state <= S_UNARY;
                end
            end

            S_UNARY: begin
                if (fire) begin
                    if (cnt != 5'd0) begin
                        cnt <= cnt - 5'd1;
                    end else if (esc) begin
                        cnt   <= 5'd17;
                        state <= S_RAW;
                    end else begin
                        state <= end_block ? S_ALIGN : S_KSEARCH;
                    end
                end
            end

            S_RAW: begin
                if (fire) begin
                    u   <= {1'b0, u[16:1]};
                    cnt <= cnt - 5'd1;
                    if (cnt == 5'd1) begin
                        if (byp) begin
                            byp   <= 1'b0;
                            state <= S_IDLE;
                        end else begin
                            state <= end_block ? S_ALIGN : S_KSEARCH;
                        end
                    end
                end
            end

            S_KSEARCH: begin
                if (search_more) begin
                    nk   <= {nk[17:0], 1'b0};
                    kreg <= kreg + 4'd1;
                end else begin
                    state <= S_IDLE;
                end
            end

            S_ALIGN: begin
                if (fire) begin
                    prev         <= 16'd0;
                    acc_a        <= 21'd4;
                    n_cnt        <= 4'd1;
                    kreg         <= 4'd2;
                    blk_cnt      <= 9'd0;
                    last         <= 1'b0;
                    flush_pend   <= 1'b0;
                    block_toggle <= ~block_toggle;
                    state        <= byp ? S_RAW : S_IDLE;
                end
            end

            default: state <= S_IDLE;
            endcase
        end
    end

`ifdef FORMAL
    // =========================================================================
    // Formal properties (SymbiYosys, unbounded proof). Inputs are free.
    //  P1 accumulator bound A <= 131070 * N: the 21-bit adder never overflows.
    //  P2 k is exactly choose_k(A, N) whenever a sample can be accepted
    //     (smallest k <= 15 with (N << k) >= A), so the decoder stays in step.
    //  P3 an escape's raw field always holds all of q (u < 2^cnt in RAW).
    //  P4 bit counters stay in range for every state.
    //  P5 a new block always starts from the reset coder state.
    // =========================================================================
    reg f_past_valid = 1'b0;
    always @(posedge clk) f_past_valid <= 1'b1;
    always @(*) if (!f_past_valid) assume(!rst_n);

    wire [18:0] f_n19   = {15'd0, n_cnt};
    wire [18:0] f_nk    = f_n19 << kreg;
    wire [18:0] f_nk_m1 = f_n19 << (kreg - 4'd1);
    wire        f_code  = (state == S_REM) || (state == S_UNARY) ||
                          ((state == S_RAW) && !byp);

    always @(*) begin
        if (f_past_valid && rst_n) begin
            assert(state <= S_ALIGN);
            assert(n_cnt >= 4'd1 && n_cnt <= 4'd15);
            assert({1'b0, acc_a} <= 22'd131070 * {18'd0, n_cnt});        // P1
            if (state == S_IDLE || (state == S_RAW && byp)) begin          // P2
                assert(kreg == 4'd15 || {2'b00, f_nk} >= acc_a);
                assert(kreg == 4'd0  || {2'b00, f_nk_m1} < acc_a);
            end
            if (state == S_KSEARCH) begin
                assert(nk == f_nk);
                assert(kreg == 4'd0 || {2'b00, f_nk_m1} < acc_a);
            end
            if (f_code) begin
                assert(kreg == 4'd0);
                assert(nk == f_n19);
            end
            if (state == S_REM)   assert(cnt <= 5'd15);                    // P4
            if (state == S_UNARY) assert(cnt <= 5'd16);
            if (state == S_UNARY && !esc) assert(cnt <= 5'd15);
            if (state == S_RAW) begin
                assert(cnt >= 5'd1 && cnt <= 5'd17);
                if (byp) assert(cnt <= 5'd16);
                assert((u >> cnt) == 17'd0);                               // P3
            end
            if (state == S_UNARY && esc)  assert(|u[16:4]);
            if (state == S_UNARY && !esc) assert(u[16:4] == 13'd0 && cnt[3:0] <= u[3:0]);
            if (f_code || state == S_KSEARCH) assert(blk_cnt != 9'd0 || last);
            if (byp) assert(state == S_RAW || state == S_ALIGN);
            if (byp && state == S_ALIGN) assert(cnt == 5'd16 && !u[16]);
            if (byp) assert(!last);
            if (state == S_IDLE || state == S_KSEARCH) assert(!last);
            if (last) assert(blk_cnt == 9'd0);
            if ((state == S_IDLE || (state == S_RAW && byp)) && blk_cnt == 9'd0) begin
                assert(prev == 16'd0 && acc_a == 21'd4);                   // P5
                assert(n_cnt == 4'd1 && kreg == 4'd2);
            end
        end
    end

    always @(posedge clk) begin
        if (f_past_valid && rst_n) begin
            cover(escape);
            cover(state == S_ALIGN && fire && !byp);
            cover(state == S_KSEARCH && kreg == 4'd6);
        end
    end
`endif

endmodule

// =============================================================================
// BioRLE-2 - Bit Packer (code bits -> bytes for the UART)
// File   : biorle2_pack.v
// Target : SkyWater 130nm via Tiny Tapeout (sky130_fd_sc_hd), 25 MHz
//
// Packs code bits LSB-first into bytes. An align token pushes a partial byte
// padded with zeros (nothing is pushed when the packer is already aligned).
// A token that completes a byte is accepted only when the UART can take the
// byte in the same cycle (uart_ready), so no byte is ever dropped; the
// encoder simply stalls.
// =============================================================================

`timescale 1ns/1ps

module biorle2_pack (
    input  wire       clk,
    input  wire       rst_n,
    input  wire       in_valid,
    input  wire       in_bit,
    input  wire       in_align,
    output wire       in_ready,
    input  wire       uart_ready,   // UART idle with an empty buffer
    output wire       out_valid,    // 1-cycle byte strobe to the UART
    output wire [7:0] out_byte
);

    reg [6:0] acc;     // bits 0..6 of the byte being assembled
    reg [2:0] nbits;   // number of bits already in acc

    wire pushes = in_align ? (nbits != 3'd0) : (nbits == 3'd7);
    assign in_ready  = !pushes || uart_ready;
    wire   fire      = in_valid && in_ready;
    assign out_valid = fire && pushes;
    assign out_byte  = in_align ? {1'b0, acc} : {in_bit, acc};

    always @(posedge clk) begin
        if (!rst_n) begin
            acc   <= 7'd0;
            nbits <= 3'd0;
        end else if (fire) begin
            if (in_align || nbits == 3'd7) begin
                acc   <= 7'd0;
                nbits <= 3'd0;
            end else begin
                acc[nbits] <= in_bit;
                nbits      <= nbits + 3'd1;
            end
        end
    end

`ifdef FORMAL
    // Formal properties: no byte is offered unless the UART can take it, the
    // padding above the filled bits is always zero, and every 8th bit or a
    // non-empty align produces exactly one byte.
    reg f_past_valid = 1'b0;
    always @(posedge clk) f_past_valid <= 1'b1;
    always @(*) if (!f_past_valid) assume(!rst_n);

    always @(*) begin
        if (f_past_valid && rst_n) begin
            assert(!out_valid || uart_ready);
            assert((acc >> nbits) == 7'd0);
            if (fire && !in_align) assert(out_valid == (nbits == 3'd7));
            if (fire && in_align)  assert(out_valid == (nbits != 3'd0));
            if (out_valid && in_align) assert(out_byte[7] == 1'b0);
        end
    end
    always @(posedge clk) begin
        if (f_past_valid && $past(rst_n) && rst_n && $past(fire)) begin
            if ($past(in_align) || $past(nbits) == 3'd7) assert(nbits == 3'd0);
            else assert(nbits == $past(nbits) + 3'd1 && acc[$past(nbits)] == $past(in_bit));
        end
        cover(f_past_valid && rst_n && out_valid && in_align && nbits == 3'd5);
    end
`endif

endmodule

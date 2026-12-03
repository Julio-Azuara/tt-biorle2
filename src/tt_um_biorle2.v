// =============================================================================
// BioRLE-2 - Tiny Tapeout top level (lossless ECG compressor, adaptive Rice)
// File   : tt_um_biorle2.v
// Target : SkyWater 130nm via Tiny Tapeout (sky130_fd_sc_hd), 25 MHz
//
// Pipeline: biorle2_spi_rx -> biorle2_rice_enc -> biorle2_pack -> biorle1_out
// (biorle1_out is the verified v1.1 UART, reused unchanged).
//
// Pin map (same inputs as BioRLE-1 v1.1):
//   ui[0] spi_mosi   ui[1] spi_sck   ui[2] spi_cs_n   (async, 2-FF synced)
//   ui[3] bypass     ui[4] flush (rising edge)        ui[6] channel_sel
//   uo[0] uart_tx    uo[1] drdy      uo[2] frame_active   uo[3] spi_error
//   uo[4] escape (high while an escape code is emitted)
//   uo[5] block_toggle (toggles at every block boundary)
//   uo[7:6] k class: 0 = k 0-1, 1 = k 2-3, 2 = k 4-5, 3 = k >= 6
//   uio[0] uart_overrun (sticky)  uio[1] sample_drop (sticky)  uio[7:2] unused
// =============================================================================

`timescale 1ns/1ps

module tt_um_biorle2 (
    input  wire [7:0] ui_in,
    output wire [7:0] uo_out,
    input  wire [7:0] uio_in,
    output wire [7:0] uio_out,
    output wire [7:0] uio_oe,
    input  wire       ena,
    input  wire       clk,
    input  wire       rst_n
);

    // Control pins: 2-FF synchronizers, flush edge detection (as in v1.1)
    reg [2:0] ctl_meta, ctl_sync;
    reg       flush_prev;
    always @(posedge clk) begin
        if (!rst_n) begin
            ctl_meta   <= 3'b000;
            ctl_sync   <= 3'b000;
            flush_prev <= 1'b0;
        end else begin
            ctl_meta   <= {ui_in[6], ui_in[4], ui_in[3]};
            ctl_sync   <= ctl_meta;
            flush_prev <= ctl_sync[1];
        end
    end
    wire bypass      = ctl_sync[0];
    wire flush       = ctl_sync[1] & ~flush_prev;
    wire channel_sel = ctl_sync[2];

    wire [15:0] sample_data;
    wire        sample_valid, frame_active, spi_error;

    biorle2_spi_rx u_spi (
        .clk(clk), .rst_n(rst_n),
        .spi_mosi(ui_in[0]), .spi_sck(ui_in[1]), .spi_cs_n(ui_in[2]),
        .channel_sel(channel_sel),
        .sample_data(sample_data), .sample_valid(sample_valid),
        .frame_active(frame_active), .spi_error(spi_error)
    );

    wire       bit_valid, bit_data, bit_align, bit_ready;
    wire       sample_drop, block_toggle, escape;
    wire [3:0] k_value;

    biorle2_rice_enc u_enc (
        .clk(clk), .rst_n(rst_n),
        .sample_data(sample_data), .sample_valid(sample_valid),
        .bypass(bypass), .flush(flush),
        .bit_valid(bit_valid), .bit_data(bit_data), .bit_align(bit_align),
        .bit_ready(bit_ready),
        .sample_drop(sample_drop), .block_toggle(block_toggle),
        .escape(escape), .k_value(k_value)
    );

    wire       byte_valid, uart_tx, drdy, uart_overrun;
    wire [7:0] byte_data;

    // drdy low means the UART is idle with an empty buffer, so a byte offered
    // now is loaded straight into the serializer (fast path, never dropped).
    biorle2_pack u_pack (
        .clk(clk), .rst_n(rst_n),
        .in_valid(bit_valid), .in_bit(bit_data), .in_align(bit_align),
        .in_ready(bit_ready), .uart_ready(~drdy),
        .out_valid(byte_valid), .out_byte(byte_data)
    );

    biorle1_out u_uart (
        .clk(clk), .rst_n(rst_n),
        .rle_byte(byte_data), .rle_valid(byte_valid),
        .uart_tx(uart_tx), .drdy(drdy), .overrun(uart_overrun)
    );

    wire [1:0] k_class = k_value[3] ? 2'd3 : k_value[2:1];

    assign uo_out  = {k_class, block_toggle, escape, spi_error, frame_active, drdy, uart_tx};
    assign uio_out = {6'b000000, sample_drop, uart_overrun};
    assign uio_oe  = 8'b0000_0011;

    wire _unused_ok = &{1'b0, ui_in[7], ui_in[5], uio_in, ena};

    // Metal4 artwork (no connections, see art_logos.v)
    (* keep *) baja_logo logo_baja ();
    (* keep *) cnyn_logo logo_cnyn ();

endmodule

// =============================================================================
// BioRLE-2 - SPI Receiver with windowed 16-bit capture
// File   : biorle2_spi_rx.v
// Target : SkyWater 130nm via Tiny Tapeout (sky130_fd_sc_hd), 25 MHz
// Reset  : synchronous, active low
//
// Same protocol, synchronizers and frame checks as biorle1_spi_rx v1.1
// (including the BUG-06 fix), but instead of shifting all 72 frame bits it
// captures only the 16 bits of interest:
//   channel_sel = 0 : frame bits 24..39 = CH1[23:8]
//   channel_sel = 1 : frame bits 48..63 = CH2[23:8]
// The 16-bit capture register is the sample output. It is stable from the
// end of the window until the next frame's window starts (>= 24 SCK periods
// after the next CS_N falling edge); the encoder latches it on sample_valid.
// =============================================================================

`timescale 1ns/1ps

module biorle2_spi_rx (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        spi_mosi,      // async, synchronized here
    input  wire        spi_sck,       // async, synchronized here
    input  wire        spi_cs_n,      // async, synchronized here
    input  wire        channel_sel,   // synchronized level
    output reg  [15:0] sample_data,
    output reg         sample_valid,  // 1-cycle pulse on the 72nd bit
    output reg         frame_active,
    output reg         spi_error      // malformed frame (short or long)
);

    reg mosi_meta, mosi_sync;
    reg sck_meta,  sck_sync;
    reg cs_n_meta, cs_n_sync;
    reg sck_prev,  cs_n_prev;
    reg [6:0] bit_count;              // bits received, saturates at 72
    reg       extra_bits;             // SCK edges after the 72nd bit

    wire negedge_sck  =  sck_prev  & ~sck_sync;
    wire posedge_cs_n = ~cs_n_prev &  cs_n_sync;
    wire negedge_cs_n =  cs_n_prev & ~cs_n_sync;
    wire frame_error  = posedge_cs_n & ((bit_count != 7'd72) | extra_bits) & frame_active;

    // Capture window for the selected channel (bit_count = index of this bit)
    wire in_window = channel_sel ? (bit_count >= 7'd48 && bit_count <= 7'd63)
                                 : (bit_count >= 7'd24 && bit_count <= 7'd39);

    always @(posedge clk) begin
        if (!rst_n) begin
            mosi_meta    <= 1'b0;  mosi_sync <= 1'b0;
            sck_meta     <= 1'b0;  sck_sync  <= 1'b0;
            cs_n_meta    <= 1'b1;  cs_n_sync <= 1'b1;
            sck_prev     <= 1'b0;  cs_n_prev <= 1'b1;
            bit_count    <= 7'd0;
            extra_bits   <= 1'b0;
            sample_data  <= 16'd0;
            sample_valid <= 1'b0;
            frame_active <= 1'b0;
            spi_error    <= 1'b0;
        end else begin
            sample_valid <= 1'b0;

            mosi_meta <= spi_mosi;  mosi_sync <= mosi_meta;
            sck_meta  <= spi_sck;   sck_sync  <= sck_meta;
            cs_n_meta <= spi_cs_n;  cs_n_sync <= cs_n_meta;
            sck_prev  <= sck_sync;
            cs_n_prev <= cs_n_sync;

            if (negedge_cs_n) begin
                frame_active <= 1'b1;
                bit_count    <= 7'd0;
                extra_bits   <= 1'b0;
                spi_error    <= 1'b0;
            end

            if (posedge_cs_n) begin
                frame_active <= 1'b0;
                if (frame_error) spi_error <= 1'b1;
            end

            if (negedge_sck && !cs_n_sync && (bit_count == 7'd72)) begin
                extra_bits <= 1'b1;
            end else if (negedge_sck && !cs_n_sync) begin
                if (in_window)
                    sample_data <= {sample_data[14:0], mosi_sync};
                if (bit_count == 7'd71) begin
                    bit_count    <= 7'd72;
                    sample_valid <= 1'b1;
                end else begin
                    bit_count <= bit_count + 7'd1;
                end
            end
        end
    end

endmodule

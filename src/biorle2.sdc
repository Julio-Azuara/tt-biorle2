# BioRLE-2 timing constraints (same clocking as BioRLE-1 v1.1)
# 25 MHz system clock; SPI and control pins are asynchronous and pass through
# 2-FF synchronizers, so they are false paths.
create_clock -name clk -period 40.0 -waveform {0 20} [get_ports clk]
set_false_path -from [get_ports {ui_in[0]}]   ;# spi_mosi
set_false_path -from [get_ports {ui_in[1]}]   ;# spi_sck
set_false_path -from [get_ports {ui_in[2]}]   ;# spi_cs_n
set_false_path -from [get_ports {ui_in[3]}]   ;# bypass
set_false_path -from [get_ports {ui_in[4]}]   ;# flush
set_false_path -from [get_ports {ui_in[6]}]   ;# channel_sel

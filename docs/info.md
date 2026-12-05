## How it works

BioRLE-2 is a lossless ECG compressor. It receives 72-bit frames (24-bit status
plus two 24-bit channels) from a TI ADS1292R analog front end over SPI (mode 1),
keeps 16 bits of the selected channel, and codes each sample-to-sample difference with an
adaptive Rice code. The packed bit stream leaves on a UART at 921,600 bps
(8N1, 25 MHz clock). On MIT-BIH Arrhythmia Database records the compression
ratio is 3.5x to 4.9x, depending on the front-end gain.

Stream format (bits are packed LSB first):

- Each difference is mapped to an unsigned value u and coded with parameter k:
  the k low bits of u, then the quotient q = u >> k in unary (q ones and a
  zero). If q >= 16, the coder sends 16 ones, a zero and q as 17 raw bits.
- k adapts per sample: it is the smallest k <= 15 with (N << k) >= A, where A
  accumulates |u| and N counts samples; both halve when N reaches 16.
- Every 512 samples, or on a `flush` pulse, the block ends, the stream is
  padded to a byte boundary and the coder state resets.
- With `bypass` high, each sample is sent as 16 raw bits instead.

A host decoder only needs the byte stream plus the times of `flush` and
`bypass` changes; a C99 reference decoder of under 1 kB of Cortex-M4 code
reconstructs every sample exactly.

The chip also carries metal4 artwork: "BAJA SEMICONDUCTORS" and the CNyN emblem.

## How to test

1. Connect an ADS1292R (or a microcontroller emulating it) to `ui[0]` MOSI,
   `ui[1]` SCK and `ui[2]` CS_N. Use SPI mode 1, at most 4 MHz, 72-bit frames.
2. Keep `bypass` (`ui[3]`), `flush` (`ui[4]`) and `channel_sel` (`ui[6]`, 0 = CH1)
   low, run the clock at 25 MHz and release reset.
3. Read the UART on `uo[0]` at 921,600 bps, 8N1. `uo[1]` pulses for each
   accepted sample and `uo[5]` toggles at every block boundary, which helps
   resynchronize after a lost byte.
4. Pulse `flush` to close the current block; drive `bypass` high to receive
   raw samples (useful for a first bring-up check).
5. `uio[0]` (UART overrun) and `uio[1]` (sample dropped) are sticky error flags
   that clear on reset; both must stay low at the 8 kSPS ECG sample rate.

## External hardware

TI ADS1292R ECG front end (or a microcontroller that emulates its SPI frames),
and a 3.3 V USB-UART adapter that supports 921,600 bps.

## Team

- Julio César Izquierdo Azuara - [Sascab Microsystems](https://sascabmicro.com/)
- Bernardo Fuentes Perez - [Sascab Microsystems](https://sascabmicro.com/)
- Harvi Alirio Castillo Cuero - Baja Semiconductors
- Alejandro López - Baja Semiconductors
- Marco Polo Colín García
- Lizbeth Anahi Serrano Aguilar
- Miguel Adán Jáurez Martínez
- Jaqueline Bonilla García
- Jossette Calderón Cruz
- Fermin Franco
- Bruno Ramos Solís
- Eliliano
- Jose Emiliano Pérez Márquez
- Luis Burgos

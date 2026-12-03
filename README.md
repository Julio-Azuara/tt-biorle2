![](../../workflows/gds/badge.svg) ![](../../workflows/docs/badge.svg) ![](../../workflows/test/badge.svg)

# BioRLE-2 - Lossless ECG Compressor (adaptive Rice)

Tiny Tapeout project by [Sascab Microsystems](https://sascabmicro.com).

BioRLE-2 reads ECG samples from a TI ADS1292R over SPI, codes the difference
between consecutive samples with an adaptive Rice code and streams the result
over UART at 921,600 bps. On the MIT-BIH Arrhythmia Database it sends 3.5x to
4.9x less data, and the host recovers every sample exactly.

- Datasheet text, pinout and test procedure: [docs/info.md](docs/info.md)
- 3D view of the layout: the GitHub Pages site of this repository, published
  by the `gds` workflow (Tiny Tapeout GDS viewer)
- Process: SkyWater SKY130, one 1x1 tile (161 x 111.52 um), 25 MHz
- Silicon art: BAJA SEMICONDUCTORS and CNyN logos in metal 4

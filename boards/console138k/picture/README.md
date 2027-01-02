# T2: test picture

Contract: [docs/system/console138k.md](../../../docs/system/console138k.md#test-circuits). Step B3. Not yet run on a board.
Build (`scripts/console138k.sh picture`) and load into SRAM as for [T1](../hello/README.md); never write the flash.

1280x720 at 60.1 Hz (pixel clock 74.375 MHz, divided from the serial clock of 371.875 MHz), DVI signalling.

* A white frame one pixel wide at the very edge: all four sides must be visible.
* `TOP` and the direction number near the top left. A mirrored picture shows in the letter P.
* Four equal bars: black, dark gray, light gray, white.
* Lines one pixel wide, upright in the left half and level in the right half; on a 1:1 display neither half flickers
  or shows bands.

On the serial port (115,200 baud, 8N1) send `0`, `1` or `2` (the characters, or the bytes 0, 1, 2): landscape, for a
monitor turned clockwise, counterclockwise. Once a second:

    T2 picture, build <yymmddhhmm> lock=1 frames=<n> turn=<0..2>

`frames` grows by 60 a second. No line at all: suspect the serial side; `lock=0` or a standing count: the pixel PLL.
Lines but no picture: K14 (driven high here), the differential pairs, or the alignment of the serialisers.

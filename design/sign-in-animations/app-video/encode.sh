#!/bin/zsh
# encode.sh frame-folder out.mp4: joins the frames into the app's video. Tagged sRGB so the paper matches the page behind it.
ffmpeg -v error -y -framerate 30 -i $1/%04d.jpg -an -vf "scale=in_range=full:out_range=tv:out_color_matrix=bt709,format=yuv420p" -c:v libx265 -preset slow -crf 25 -x265-params log-level=error:colorprim=bt709:transfer=iec61966-2-1:colormatrix=bt709 -colorspace bt709 -color_primaries bt709 -color_trc iec61966-2-1 -tag:v hvc1 -movflags +faststart $2

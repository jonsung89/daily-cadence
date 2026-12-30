#!/bin/zsh
# prepare.sh light|dark film.mov start out-folder
# Cuts a recording of the island into frames at the speed the page plays them, and draws the pencil shading.
# "start" is where the film says MARK start, in seconds. Just before it there's a moment of daylight for the shading.
set -e
H=${0:A:h}; LOOK=$1 FILM=$2 START=$3 OUT=$4; mkdir -p $OUT/clip; [ $LOOK = dark ] && LINE=0xc6d8ce || LINE=0x3f5a4f
CROP="crop=1206:1868:0:640"
# The film runs 2.5 times slower than the page in the middle, and the first morning is slowed down again.
O="if(lt(T,3),T,if(lt(T,41.5),3+(T-3)/2.5,18.4+T-41.5))"
ffmpeg -v error -y -ss $START -i $FILM -vf "setpts=PTS-STARTPTS,setpts='($O)/TB',setpts='if(lt(T,1.1),T,if(lt(T,4.6),1.1+9.1*((T-1.1)/3.5)-2.8*pow((T-1.1)/3.5,2),T+2.8))/TB',$CROP,fps=30" -t 27.2 -q:v 2 $OUT/clip/%04d.jpg &
ffmpeg -v error -y -ss $((START - 0.7)) -i $FILM -vf "$CROP,format=rgb24" -frames:v 1 $OUT/day.png
ffmpeg -v error -y -i $OUT/day.png -filter_complex "[0]format=gray,split[a][b];[b]negate,gblur=sigma=7[n];[a][n]blend=all_mode=dodge,format=gray,negate,curves=all='0/0 0.04/0 0.26/0.9 1/1',format=gray[m];color=${LINE}:s=1206x1868,format=rgb24[c];[c][m]alphamerge" -frames:v 1 $OUT/lines.png
wait; cp $OUT/clip/0001.jpg $OUT/first.jpg
python3 $H/make-export-page.py $LOOK $OUT

#!/bin/bash
# tag-roll.sh
FOLDER=$1
FILM=$2
CAMERA=$3
LENS=$4

exiftool \
  -XMP-digiKam:TagsList="film/$FILM" \
  -XMP-digiKam:TagsList+="camera/$CAMERA" \
  -XMP-digiKam:TagsList+="lens/$LENS" \
  -XMP-digiKam:TagsList+="format/35mm" \
  "$FOLDER"

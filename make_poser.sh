#!/bin/sh
# The poser build: a copy of source/ with its own bundleID (cannot touch the
# real save) and tools/poser.lua appended to main.lua.   ./make_poser.sh
set -e
cd "$(dirname "$0")"
rm -rf poser_src && cp -R source poser_src
sed -i '' 's/^bundleID=.*/bundleID=de.kaikunze.crankrater.poser/; s/^name=.*/name=CranKrater Poser/' poser_src/pdxinfo
cat tools/poser.lua >> poser_src/main.lua
pdc poser_src CranKraterPoser.pdx

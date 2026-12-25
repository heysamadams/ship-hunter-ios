# All depth surveys onto one 10 m grid (BC Albers): Canada on top, NOAA where Canada has nothing.
# Needs /tmp/dem/WestCoastDEM_Version2_Elevation.tif (see README.md). Result: /tmp/dem/all.vrt, and /tmp/terr/{main,us,ak}11.tif for the pictures.
set -e
export GDAL_DISABLE_READDIR_ON_OPEN=EMPTY_DIR CPL_VSIL_CURL_ALLOWED_EXTENSIONS=.tif,.vrt GDAL_HTTP_MULTIPLEX=YES GDAL_HTTP_MAX_RETRY=8 GDAL_HTTP_RETRY_DELAY=2 GDAL_CACHEMAX=600
HERE=$(cd "$(dirname "$0")" && pwd); NOAA=/vsicurl/https://noaa-nos-coastal-lidar-pds.s3.amazonaws.com/dem/
OUT="-dstnodata -9999 -ot Float32 -co TILED=YES -co COMPRESS=DEFLATE -co ZLEVEL=1 -co PREDICTOR=3 -co BIGTIFF=YES"
mkdir -p /tmp/us /tmp/terr; cd /tmp/us
sed "s#^#$NOAA#" "$HERE/noaa_washington.txt" > wa.txt; sed "s#^#$NOAA#" "$HERE/noaa_alaska.txt" > ak.txt
# Six Bellingham files name their projection differently, and gdalbuildvrt drops them, so they get a grid of their own.
grep 2017v1 wa.txt | grep bellingham > wb.txt
gdalbuildvrt -q -input_file_list wa.txt us.vrt; gdalbuildvrt -q -input_file_list wb.txt usb.vrt
gdalbuildvrt -q -allow_projection_difference -input_file_list ak.txt ak.vrt
printf '%s\n' "1070000 215000 1190000 337500 a" "1190000 215000 1310000 337500 b" "1070000 337500 1190000 460000 c" "1190000 337500 1310000 460000 d" |
  xargs -P4 -L1 bash -c 'gdalwarp -q -overwrite -t_srs EPSG:3005 -te $0 $1 $2 $3 -tr 10 10 -r average -ovr AUTO '"$OUT"' us.vrt us_$4.tif'
gdalwarp -q -overwrite -t_srs EPSG:3005 -te 1180000 370000 1310000 460000 -tr 10 10 -r average -ovr AUTO $OUT usb.vrt us_e.tif
gdalwarp -q -overwrite -t_srs EPSG:3005 -te 440000 1040000 800000 1290000 -tr 10 10 -r bilinear $OUT ak.vrt us_ak.tif
gdalbuildvrt -q /tmp/dem/all.vrt us_ak.tif us_a.tif us_b.tif us_c.tif us_d.tif us_e.tif /tmp/dem/WestCoastDEM_Version2_Elevation.tif
# The same surveys on the grid of the pictures (web map level 11, 76 m)
gdalbuildvrt -q us_wa.vrt us_a.tif us_b.tif us_c.tif us_d.tif us_e.tif
G="-t_srs EPSG:3857 -te -15165106.411778968 5831228.013819525 -13521404.555534538 7788015.937920038 -ts 21504 25600 -r average"
gdalwarp -q -overwrite $G $OUT /tmp/dem/WestCoastDEM_Version2_Elevation.tif /tmp/terr/main11.tif
gdalwarp -q -overwrite $G $OUT us_wa.vrt /tmp/terr/us11.tif
gdalwarp -q -overwrite $G $OUT us_ak.tif /tmp/terr/ak11.tif

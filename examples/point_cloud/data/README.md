`ne_50m_coastline.bin` is converted from Natural Earth 1:50m Coastline
(https://www.naturalearthdata.com/, public domain) with `geojson_to_bin.py`:
`u32 polyline_count`, then per polyline `u32 n` and `n` x (`f32 lon`, `f32 lat`), little-endian.

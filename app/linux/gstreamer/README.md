# Bundled GStreamer plugins (Linux)

These are unmodified `gst-plugins-good` 1.28.5-5 (x86_64, Arch Linux) plugin
modules:

- `libgstisomp4.so` (MP4 demux for YouTube/MSE streams)
- `libgstmatroska.so` (WebM/Matroska)
- `libgstaudioparsers.so` (AAC/FLAC/… parsers)
- `libgstautodetect.so` (auto audio/video sinks)
- `libgstsoup.so`, `libgstvpx.so`, `libgstwavparse.so`

Some Linux systems are missing `gst-plugins-good`; WebKitGTK then cannot play
embedded YouTube video (the media pipeline stalls or the web process exits).
The app prepends `<bundle>/lib/gstreamer-1.0` to `GST_PLUGIN_PATH` at startup;
the system's own GStreamer plugins remain in use alongside these. If the system
has a different GStreamer ABI, its own plugins take effect instead.

License: GStreamer plugins are free software, mostly LGPL-2.1-or-later; see
https://gstreamer.freedesktop.org/ and
https://gitlab.freedesktop.org/gstreamer/gst-plugins-good/-/blob/master/COPYING

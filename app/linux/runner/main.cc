#include "my_application.h"

#include <limits.h>
#include <unistd.h>

#include <cstdlib>
#include <string>

// TextTutor's embedded YouTube player needs GStreamer's MP4/AAC plugins
// (gst-plugins-good). Some Linux machines do not have that package installed,
// so we ship the needed modules beside the app and add them to GStreamer's
// plugin search path before WebKitGTK initializes. System plugins remain on
// the default search path.
static void ensure_bundled_gstreamer_plugins() {
  char exe_path[PATH_MAX];
  const ssize_t len = readlink("/proc/self/exe", exe_path, sizeof(exe_path) - 1);
  if (len <= 0) return;
  exe_path[len] = '\0';
  const std::string path(exe_path);
  const size_t slash = path.find_last_of('/');
  if (slash == std::string::npos) return;
  const std::string plugin_dir = path.substr(0, slash) + "/lib/gstreamer-1.0";
  if (access(plugin_dir.c_str(), R_OK) != 0) return;
  const char* existing = std::getenv("GST_PLUGIN_PATH");
  std::string value = plugin_dir;
  if (existing != nullptr && existing[0] != '\0') {
    value += ":";
    value += existing;
  }
  setenv("GST_PLUGIN_PATH", value.c_str(), 1);
}

int main(int argc, char** argv) {
  ensure_bundled_gstreamer_plugins();
  g_autoptr(MyApplication) app = my_application_new();
  return g_application_run(G_APPLICATION(app), argc, argv);
}

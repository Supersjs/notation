/// Cross-tab conflict/leader guard for web; pure no-op on native platforms.
library;

export 'web_tab_guard_io.dart' if (dart.library.js_interop) 'web_tab_guard_web.dart';

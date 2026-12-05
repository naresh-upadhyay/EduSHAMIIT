/// Conditional import: uses web helper on Web (JS & Wasm), IO helper on native platforms.
library;

export 'app_config_host_stub.dart'
    if (dart.library.js_interop) 'app_config_host_web.dart'
    if (dart.library.html) 'app_config_host_web.dart'
    if (dart.library.io) 'app_config_host_io.dart';

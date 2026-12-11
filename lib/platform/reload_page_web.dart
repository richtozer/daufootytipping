import 'dart:developer';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

/// Reloads the page, after unregistering the service workers, so that the
/// reload cannot be answered from an old copy of the app that a worker cached.
/// A worker that cannot be cleared must not stop the reload.
Future<void> reloadPage() async {
  try {
    await _unregisterServiceWorkers();
  } on Object catch (error) {
    log('reloadPage: could not clear the service workers: $error');
  }
  web.window.location.reload();
}

Future<void> _unregisterServiceWorkers() async {
  final web.Navigator navigator = web.window.navigator;
  // Browsers leave service workers out of pages they do not trust, such as
  // one served over plain http.
  if (!navigator.has('serviceWorker')) {
    return;
  }
  final registrations = await navigator.serviceWorker.getRegistrations().toDart;
  for (final registration in registrations.toDart) {
    await registration.unregister().toDart;
  }
}

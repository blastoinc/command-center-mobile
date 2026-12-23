import 'dart:async';

import 'package:flutter/widgets.dart';

import 'core_sso.dart';

/// Receives the links that Core opens after sign-in. Create it before the app
/// widget, whose navigator would treat a link as a route.
class CoreCallbacks with WidgetsBindingObserver {
  final _links = StreamController<Uri>.broadcast();
  Stream<Uri> get links => _links.stream;

  CoreCallbacks() {
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  Future<bool> didPushRouteInformation(RouteInformation routeInformation) async {
    final uri = routeInformation.uri;
    if (uri.scheme != 'blasto-command-center') return false;
    if (isCoreCallback(uri)) _links.add(uri);
    return true;
  }

  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _links.close();
  }
}

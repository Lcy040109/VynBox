import 'package:flutter/material.dart';

import 'apple/workspace.dart';

/// Mobile-only entry point. Does not initialize any desktop core runners.
void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const AppleWorkspace());
}

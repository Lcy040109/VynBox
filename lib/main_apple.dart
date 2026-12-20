import 'package:flutter/material.dart';

import 'main.dart' as client;

/// Share the Android navigation, views, settings and controller.
Future<void> main() async {
  try {
    await client.main(const []);
  } catch (_) {
    runApp(
      MaterialApp(
        home: Scaffold(
          body: SafeArea(
            child: Center(
              child: TextButton(
                onPressed: main,
                child: const Text('启动失败，请解锁设备后点此重试'),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../l10n/app_localizations.dart';
import '../services/session_manager.dart';

/// Camera QR scanner with a paste field for tests and emulators.
class QrScanScreen extends StatefulWidget {
  const QrScanScreen({super.key});

  @override
  State<QrScanScreen> createState() => _QrScanScreenState();
}

class _QrScanScreenState extends State<QrScanScreen> {
  final paste = TextEditingController();
  bool handled = false;

  bool get _camera {
    if (kIsWeb) return false;
    try {
      return Platform.isIOS || Platform.isAndroid;
    } on Exception {
      return false;
    }
  }

  @override
  void initState() {
    super.initState();
    if (!_camera) _nativeScan();
  }

  Future<void> _nativeScan() async {
    try {
      final value = await platform.invokeMethod<String>('scanQr');
      if (value != null && value.isNotEmpty && mounted) _finish(value);
    } on Exception {
      // Paste stays available when the camera cannot start.
    }
  }

  void _finish(String value) {
    if (handled || value.trim().isEmpty) return;
    handled = true;
    Navigator.pop(context, value.trim());
  }

  @override
  void dispose() {
    paste.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context)!;
    return Scaffold(
      appBar: AppBar(title: Text(t.coreScanQr)),
      body: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          if (_camera)
            SizedBox(
              height: 280,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: MobileScanner(
                  onDetect: (capture) {
                    final value = capture.barcodes
                        .map((barcode) => barcode.rawValue)
                        .whereType<String>()
                        .firstWhere((text) => text.isNotEmpty, orElse: () => '');
                    if (value.isNotEmpty) _finish(value);
                  },
                  errorBuilder: (context, error, child) => Center(child: Text(t.coreQrPaste)),
                ),
              ),
            ),
          const SizedBox(height: 16),
          TextField(
            controller: paste,
            autocorrect: false,
            keyboardType: TextInputType.url,
            textInputAction: TextInputAction.done,
            onSubmitted: _finish,
            decoration: InputDecoration(labelText: t.coreQrPaste),
          ),
          const SizedBox(height: 12),
          FilledButton(onPressed: () => _finish(paste.text), child: Text(t.coreQrUseLink)),
        ],
      ),
    );
  }
}

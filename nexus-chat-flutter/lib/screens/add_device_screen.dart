import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../services/qr_login_service.dart';

class AddDeviceScreen extends StatefulWidget {
  const AddDeviceScreen({super.key, this.initialPayload});

  final String? initialPayload;

  @override
  State<AddDeviceScreen> createState() => _AddDeviceScreenState();
}

class _AddDeviceScreenState extends State<AddDeviceScreen> {
  final _controller = TextEditingController();
  final _scannerController = MobileScannerController(
    detectionSpeed: DetectionSpeed.noDuplicates,
    formats: const [BarcodeFormat.qrCode],
  );
  final _service = QrLoginService();
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    final payload = widget.initialPayload?.trim();
    if (payload != null && payload.isNotEmpty) {
      _controller.text = payload;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_submitPayload(payload));
      });
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    _scannerController.dispose();
    super.dispose();
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim();
    if (text == null || text.isEmpty) return;
    setState(() => _controller.text = text);
  }

  void _handleScan(BarcodeCapture capture) {
    if (_busy) return;
    String? payload;
    for (final barcode in capture.barcodes) {
      final raw = barcode.rawValue?.trim();
      if (raw != null && raw.isNotEmpty) {
        payload = raw;
        break;
      }
    }
    if (payload == null) return;
    setState(() => _controller.text = payload!);
    unawaited(_submitPayload(payload));
  }

  Future<void> _approve() async {
    await _submitPayload(_controller.text.trim());
  }

  Future<void> _submitPayload(String payload) async {
    if (payload.isEmpty || _busy) return;
    setState(() => _busy = true);
    try {
      try {
        await _scannerController.stop();
      } catch (_) {}
      await _service.approve(payload);
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Устройство подключено')));
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      final message = e.toString().replaceFirst('Exception: ', '');
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            message.isEmpty ? 'Не удалось подключить устройство' : message,
          ),
          backgroundColor: Colors.redAccent,
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        try {
          await _scannerController.start();
        } catch (_) {}
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark ? const Color(0xFF0F0F13) : const Color(0xFFF2F3F7);
    final cardBg = isDark ? const Color(0xFF1C1C24) : Colors.white;
    return Scaffold(
      backgroundColor: bg,
      appBar: AppBar(
        title: const Text('Добавить устройство'),
        centerTitle: true,
        backgroundColor: Colors.transparent,
        elevation: 0,
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
        children: [
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: cardBg,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: AspectRatio(
                    aspectRatio: 1,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        MobileScanner(
                          controller: _scannerController,
                          onDetect: _handleScan,
                        ),
                        DecoratedBox(
                          decoration: BoxDecoration(
                            border: Border.all(
                              color: const Color(0xFF1E88E5),
                              width: 3,
                            ),
                            borderRadius: BorderRadius.circular(8),
                          ),
                        ),
                        if (_busy)
                          Container(
                            color: Colors.black45,
                            alignment: Alignment.center,
                            child: const CircularProgressIndicator(),
                          ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  'Наведите камеру на QR-код web-версии. Код обновляется каждые 30 секунд.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: isDark ? Colors.white70 : Colors.black54,
                    height: 1.35,
                  ),
                ),
                const SizedBox(height: 18),
                TextField(
                  controller: _controller,
                  minLines: 3,
                  maxLines: 5,
                  textInputAction: TextInputAction.done,
                  decoration: InputDecoration(
                    labelText: 'QR-код или ссылка',
                    hintText: 'nexus://web-login?...',
                    suffixIcon: IconButton(
                      tooltip: 'Вставить',
                      onPressed: _busy ? null : _paste,
                      icon: const Icon(Icons.content_paste_rounded),
                    ),
                  ),
                  onSubmitted: (_) => _approve(),
                ),
                const SizedBox(height: 14),
                FilledButton.icon(
                  onPressed: _busy ? null : _approve,
                  icon: _busy
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.link_rounded),
                  label: const Text('Подключить'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

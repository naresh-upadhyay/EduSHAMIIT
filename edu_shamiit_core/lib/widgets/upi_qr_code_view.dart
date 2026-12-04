import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';

/// Shared dynamic UPI QR code renderer wrapping `qr_flutter` for Admin and Academic portals.
class UpiQrCodeView extends StatelessWidget {
  final String data;
  final double size;

  const UpiQrCodeView({
    super.key,
    required this.data,
    this.size = 180,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size + 22,
      height: size + 22,
      child: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: const Color(0xFFE2E8F0)),
        ),
        child: QrImageView(
          data: data,
          version: QrVersions.auto,
          size: size,
          backgroundColor: Colors.white,
          eyeStyle: const QrEyeStyle(
            eyeShape: QrEyeShape.square,
            color: Color(0xFF0F172A),
          ),
          dataModuleStyle: const QrDataModuleStyle(
            dataModuleShape: QrDataModuleShape.square,
            color: Color(0xFF0F172A),
          ),
        ),
      ),
    );
  }
}

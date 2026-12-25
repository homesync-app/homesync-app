import 'package:flutter/services.dart';
import 'package:homesync_client/core/services/install_referrer_service.dart';

/// Campo del código de invitación: mayúsculas, seis caracteres, y si se pega
/// el mensaje entero de WhatsApp se queda solo con el código.
class InviteCodeFormatter extends TextInputFormatter {
  const InviteCodeFormatter();

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    if (newValue.text.length > 6) {
      final extracted =
          InstallReferrerService.extractInviteCodeFromText(newValue.text);
      if (extracted != null) return _collapsed(extracted);
    }
    final filtered =
        newValue.text.replaceAll(RegExp('[^A-Za-z0-9]'), '').toUpperCase();
    return _collapsed(
      filtered.length <= 6 ? filtered : filtered.substring(0, 6),
    );
  }

  static TextEditingValue _collapsed(String text) => TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      );
}

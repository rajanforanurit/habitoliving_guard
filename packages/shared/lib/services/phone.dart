import 'package:flutter/services.dart';

/// Indian mobile numbers: exactly 10 digits, starting with 6, 7, 8 or 9.
///
/// Every mobile-number field in the apps uses [inputFormatters] (digits only,
/// at most 10) and one of the validators below. The backend applies the same
/// rule, so a number that passes here is accepted there.
class IndianMobile {
  IndianMobile._();

  static final RegExp _pattern = RegExp(r'^[6-9]\d{9}$');
  static final RegExp _digits = RegExp(r'^\d+$');

  /// Accepts a complete stored number with an India prefix on paste.
  /// Manual entry still accepts at most ten digits.
  static List<TextInputFormatter> get inputFormatters => [
    TextInputFormatter.withFunction((oldValue, newValue) {
      final raw = newValue.text.trim().replaceAll(RegExp(r'[\s\-()]'), '');
      final match = RegExp(r'^(?:\+?91|0)([6-9]\d{9})$').firstMatch(raw);
      if (match != null) {
        final number = match.group(1)!;
        return TextEditingValue(
          text: number,
          selection: TextSelection.collapsed(offset: number.length),
        );
      }
      // Refuse an overlong unknown number instead of looking up its prefix.
      if (raw.replaceAll(RegExp(r'\D'), '').length > 10) return oldValue;
      return newValue;
    }),
    FilteringTextInputFormatter.digitsOnly,
    LengthLimitingTextInputFormatter(10),
  ];

  static bool isValid(String? value) => _pattern.hasMatch((value ?? '').trim());

  /// For a required mobile number field.
  static String? validate(String? value, {bool hindi = false}) {
    final v = (value ?? '').trim();
    if (v.isEmpty) {
      return hindi ? 'मोबाइल नंबर दर्ज करें' : 'Enter a mobile number';
    }
    if (!_digits.hasMatch(v)) {
      return hindi ? 'केवल अंक दर्ज करें' : 'Use digits only';
    }
    if (v.length != 10) {
      return hindi ? 'ठीक 10 अंक दर्ज करें' : 'Enter exactly 10 digits';
    }
    if (!_pattern.hasMatch(v)) {
      return hindi
          ? 'मान्य मोबाइल नंबर दर्ज करें'
          : 'Enter a valid mobile number';
    }
    return null;
  }

  /// For an optional field: empty is fine, anything else must be valid.
  static String? validateOptional(String? value, {bool hindi = false}) =>
      (value ?? '').trim().isEmpty ? null : validate(value, hindi: hindi);

  /// Sign-in field that takes a mobile number or an email address. A value
  /// without "@" must be a valid 10-digit mobile number; OTP sign-in needs one.
  static String? validateLoginId(String? value, {bool otp = false}) {
    final v = (value ?? '').trim();
    if (v.isEmpty) return 'Enter the mobile number or email you signed up with';
    if (v.contains('@')) {
      if (otp) return 'Sign in with a code needs your mobile number';
      return RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(v)
          ? null
          : 'Enter a valid email';
    }
    return validate(v);
  }

  /// The 10-digit form of a stored number, for pre-filling a form
  /// ("+91 98765 43210" or "09876543210" become "9876543210").
  static String tenDigits(String? value) {
    var digits = (value ?? '').replaceAll(RegExp(r'\D'), '');
    if (digits.length == 12 && digits.startsWith('91')) {
      digits = digits.substring(2);
    } else if (digits.length == 11 && digits.startsWith('0')) {
      digits = digits.substring(1);
    }
    return digits.length > 10 ? digits.substring(digits.length - 10) : digits;
  }
}

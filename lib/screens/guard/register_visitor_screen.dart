import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:habitoliving_shared/ui/tokens.dart';
import 'package:habitoliving_shared/services/media_service.dart';
import 'package:habitoliving_shared/services/phone.dart';
import 'package:habitoliving_shared/services/api/guard_api.dart';

import 'returning_person.dart';
import 'tower_flat_selector.dart';

enum VisitorPurpose {
  guest('Guest', 'मेहमान', Icons.group_rounded),
  cab('Cab / Auto', 'कैब / ऑटो', Icons.local_taxi_rounded),
  service('Service', 'सेवा', Icons.build_rounded),
  other('Other', 'अन्य', Icons.more_horiz_rounded);

  const VisitorPurpose(this.english, this.hindi, this.icon);
  final String english;
  final String hindi;
  final IconData icon;
}

class VisitorSubmission {
  const VisitorSubmission({
    required this.tower,
    required this.flat,
    required this.name,
    required this.purpose,
    required this.photo,
    required this.usesMockPhoto,
    this.savedPhotoFileId,
    this.phone,
    this.vehicle,
    this.purposeDetails,
  });

  final String tower;
  final String flat;
  final String name;
  final VisitorPurpose purpose;

  /// A photo taken now. Null when the guard kept [savedPhotoFileId].
  final ImageProvider<Object>? photo;
  final bool usesMockPhoto;

  /// The returning visitor's photo from an earlier visit, kept as is.
  final String? savedPhotoFileId;
  final String? phone;
  final String? vehicle;
  final String? purposeDetails;
}

/// The visitor type the backend stores for each purpose chip.
VisitorPurpose visitorPurposeFor(String? visitorType, String? purpose) {
  switch ((visitorType ?? '').toUpperCase()) {
    case 'GUEST':
      return VisitorPurpose.guest;
    case 'CAB_DRIVER':
      return VisitorPurpose.cab;
    case 'SERVICE_PROVIDER':
      return VisitorPurpose.service;
    case 'OTHER':
      return VisitorPurpose.other;
  }
  for (final p in VisitorPurpose.values) {
    if (p.english.toLowerCase() == (purpose ?? '').trim().toLowerCase()) {
      return p;
    }
  }
  return VisitorPurpose.guest;
}

/// Register a visitor. Fields run in the order the guard asks for them:
/// phone, name, purpose, photo, property, vehicle (optional).
///
/// The phone number comes first because it identifies a returning visitor:
/// once it is complete, [onLookupPhone] fills the rest from their last visit.
/// The guard checks it, picks the property and sends it — nothing is sent
/// automatically.
class RegisterVisitorScreen extends StatefulWidget {
  const RegisterVisitorScreen({
    super.key,
    this.flatsByTower = const {},
    this.flatIds = const {},
    this.language,
    this.onBack,
    this.onCapturePhoto,
    this.onLookupPhone,
    this.onSubmit,
    this.isSubmitting = false,
  });

  final Map<String, List<String>> flatsByTower;
  final Map<String, String> flatIds;
  final ValueNotifier<bool>? language;
  final VoidCallback? onBack;

  /// Return a photo for preview, or null if the guard cancels.
  final Future<ImageProvider<Object>?> Function()? onCapturePhoto;

  /// Finds a returning visitor by their 10-digit phone number.
  final Future<ReturningPerson> Function(String mobile)? onLookupPhone;
  final ValueChanged<VisitorSubmission>? onSubmit;
  final bool isSubmitting;

  @override
  State<RegisterVisitorScreen> createState() => _RegisterVisitorScreenState();
}

class _RegisterVisitorScreenState extends State<RegisterVisitorScreen> {
  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _vehicle = TextEditingController();
  final _purposeDetails = TextEditingController();
  late final _lookup = PhoneLookup(widget.onLookupPhone);
  final _autoFill = AutoFill();
  var _purpose = VisitorPurpose.guest;
  var _purposeAutoFilled = false;
  var _purposeSelected = false;
  var _propertyAutoFilled = false;
  var _capturing = false;
  var _mockPhoto = false;
  ImageProvider<Object>? _photo;
  String? _savedPhotoId;
  String? _tower;
  String? _flat;

  bool get _hasPhoto => _photo != null || _mockPhoto || _savedPhotoId != null;
  bool get _ready =>
      _tower != null &&
      _flat != null &&
      _name.text.trim().length >= 2 &&
      _phoneOk &&
      _lookup.state != LookupState.checking &&
      _hasPhoto;

  /// The phone number identifies the visitor, so it is required.
  bool get _phoneOk => IndianMobile.isValid(_phone.text);

  @override
  void initState() {
    super.initState();
    _lookup.addListener(_onLookup);
  }

  @override
  void dispose() {
    _lookup.removeListener(_onLookup);
    _lookup.dispose();
    _name.dispose();
    _phone.dispose();
    _vehicle.dispose();
    _purposeDetails.dispose();
    super.dispose();
  }

  void _onLookup() => _fill(_lookup.person);

  void _phoneChanged(String value) {
    setState(() {});
    _lookup.check(value);
  }

  /// Fills the form from [person], or clears earlier auto-filled values when
  /// [person] is null. Values the guard typed are never replaced.
  void _fill(ReturningPerson? person) {
    setState(() {
      _autoFill.put(_name, person?.name);
      _autoFill.put(_vehicle, person?.vehicleNumber);
      if (person != null && !_purposeSelected) {
        _purpose = visitorPurposeFor(person.visitorType, person.purpose);
        final description = person.purpose?.trim();
        _autoFill.put(
          _purposeDetails,
          description?.toLowerCase() == _purpose.english.toLowerCase()
              ? null
              : description,
        );
        _purposeAutoFilled = true;
      } else if (_purposeAutoFilled) {
        _purpose = VisitorPurpose.guest;
        _autoFill.put(_purposeDetails, null);
        _purposeAutoFilled = false;
      }
      // A photo taken today always wins over a saved one.
      if (_photo == null && !_mockPhoto) _savedPhotoId = person?.photoFileId;
      if (person == null) _savedPhotoId = null;
      if (_propertyAutoFilled || (_tower == null && person != null)) {
        final property = findGateProperty(
          flatId: person?.flatId,
          flatLabel: person?.flatLabel,
          flatIds: widget.flatIds,
          flatsByTower: widget.flatsByTower,
        );
        _tower = property?.$1;
        _flat = property?.$2;
        _propertyAutoFilled = property != null;
      }
    });
  }

  @override
  void didUpdateWidget(covariant RegisterVisitorScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (identical(oldWidget.flatsByTower, widget.flatsByTower)) return;
    final flat = _flat;
    if (flat == null) {
      if (!widget.flatsByTower.containsKey(_tower)) _tower = null;
      return;
    }
    final property = findGateProperty(
      flatId: oldWidget.flatIds[flat],
      flatLabel: flat,
      flatIds: widget.flatIds,
      flatsByTower: widget.flatsByTower,
    );
    _tower = property?.$1;
    _flat = property?.$2;
  }

  Future<void> _capture() async {
    if (_capturing || widget.isSubmitting) return;
    FocusScope.of(context).unfocus();
    final capture = widget.onCapturePhoto;
    if (capture == null) {
      setState(() => _mockPhoto = true);
      return;
    }
    setState(() => _capturing = true);
    try {
      final photo = await capture();
      if (!mounted || photo == null) return;
      setState(() {
        _photo = photo;
        _savedPhotoId = null;
        _mockPhoto = false;
      });
    } on Exception catch (error) {
      if (!mounted) return;
      final hindi = (widget.language ?? gateIsHindi).value;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            error is MediaException && !hindi
                ? error.message
                : gateText(
                    hindi,
                    'Could not take photo',
                    'फ़ोटो नहीं ली जा सकी',
                  ),
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _capturing = false);
    }
  }

  void _submit() {
    if (!_ready || _capturing || widget.isSubmitting) return;
    FocusScope.of(context).unfocus();
    String? optional(TextEditingController value) {
      final text = value.text.trim();
      return text.isEmpty ? null : text;
    }

    widget.onSubmit?.call(
      VisitorSubmission(
        tower: _tower!,
        flat: _flat!,
        name: _name.text.trim(),
        purpose: _purpose,
        photo: _photo,
        usesMockPhoto: _mockPhoto,
        savedPhotoFileId: _photo == null ? _savedPhotoId : null,
        phone: optional(_phone),
        vehicle: optional(_vehicle),
        purposeDetails: optional(_purposeDetails),
      ),
    );
  }

  InputDecoration _field(String label, IconData icon, {bool hint = false}) {
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: BorderSide(color: GateStyle.line),
    );
    return InputDecoration(
      hintText: hint ? label : null,
      labelText: hint ? null : label,
      prefixIcon: Icon(icon, color: GateStyle.muted),
      border: border,
      enabledBorder: border,
      focusedBorder: border.copyWith(
        borderSide: BorderSide(color: GateStyle.green, width: 1.5),
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
    );
  }

  @override
  Widget build(BuildContext context) {
    final notifier = widget.language ?? gateIsHindi;
    return ValueListenableBuilder<bool>(
      valueListenable: notifier,
      builder: (context, hindi, _) {
        String t(String en, String hi) => gateText(hindi, en, hi);
        final required = t('(Required)', '(ज़रूरी)');
        final phone = _phone.text.trim();
        return GatePage(
          body: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(5, 6, 16, 5),
                child: GateHeader(
                  title: t('Register a Visitor', 'आगंतुक दर्ज करें'),
                  language: notifier,
                  onBack: widget.onBack,
                ),
              ),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 9),
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  children: [
                    Divider(color: GateStyle.line, height: 15),
                    // 1. Phone number — identifies a returning visitor.
                    GateSection(
                      Icons.phone_rounded,
                      t('Phone Number', 'फ़ोन नंबर'),
                      suffix: required,
                    ),
                    TextField(
                      controller: _phone,
                      keyboardType: TextInputType.number,
                      inputFormatters: IndianMobile.inputFormatters,
                      textInputAction: TextInputAction.next,
                      onChanged: _phoneChanged,
                      decoration:
                          _field(
                            t(
                              '10-digit mobile number',
                              '10 अंकों का मोबाइल नंबर',
                            ),
                            Icons.phone_outlined,
                            hint: true,
                          ).copyWith(
                            errorText: phone.length == 10 && !_phoneOk
                                ? t(
                                    'Enter a valid 10-digit mobile number',
                                    'सही 10 अंकों का मोबाइल नंबर लिखें',
                                  )
                                : null,
                          ),
                    ),
                    LookupStatusLine(
                      lookup: _lookup,
                      hindi: hindi,
                      returningText: t('Returning visitor', 'पहले आ चुके हैं'),
                      newText: t(
                        'New visitor — fill in the details',
                        'नए आगंतुक — जानकारी भरें',
                      ),
                    ),
                    Divider(color: GateStyle.line, height: 27),
                    // 2. Name.
                    GateSection(
                      Icons.person_rounded,
                      t('Visitor Name', 'आगंतुक का नाम'),
                      suffix: required,
                    ),
                    TextField(
                      controller: _name,
                      onChanged: (_) => setState(() {}),
                      textCapitalization: TextCapitalization.words,
                      textInputAction: TextInputAction.done,
                      decoration: _field(
                        t(
                          "Enter visitor's full name",
                          'आगंतुक का पूरा नाम लिखें',
                        ),
                        Icons.person_outline,
                        hint: true,
                      ),
                    ),
                    Divider(color: GateStyle.line, height: 27),
                    // 3. Purpose of visit.
                    GateSection(
                      Icons.sell_rounded,
                      t('Purpose of Visit', 'आने का कारण'),
                    ),
                    Wrap(
                      spacing: 5,
                      runSpacing: 6,
                      children: [
                        for (final purpose in VisitorPurpose.values)
                          _purposeChip(purpose, hindi),
                      ],
                    ),
                    if (_purpose == VisitorPurpose.other ||
                        _purposeDetails.text.isNotEmpty) ...[
                      const SizedBox(height: Tokens.space2),
                      TextField(
                        controller: _purposeDetails,
                        maxLength: 200,
                        decoration: _field(
                          t('Purpose details', 'आने का विवरण'),
                          Icons.short_text_rounded,
                        ),
                      ),
                    ],
                    Divider(color: GateStyle.line, height: 27),
                    // 4. Photo.
                    GateSection(
                      Icons.photo_camera_rounded,
                      t('Visitor Photo', 'आगंतुक की फ़ोटो'),
                      suffix: required,
                    ),
                    _photoCard(hindi),
                    Divider(color: GateStyle.line, height: 28),
                    // 5. Related property.
                    GateSection(
                      Icons.apartment_rounded,
                      t(
                        'Related Property (House / Flat / Villa)',
                        'किस घर / फ़्लैट / विला में जाना है',
                      ),
                      suffix: required,
                    ),
                    TowerFlatSelector(
                      flatsByTower: widget.flatsByTower,
                      selectedTower: _tower,
                      selectedFlat: _flat,
                      language: notifier,
                      onSelectionChanged: (tower, flat) => setState(() {
                        _tower = tower;
                        _flat = flat;
                        _propertyAutoFilled = false;
                      }),
                    ),
                    Divider(color: GateStyle.line, height: 28),
                    // 6. Vehicle number (optional).
                    GateSection(
                      Icons.directions_car_rounded,
                      t('Vehicle Number', 'गाड़ी नंबर'),
                      suffix: t('(Optional)', '(वैकल्पिक)'),
                    ),
                    TextField(
                      controller: _vehicle,
                      textCapitalization: TextCapitalization.characters,
                      textInputAction: TextInputAction.done,
                      decoration: _field(
                        t('e.g. HR 26 AB 1234', 'जैसे HR 26 AB 1234'),
                        Icons.directions_car_outlined,
                        hint: true,
                      ),
                    ),
                    Divider(color: GateStyle.line, height: 15),
                  ],
                ),
              ),
            ],
          ),
          footer: Padding(
            padding: const EdgeInsets.fromLTRB(13, 8, 13, 10),
            child: GateButton(
              label: t('Send for Approval', 'मंज़ूरी के लिए भेजें'),
              icon: Icons.send_outlined,
              busy: widget.isSubmitting,
              onPressed: _ready && !_capturing && widget.onSubmit != null
                  ? _submit
                  : null,
            ),
          ),
        );
      },
    );
  }

  Widget _purposeChip(VisitorPurpose purpose, bool hindi) {
    final selected = _purpose == purpose;
    final color = selected ? Tokens.accentOn : GateStyle.ink;
    return GateTile(
      selected: selected,
      color: selected ? Tokens.accent : GateStyle.sand,
      onTap: () => setState(() {
        _purpose = purpose;
        _autoFill.put(_purposeDetails, null);
        _purposeAutoFilled = false;
        _purposeSelected = true;
      }),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 45),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(purpose.icon, color: color, size: 15.6),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  gateText(hindi, purpose.english, purpose.hindi),
                  style: TextStyle(
                    color: color,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _photoCard(bool hindi) {
    final photo = _photo;
    final saved = _savedPhotoId;
    final label = _mockPhoto
        ? gateText(
            hindi,
            'Sample photo • Tap to retake',
            'नमूना फ़ोटो • फिर से लें',
          )
        : photo != null
        ? gateText(hindi, 'Tap to retake photo', 'फिर से फ़ोटो लें')
        : saved != null
        ? gateText(
            hindi,
            'Photo from last visit • Tap to retake',
            'पिछली बार की फ़ोटो • फिर से लें',
          )
        : gateText(
            hindi,
            'Tap to Take Visitor Photo',
            'आगंतुक की फ़ोटो लेने के लिए टैप करें',
          );
    return CustomPaint(
      foregroundPainter: _DashedBorder(GateStyle.green),
      child: GateTile(
        color: GateStyle.mint,
        onTap: _capturing || widget.isSubmitting ? null : _capture,
        child: Column(
          children: [
            if (photo != null)
              Image(
                image: photo,
                height: 108,
                width: double.infinity,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => const SizedBox(
                  height: 108,
                  child: Center(child: Icon(Icons.broken_image_outlined)),
                ),
              )
            else if (saved != null && !_capturing)
              SavedPhoto(fileId: saved, height: 108)
            else
              Padding(
                padding: const EdgeInsets.only(top: 23),
                child: _capturing
                    ? SizedBox.square(
                        dimension: 66,
                        child: Center(
                          child: CircularProgressIndicator(
                            color: GateStyle.green,
                          ),
                        ),
                      )
                    : Icon(
                        _mockPhoto
                            ? Icons.account_box_rounded
                            : Icons.photo_camera_rounded,
                        size: 60.7,
                        color: GateStyle.green,
                      ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 23),
              child: Text(
                _capturing
                    ? gateText(hindi, 'Opening camera…', 'कैमरा खुल रहा है…')
                    : label,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: GateStyle.green,
                  fontSize: 17.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DashedBorder extends CustomPainter {
  const _DashedBorder(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final outline = Path()
      ..addRRect(
        RRect.fromRectAndRadius(
          (Offset.zero & size).deflate(0.8),
          const Radius.circular(16),
        ),
      );
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4;
    for (final metric in outline.computeMetrics()) {
      for (var distance = 0.0; distance < metric.length; distance += 10) {
        canvas.drawPath(
          metric.extractPath(distance, math.min(distance + 6, metric.length)),
          paint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _DashedBorder oldDelegate) =>
      color != oldDelegate.color;
}

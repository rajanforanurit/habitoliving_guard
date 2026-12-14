import 'package:material_ui/material_ui.dart';
import 'package:habitoliving_shared/services/phone.dart';
import 'package:habitoliving_shared/ui/tokens.dart';
import 'package:habitoliving_shared/services/api/guard_api.dart';

import 'returning_person.dart';
import 'tower_flat_selector.dart';

enum DeliveryCategory {
  grocery('Grocery', 'किराना', Icons.shopping_cart_rounded),
  parcel('Parcel', 'पार्सल', Icons.inventory_2_rounded),
  food('Food', 'खाना', Icons.restaurant_rounded),
  document('Document', 'कागज़ात', Icons.description_rounded),
  other('Other', 'अन्य', Icons.more_horiz_rounded);

  const DeliveryCategory(this.english, this.hindi, this.icon);
  final String english;
  final String hindi;
  final IconData icon;
}

enum DeliveryBrand {
  blinkit(
    'Blinkit',
    'blinkit',
    0xFFF8CB46,
    0xFF1A241E,
    DeliveryCategory.grocery,
  ),
  zepto('Zepto', 'zepto', 0xFF3B006A, 0xFFFFFFFF, DeliveryCategory.grocery),
  swiggy('Swiggy', 'Swiggy', 0xFFFC8019, 0xFF201005, DeliveryCategory.food),
  zomato('Zomato', 'zomato', 0xFFE23744, 0xFF1D0A0B, DeliveryCategory.food),
  amazon('Amazon', 'amazon', 0xFF131921, 0xFFFFFFFF, DeliveryCategory.parcel),
  flipkart(
    'Flipkart',
    'Flipkart',
    0xFF2874F0,
    0xFF101E36,
    DeliveryCategory.parcel,
  ),
  bigBasket(
    'BigBasket',
    'bigbasket',
    0xFF84C225,
    0xFF15210B,
    DeliveryCategory.grocery,
  ),
  myntra('Myntra', 'M', 0xFFFDE4EA, 0xFF1A241E, DeliveryCategory.parcel),
  other('Other', '+', 0xFFEFECE6, 0xFF1A241E, DeliveryCategory.other),
  delhivery(
    'Delhivery',
    'Delhivery',
    0xFF222222,
    0xFFFFFFFF,
    DeliveryCategory.parcel,
  ),
  blueDart(
    'Blue Dart',
    'Blue Dart',
    0xFF004B8D,
    0xFFFFFFFF,
    DeliveryCategory.parcel,
  ),
  dtdc('DTDC', 'DTDC', 0xFF1B365D, 0xFFFFFFFF, DeliveryCategory.parcel),
  eKart('Ekart', 'Ekart', 0xFFE1ECFE, 0xFF124079, DeliveryCategory.parcel),
  xpressbees(
    'Xpressbees',
    'Xpressbees',
    0xFFFFE8E3,
    0xFF822623,
    DeliveryCategory.parcel,
  ),
  ecomExpress(
    'Ecom Express',
    'Ecom',
    0xFFE5F2EB,
    0xFF145338,
    DeliveryCategory.parcel,
  ),
  indiaPost(
    'India Post',
    'Post',
    0xFFAA2025,
    0xFFFFFFFF,
    DeliveryCategory.document,
  ),
  dhl('DHL', 'DHL', 0xFFFFCC00, 0xFF8A001D, DeliveryCategory.parcel),
  fedEx('FedEx', 'FedEx', 0xFF4D148C, 0xFFFFFFFF, DeliveryCategory.parcel),
  shadowfax(
    'Shadowfax',
    'Shadowfax',
    0xFFEDE5FA,
    0xFF401E62,
    DeliveryCategory.parcel,
  ),
  porter('Porter', 'Porter', 0xFF164AD6, 0xFFFFFFFF, DeliveryCategory.parcel),
  shiprocket(
    'Shiprocket',
    'Shiprocket',
    0xFFF0E9FB,
    0xFF44247C,
    DeliveryCategory.parcel,
  );

  const DeliveryBrand(
    this.label,
    this.mark,
    this.background,
    this.foreground,
    this.category,
  );

  final String label;
  final String mark;
  final int background;
  final int foreground;
  final DeliveryCategory category;
}

class DeliverySubmission {
  const DeliverySubmission({
    required this.tower,
    required this.flat,
    required this.brand,
    required this.category,
    this.courierName,
    required this.agentName,
    this.agentMobile,
    this.vehicle,
    this.tookPhoto = false,
    this.savedPhotoFileId,
  });

  final String tower;
  final String flat;
  final DeliveryBrand brand;
  final DeliveryCategory category;
  final String? courierName;
  final String agentName;
  final String? agentMobile;
  final String? vehicle;

  /// True when a photo was taken on this form (the flow holds the bytes).
  final bool tookPhoto;

  /// The returning delivery person's photo from an earlier delivery, kept.
  final String? savedPhotoFileId;
}

/// The brand tile for a company name saved on an earlier delivery.
DeliveryBrand deliveryBrandFor(String? company) {
  final name = (company ?? '').trim().toLowerCase();
  if (name.isEmpty) return DeliveryBrand.other;
  for (final brand in DeliveryBrand.values) {
    if (brand != DeliveryBrand.other && brand.label.toLowerCase() == name) {
      return brand;
    }
  }
  return DeliveryBrand.other;
}

/// The category chip for a delivery type saved by the backend.
DeliveryCategory? deliveryCategoryFor(String? type) =>
    switch ((type ?? '').toUpperCase()) {
      'GROCERY' => DeliveryCategory.grocery,
      'PARCEL' => DeliveryCategory.parcel,
      'FOOD' => DeliveryCategory.food,
      'COURIER' || 'DOCUMENT' => DeliveryCategory.document,
      'OTHER' => DeliveryCategory.other,
      _ => null,
    };

/// Register a delivery. Same order as a visitor: phone, name, purpose
/// (company and what it is), photo, property, vehicle (optional).
///
/// A phone number this society has seen before fills in the rest from the
/// person's last delivery; the guard checks it, picks the property and sends.
class RegisterDeliveryScreen extends StatefulWidget {
  const RegisterDeliveryScreen({
    super.key,
    this.flatsByTower = const {},
    this.flatIds = const {},
    this.language,
    this.initialBrand,
    this.onBack,
    this.onSubmit,
    this.onCapturePhoto,
    this.onLookupPhone,
    this.isSubmitting = false,
  });

  final Map<String, List<String>> flatsByTower;
  final Map<String, String> flatIds;
  final ValueNotifier<bool>? language;
  final DeliveryBrand? initialBrand;
  final VoidCallback? onBack;
  final ValueChanged<DeliverySubmission>? onSubmit;
  final Future<ImageProvider<Object>?> Function()? onCapturePhoto;

  /// Finds a returning delivery person by their 10-digit phone number.
  final Future<ReturningPerson> Function(String mobile)? onLookupPhone;
  final bool isSubmitting;

  @override
  State<RegisterDeliveryScreen> createState() => _RegisterDeliveryScreenState();
}

class _RegisterDeliveryScreenState extends State<RegisterDeliveryScreen> {
  final _courier = TextEditingController();
  final _agentName = TextEditingController();
  final _agentMobile = TextEditingController();
  final _vehicle = TextEditingController();
  late final _lookup = PhoneLookup(widget.onLookupPhone);
  final _autoFill = AutoFill();
  ImageProvider<Object>? _photo;
  String? _savedPhotoId;
  bool _capturing = false;
  String? _photoError;
  final _brandsScroll = ScrollController();
  String? _tower;
  String? _flat;
  DeliveryBrand? _brand;
  DeliveryCategory? _category;
  bool _purposeAutoFilled = false;
  bool _propertyAutoFilled = false;

  @override
  void initState() {
    super.initState();
    _brand = widget.initialBrand;
    _category = _brand?.category;
    _lookup.addListener(_onLookup);
  }

  @override
  void dispose() {
    _lookup.removeListener(_onLookup);
    _lookup.dispose();
    _courier.dispose();
    _agentName.dispose();
    _agentMobile.dispose();
    _vehicle.dispose();
    _brandsScroll.dispose();
    super.dispose();
  }

  void _onLookup() => _fill(_lookup.person);

  String get _phone => _agentMobile.text.trim();

  /// The phone number identifies a returning delivery person, so it is required.
  bool get _ready =>
      _tower != null &&
      _flat != null &&
      _brand != null &&
      _category != null &&
      _agentName.text.trim().length >= 2 &&
      IndianMobile.isValid(_phone) &&
      _lookup.state != LookupState.checking &&
      (_brand != DeliveryBrand.other || _courier.text.trim().length >= 2);

  void _phoneChanged(String value) {
    setState(() {});
    _lookup.check(value);
  }

  /// Fills the form from [person], or clears earlier auto-filled values when
  /// [person] is null. Values the guard typed or picked are kept.
  void _fill(ReturningPerson? person) {
    setState(() {
      _autoFill.put(_agentName, person?.name);
      _autoFill.put(_vehicle, person?.vehicleNumber);
      if (person != null && (_brand == null || _purposeAutoFilled)) {
        final brand = deliveryBrandFor(person.company);
        _brand = brand;
        _autoFill.put(
          _courier,
          brand == DeliveryBrand.other ? person.company : null,
        );
        _category = deliveryCategoryFor(person.deliveryType) ?? brand.category;
        _purposeAutoFilled = true;
      } else if (person == null && _purposeAutoFilled) {
        _brand = widget.initialBrand;
        _category = _brand?.category;
        _autoFill.put(_courier, null);
        _purposeAutoFilled = false;
      }
      if (_photo == null) _savedPhotoId = person?.photoFileId;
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
  void didUpdateWidget(covariant RegisterDeliveryScreen oldWidget) {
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

  void _submit() {
    if (!_ready || _capturing || widget.isSubmitting) return;
    FocusScope.of(context).unfocus();
    final vehicle = _vehicle.text.trim();
    widget.onSubmit?.call(
      DeliverySubmission(
        tower: _tower!,
        flat: _flat!,
        brand: _brand!,
        category: _category!,
        agentName: _agentName.text.trim(),
        agentMobile: _phone.isEmpty ? null : _phone,
        vehicle: vehicle.isEmpty ? null : vehicle,
        courierName: _brand == DeliveryBrand.other
            ? _courier.text.trim()
            : null,
        tookPhoto: _photo != null,
        savedPhotoFileId: _photo == null ? _savedPhotoId : null,
      ),
    );
  }

  Future<void> _takePhoto() async {
    final capture = widget.onCapturePhoto;
    if (capture == null || _capturing || widget.isSubmitting) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _capturing = true;
      _photoError = null;
    });
    try {
      final image = await capture();
      if (mounted && image != null) {
        setState(() {
          _photo = image;
          _savedPhotoId = null;
        });
      }
    } catch (error) {
      if (mounted) setState(() => _photoError = '$error');
    } finally {
      if (mounted) setState(() => _capturing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final notifier = widget.language ?? gateIsHindi;
    return ValueListenableBuilder<bool>(
      valueListenable: notifier,
      builder: (context, hindi, _) {
        String t(String en, String hi) => gateText(hindi, en, hi);
        final required = t('(Required)', '(ज़रूरी)');
        return GatePage(
          body: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(5, 6, 16, 5),
                child: GateHeader(
                  title: t('Delivery', 'डिलीवरी'),
                  language: notifier,
                  onBack: widget.onBack,
                ),
              ),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  children: [
                    Divider(color: GateStyle.line, height: 15),
                    // 1. Phone number — identifies a returning delivery person.
                    GateSection(
                      Icons.phone_rounded,
                      t('Phone Number', 'फ़ोन नंबर'),
                      suffix: required,
                    ),
                    TextField(
                      controller: _agentMobile,
                      keyboardType: TextInputType.number,
                      inputFormatters: IndianMobile.inputFormatters,
                      textInputAction: TextInputAction.next,
                      onChanged: _phoneChanged,
                      decoration: InputDecoration(
                        hintText: t(
                          '10-digit mobile number',
                          '10 अंकों का मोबाइल नंबर',
                        ),
                        prefixIcon: const Icon(Icons.phone_outlined),
                        errorText:
                            _phone.length == 10 && !IndianMobile.isValid(_phone)
                            ? t(
                                'Enter a valid 10-digit mobile number.',
                                'सही 10 अंकों का मोबाइल नंबर लिखें।',
                              )
                            : null,
                        border: const OutlineInputBorder(),
                      ),
                    ),
                    LookupStatusLine(
                      lookup: _lookup,
                      hindi: hindi,
                      returningText: t(
                        'Delivered here before',
                        'पहले भी डिलीवरी कर चुके हैं',
                      ),
                      newText: t(
                        'New delivery person — fill in the details',
                        'नए डिलीवरी कर्मचारी — जानकारी भरें',
                      ),
                    ),
                    Divider(color: GateStyle.line, height: 28),
                    // 2. Name.
                    GateSection(
                      Icons.person_outline,
                      t('Name', 'नाम'),
                      suffix: required,
                    ),
                    TextField(
                      controller: _agentName,
                      textCapitalization: TextCapitalization.words,
                      textInputAction: TextInputAction.next,
                      maxLength: 120,
                      onChanged: (_) => setState(() {}),
                      decoration: InputDecoration(
                        hintText: t(
                          "Delivery person's full name",
                          'डिलीवरी कर्मचारी का पूरा नाम',
                        ),
                        counterText: '',
                        border: const OutlineInputBorder(),
                      ),
                    ),
                    Divider(color: GateStyle.line, height: 28),
                    // 3. Purpose: which company, and what kind of delivery.
                    GateSection(
                      Icons.storefront,
                      t('Purpose', 'उद्देश्य'),
                      suffix: required,
                    ),
                    SizedBox(
                      // Three rows and a glimpse of the next one.
                      height: 196,
                      child: Scrollbar(
                        controller: _brandsScroll,
                        thumbVisibility: true,
                        child: GridView.builder(
                          controller: _brandsScroll,
                          gridDelegate:
                              const SliverGridDelegateWithFixedCrossAxisCount(
                                crossAxisCount: 3,
                                crossAxisSpacing: 8,
                                mainAxisSpacing: 8,
                                mainAxisExtent: 56,
                              ),
                          padding: EdgeInsets.zero,
                          itemCount: DeliveryBrand.values.length,
                          itemBuilder: (context, index) {
                            final brand = DeliveryBrand.values[index];
                            return _BrandBadge(
                              brand: brand,
                              label: brand == DeliveryBrand.other
                                  ? t('Other', 'अन्य')
                                  : brand.label,
                              selected: _brand == brand,
                              onTap: () {
                                if (brand != DeliveryBrand.other) {
                                  FocusScope.of(context).unfocus();
                                }
                                setState(() {
                                  _category = brand.category;
                                  _brand = brand;
                                  _purposeAutoFilled = false;
                                });
                              },
                            );
                          },
                        ),
                      ),
                    ),
                    ClipRect(
                      child: AnimatedSize(
                        duration: const Duration(milliseconds: 200),
                        alignment: Alignment.topCenter,
                        child: _brand == DeliveryBrand.other
                            ? Padding(
                                padding: const EdgeInsets.only(top: 10),
                                child: TextField(
                                  controller: _courier,
                                  maxLength: 80,
                                  onChanged: (_) => setState(() {}),
                                  textCapitalization: TextCapitalization.words,
                                  textInputAction: TextInputAction.done,
                                  decoration: InputDecoration(
                                    labelText: t(
                                      'Courier name',
                                      'कूरियर का नाम',
                                    ),
                                    prefixIcon: const Icon(
                                      Icons.local_shipping_outlined,
                                    ),
                                    counterText: '',
                                    border: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                  ),
                                ),
                              )
                            : const SizedBox.shrink(),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (final category in DeliveryCategory.values)
                          Expanded(
                            child: Padding(
                              padding: EdgeInsets.only(
                                right: category == DeliveryCategory.other
                                    ? 0
                                    : 5,
                              ),
                              child: _categoryChip(category, hindi),
                            ),
                          ),
                      ],
                    ),
                    // 4. Photo.
                    if (widget.onCapturePhoto != null) ...[
                      Divider(color: GateStyle.line, height: 28),
                      GateSection(
                        Icons.photo_camera_rounded,
                        t('Photo', 'फ़ोटो'),
                        suffix: t('(Optional)', '(वैकल्पिक)'),
                      ),
                      OutlinedButton.icon(
                        onPressed: _capturing || widget.isSubmitting
                            ? null
                            : _takePhoto,
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size.fromHeight(48),
                          alignment: Alignment.centerLeft,
                        ),
                        icon: _photo != null
                            ? ClipRRect(
                                borderRadius: BorderRadius.circular(
                                  Tokens.radiusXs,
                                ),
                                child: Image(
                                  image: _photo!,
                                  width: 38,
                                  height: 38,
                                  fit: BoxFit.cover,
                                ),
                              )
                            : _savedPhotoId != null
                            ? SavedPhoto(
                                fileId: _savedPhotoId!,
                                width: 38,
                                height: 38,
                                borderRadius: BorderRadius.circular(
                                  Tokens.radiusXs,
                                ),
                              )
                            : const Icon(Icons.photo_camera_outlined),
                        label: Text(
                          _photo != null
                              ? t('Retake photo', 'फिर से फ़ोटो लें')
                              : _savedPhotoId != null
                              ? t(
                                  'Photo from last delivery • Retake',
                                  'पिछली डिलीवरी की फ़ोटो • फिर से लें',
                                )
                              : t('Take photo', 'फ़ोटो लें'),
                        ),
                      ),
                      if (_photoError case final error?)
                        Text(error, style: TextStyle(color: Tokens.danger)),
                    ],
                    Divider(color: GateStyle.line, height: 28),
                    // 5. Related property.
                    GateSection(
                      Icons.home_rounded,
                      t(
                        'Related Property (House / Flat / Villa)',
                        'किस घर / फ़्लैट / विला की डिलीवरी है',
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
                      Icons.two_wheeler,
                      t('Vehicle Number', 'गाड़ी नंबर'),
                      suffix: t('(Optional)', '(वैकल्पिक)'),
                    ),
                    TextField(
                      controller: _vehicle,
                      textCapitalization: TextCapitalization.characters,
                      textInputAction: TextInputAction.done,
                      decoration: InputDecoration(
                        hintText: t('e.g. HR 26 AB 1234', 'जैसे HR 26 AB 1234'),
                        prefixIcon: const Icon(Icons.directions_car_outlined),
                        border: const OutlineInputBorder(),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          footer: Padding(
            padding: const EdgeInsets.fromLTRB(13, 8, 13, 11),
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

  Widget _categoryChip(DeliveryCategory category, bool hindi) {
    final selected = _category == category;
    final color = selected ? Tokens.accentOn : GateStyle.ink;
    return GateTile(
      selected: selected,
      color: selected ? Tokens.accent : GateStyle.sand,
      onTap: () => setState(() {
        _category = category;
        _purposeAutoFilled = false;
      }),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 46),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 5),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(category.icon, size: 15.6, color: color),
              Text(
                gateText(hindi, category.english, category.hindi),
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: color,
                  fontSize: 10.1,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BrandBadge extends StatelessWidget {
  const _BrandBadge({
    required this.brand,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final DeliveryBrand brand;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  static const _logoScale = 0.65;

  Widget _wordmark() {
    const heavy = TextStyle(
      fontSize: 21.2,
      fontWeight: FontWeight.w700,
      height: 1,
    );
    return switch (brand) {
      DeliveryBrand.blinkit => const Text.rich(
        TextSpan(
          text: 'blink',
          children: [
            TextSpan(
              text: 'it',
              style: TextStyle(color: Color(0xFF145338)),
            ),
          ],
        ),
        style: heavy,
      ),
      DeliveryBrand.zepto => Text(
        brand.mark,
        style: heavy.copyWith(color: const Color(0xFFFF7294)),
      ),
      DeliveryBrand.swiggy => Stack(
        alignment: Alignment.center,
        children: [
          const Icon(Icons.location_on, color: Colors.white, size: 37.7),
          Transform.translate(
            offset: const Offset(0, -2),
            child: Text(
              'S',
              style: heavy.copyWith(
                fontSize: 18.4,
                color: Color(brand.background),
              ),
            ),
          ),
        ],
      ),
      DeliveryBrand.zomato => Text(
        brand.mark,
        style: heavy.copyWith(color: Colors.white, fontStyle: FontStyle.italic),
      ),
      DeliveryBrand.amazon => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(brand.mark, style: heavy.copyWith(color: Colors.white)),
          ClipRect(
            child: Align(
              alignment: Alignment.bottomCenter,
              heightFactor: 0.5,
              child: Container(
                width: 35,
                height: 12,
                decoration: BoxDecoration(
                  border: Border.all(color: const Color(0xFFFFAE40), width: 2),
                  borderRadius: BorderRadius.circular(18),
                ),
              ),
            ),
          ),
        ],
      ),
      DeliveryBrand.flipkart => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            brand.mark,
            style: heavy.copyWith(
              color: Colors.white,
              fontSize: 18.4,
              fontStyle: FontStyle.italic,
            ),
          ),
          const SizedBox(width: 3),
          const Icon(Icons.shopping_bag, color: Color(0xFFFFE664), size: 23),
        ],
      ),
      DeliveryBrand.bigBasket => Text.rich(
        TextSpan(
          text: 'big',
          style: TextStyle(color: Color(0xFF9C1325)),
          children: [
            TextSpan(
              text: 'basket',
              style: TextStyle(color: GateStyle.ink),
            ),
          ],
        ),
        style: TextStyle(fontSize: 18.4, fontWeight: FontWeight.w600),
      ),
      DeliveryBrand.myntra => const Text.rich(
        TextSpan(
          text: 'M',
          style: TextStyle(
            color: Color(0xFFCA1858),
            fontStyle: FontStyle.italic,
          ),
        ),
        style: TextStyle(fontSize: 35, fontWeight: FontWeight.w700, height: 1),
      ),
      DeliveryBrand.other => Text(
        brand.mark,
        style: heavy.copyWith(fontSize: 29.4),
      ),
      _ => Text(brand.mark, style: heavy),
    };
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: label,
      excludeSemantics: true,
      button: true,
      selected: selected,
      onTap: onTap,
      child: GateTile(
        color: Color(brand.background),
        radius: 12,
        outlined: selected,
        onTap: onTap,
        child: Stack(
          fit: StackFit.expand,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(6, 5, 6, 5),
              child: Column(
                children: [
                  Expanded(
                    child: Center(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        // Company logos drawn about 35% smaller than before.
                        child: Transform.scale(
                          scale: _logoScale,
                          child: _wordmark(),
                        ),
                      ),
                    ),
                  ),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      label,
                      style: TextStyle(
                        color: Color(brand.foreground),
                        fontSize: 11,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            if (selected)
              Positioned(
                top: 4,
                right: 4,
                child: CircleAvatar(
                  backgroundColor: Colors.white,
                  radius: 10,
                  child: Icon(
                    Icons.check_rounded,
                    size: 13.8,
                    color: GateStyle.green,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

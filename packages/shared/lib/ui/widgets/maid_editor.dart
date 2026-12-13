import 'package:material_ui/material_ui.dart';

import '../../models/maid.dart';
import '../../services/api/maids_api.dart';
import '../../services/app_services.dart';
import '../../services/media_service.dart';
import '../../services/phone.dart';
import 'authed_image.dart';

class MaidAvatar extends StatelessWidget {
  const MaidAvatar({super.key, this.photoFileId, this.size = 52});

  final String? photoFileId;
  final double size;

  @override
  Widget build(BuildContext context) {
    final shape = BorderRadius.circular(12);
    final fallback = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        borderRadius: shape,
      ),
      child: const Icon(Icons.person_outline_rounded),
    );
    final id = photoFileId;
    if (id == null) return fallback;
    return AuthedImage(
      key: ValueKey(id),
      fileId: id,
      width: size,
      height: size,
      borderRadius: shape,
      fallback: fallback,
    );
  }
}

class MaidEditor extends StatefulWidget {
  const MaidEditor({
    super.key,
    required this.api,
    this.maid,
    this.propertiesOnly = false,
    this.hindi = false,
  }) : assert(!propertiesOnly || maid != null);

  final MaidsApi api;
  final MaidProfile? maid;
  final bool propertiesOnly;
  final bool hindi;

  @override
  State<MaidEditor> createState() => _MaidEditorState();
}

class _MaidEditorState extends State<MaidEditor> {
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.maid?.name);
  late final _mobile = TextEditingController(
    text: IndianMobile.tenDigits(widget.maid?.mobile),
  );
  late final _workType = TextEditingController(
    text: widget.maid?.workType == 'Domestic help'
        ? null
        : widget.maid?.workType,
  );
  late TimeOfDay? _start = _fromWire(widget.maid?.startTime);
  late TimeOfDay? _end = _fromWire(widget.maid?.endTime);
  late List<MaidProperty> _properties = [...?widget.maid?.properties];
  List<MaidProperty>? _propertyOptions;
  PickedFile? _photo;
  String? _uploadedPhotoId;

  /// The saved photo should be deleted on save (photos are optional).
  bool _removePhoto = false;
  String? _error;
  bool _picking = false;
  bool _saving = false;

  bool get _locked => _saving || _picking;
  String _t(String en, String hi) => widget.hindi ? hi : en;

  static TimeOfDay? _fromWire(String? value) {
    if (value == null) return null;
    final parts = value.split(':');
    return TimeOfDay(hour: int.parse(parts[0]), minute: int.parse(parts[1]));
  }

  static String _toWire(TimeOfDay time) =>
      '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';

  @override
  void dispose() {
    _name.dispose();
    _mobile.dispose();
    _workType.dispose();
    super.dispose();
  }

  Future<void> _pickPhoto() async {
    final source = await showModalBottomSheet<bool>(
      context: context,
      builder: (sheet) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_camera_outlined),
              title: Text(_t('Take photo', 'फ़ोटो लें')),
              onTap: () => Navigator.pop(sheet, true),
            ),
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: Text(_t('Choose from gallery', 'गैलरी से चुनें')),
              onTap: () => Navigator.pop(sheet, false),
            ),
          ],
        ),
      ),
    );
    if (!mounted || source == null) return;
    setState(() {
      _picking = true;
      _error = null;
    });
    try {
      final media = AppServices.instance.media;
      final photo = await (source
          ? media.fromCamera(maxSide: 720)
          : media.fromGallery(maxSide: 720));
      if (mounted && photo != null) {
        setState(() {
          _photo = photo;
          _uploadedPhotoId = null;
          _removePhoto = false;
        });
      }
    } catch (error) {
      if (mounted) setState(() => _error = '$error');
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  Future<void> _pickTime({required bool start}) async {
    final value = await showTimePicker(
      context: context,
      initialTime:
          (start ? _start : _end) ?? TimeOfDay(hour: start ? 9 : 17, minute: 0),
    );
    if (!mounted || value == null) return;
    setState(() {
      if (start) {
        _start = value;
      } else {
        _end = value;
      }
      _error = null;
    });
  }

  Future<void> _pickProperties() async {
    setState(() {
      _picking = true;
      _error = null;
    });
    try {
      final options = _propertyOptions ??= await widget.api.properties();
      if (!mounted) return;
      final selected = await showModalBottomSheet<List<MaidProperty>>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (_) => _PropertyPicker(
          properties: options,
          selected: _properties,
          translate: _t,
        ),
      );
      if (mounted && selected != null) setState(() => _properties = selected);
    } catch (error) {
      if (mounted) setState(() => _error = '$error');
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  Future<void> _save() async {
    if (_locked || !_form.currentState!.validate()) return;
    final original = widget.maid;
    final photo = _photo;
    final start = _start;
    final end = _end;
    if (!widget.propertiesOnly &&
        (start == null || end == null || start == end)) {
      setState(
        () => _error = _t(
          'Choose different start and end times.',
          'अलग-अलग शुरू और समाप्ति समय चुनें।',
        ),
      );
      return;
    }
    if (original == null && _properties.isEmpty) {
      setState(
        () => _error = _t(
          'Select at least one flat or property.',
          'कम से कम एक फ़्लैट या प्रॉपर्टी चुनें।',
        ),
      );
      return;
    }
    final previousIds = {
      for (final property in original?.properties ?? <MaidProperty>[])
        property.id,
    };
    final selectedIds = {for (final property in _properties) property.id};
    final added = selectedIds.difference(previousIds);
    final removed = previousIds.difference(selectedIds);
    final changes = {
      'addFlatIds': added.toList(),
      'removeFlatIds': removed.toList(),
    };

    FocusScope.of(context).unfocus();
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      if (widget.propertiesOnly) {
        if (added.isNotEmpty || removed.isNotEmpty) {
          await widget.api.updateProperties(original!.id, changes);
        }
      } else {
        if (photo != null) {
          _uploadedPhotoId ??= await AppServices.instance.media.upload(
            photo,
            purpose: UploadPurpose.domesticHelp,
          );
        }
        final name = _name.text.trim();
        final mobile = _mobile.text.trim();
        final workType = _workType.text.trim();
        final startTime = _toWire(start!);
        final endTime = _toWire(end!);
        final profile = <String, dynamic>{
          if (name != original?.name) 'name': name,
          if (mobile != IndianMobile.tenDigits(original?.mobile))
            'mobile': mobile,
          if (workType != original?.workType) 'workType': workType,
          if (_uploadedPhotoId != null)
            'photoFileId': _uploadedPhotoId
          else if (_removePhoto && original?.photoFileId != null)
            'photoFileId': null,
          if (startTime != original?.startTime || endTime != original?.endTime)
            'workingHours': {'start': startTime, 'end': endTime},
        };
        if (original == null) {
          await widget.api.create(profile, selectedIds);
        } else {
          if (added.isNotEmpty || removed.isNotEmpty) {
            profile['properties'] = changes;
          }
          if (profile.isNotEmpty) await widget.api.update(original.id, profile);
        }
      }
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      if (mounted) setState(() => _error = '$error');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final maid = widget.maid;
    final photo = _photo;
    final colors = Theme.of(context).colorScheme;
    final title = maid == null
        ? _t('Add Daily Help', 'डेली हेल्प जोड़ें')
        : widget.propertiesOnly
        ? _t('Edit properties', 'प्रॉपर्टी बदलें')
        : _t('Edit Daily Help', 'डेली हेल्प बदलें');
    final savedPhoto = _removePhoto ? null : maid?.photoFileId;
    return PopScope(
      canPop: !_saving,
      child: Scaffold(
        appBar: AppBar(title: Text(title)),
        body: SafeArea(
          top: false,
          child: Form(
            key: _form,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
              children: [
                if (widget.propertiesOnly)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 16),
                    child: Text(
                      maid!.name,
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  )
                else ...[
                  Row(
                    children: [
                      if (photo == null)
                        MaidAvatar(photoFileId: savedPhoto, size: 64)
                      else
                        ClipRRect(
                          borderRadius: BorderRadius.circular(12),
                          child: Image.memory(
                            photo.bytes,
                            width: 64,
                            height: 64,
                            fit: BoxFit.cover,
                          ),
                        ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Wrap(
                          spacing: 8,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            OutlinedButton.icon(
                              onPressed: _locked ? null : _pickPhoto,
                              icon: const Icon(Icons.add_a_photo_outlined),
                              label: Text(
                                photo == null && savedPhoto == null
                                    ? _t(
                                        'Add photo (optional)',
                                        'फ़ोटो जोड़ें (वैकल्पिक)',
                                      )
                                    : _t('Change photo', 'फ़ोटो बदलें'),
                              ),
                            ),
                            if (photo != null || savedPhoto != null)
                              TextButton(
                                onPressed: _locked
                                    ? null
                                    : () => setState(() {
                                        _photo = null;
                                        _uploadedPhotoId = null;
                                        _removePhoto = true;
                                      }),
                                child: Text(_t('Remove', 'हटाएँ')),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 20),
                  TextFormField(
                    controller: _name,
                    enabled: !_locked,
                    textCapitalization: TextCapitalization.words,
                    textInputAction: TextInputAction.next,
                    maxLength: 120,
                    decoration: InputDecoration(
                      labelText: _t('Full name', 'पूरा नाम'),
                      counterText: '',
                      border: const OutlineInputBorder(),
                    ),
                    validator: (value) => (value ?? '').trim().length < 2
                        ? _t('Enter a name.', 'नाम दर्ज करें।')
                        : null,
                  ),
                  const SizedBox(height: 14),
                  TextFormField(
                    controller: _mobile,
                    enabled: !_locked,
                    keyboardType: TextInputType.number,
                    inputFormatters: IndianMobile.inputFormatters,
                    textInputAction: TextInputAction.next,
                    maxLength: 10,
                    decoration: InputDecoration(
                      labelText: _t('Mobile number', 'मोबाइल नंबर'),
                      hintText: _t('10 digits', '10 अंक'),
                      counterText: '',
                      border: const OutlineInputBorder(),
                    ),
                    validator: (value) =>
                        IndianMobile.validate(value, hindi: widget.hindi),
                  ),
                  const SizedBox(height: 14),
                  TextFormField(
                    controller: _workType,
                    enabled: !_locked,
                    textCapitalization: TextCapitalization.sentences,
                    maxLength: 80,
                    decoration: InputDecoration(
                      labelText: _t('Work type', 'काम का प्रकार'),
                      hintText: _t(
                        'Cleaning, cooking, gardening…',
                        'सफ़ाई, खाना बनाना, बागवानी…',
                      ),
                      counterText: '',
                      border: const OutlineInputBorder(),
                    ),
                    validator: (value) => (value ?? '').trim().length < 2
                        ? _t(
                            'Enter the type of work.',
                            'काम का प्रकार दर्ज करें।',
                          )
                        : null,
                  ),
                  const SizedBox(height: 20),
                  Text(
                    _t('Working hours', 'काम का समय'),
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 10,
                    runSpacing: 8,
                    children: [
                      OutlinedButton.icon(
                        onPressed: _locked
                            ? null
                            : () => _pickTime(start: true),
                        icon: const Icon(Icons.schedule_outlined),
                        label: Text(
                          _start?.format(context) ??
                              _t('Start time', 'शुरू होने का समय'),
                        ),
                      ),
                      OutlinedButton.icon(
                        onPressed: _locked
                            ? null
                            : () => _pickTime(start: false),
                        icon: const Icon(Icons.schedule_outlined),
                        label: Text(
                          _end?.format(context) ??
                              _t('End time', 'समाप्ति समय'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 20),
                ],
                Text(
                  _t('Associated properties', 'जुड़ी हुई प्रॉपर्टी'),
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                const SizedBox(height: 8),
                if (_properties.isNotEmpty) ...[
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      for (final property in _properties)
                        InputChip(
                          label: Text(property.label),
                          onDeleted: _locked
                              ? null
                              : () => setState(
                                  () => _properties.remove(property),
                                ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                ],
                OutlinedButton.icon(
                  onPressed: _locked ? null : _pickProperties,
                  icon: const Icon(Icons.apartment_outlined),
                  label: Text(_t('Select properties', 'प्रॉपर्टी चुनें')),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 12),
                  Semantics(
                    liveRegion: true,
                    child: Text(_error!, style: TextStyle(color: colors.error)),
                  ),
                ],
                const SizedBox(height: 18),
                FilledButton(
                  onPressed: _locked ? null : _save,
                  child: Text(
                    _saving
                        ? _t('Saving…', 'सेव हो रहा है…')
                        : _t('Save', 'सेव करें'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PropertyPicker extends StatefulWidget {
  const _PropertyPicker({
    required this.properties,
    required this.selected,
    required this.translate,
  });

  final List<MaidProperty> properties;
  final List<MaidProperty> selected;
  final String Function(String, String) translate;

  @override
  State<_PropertyPicker> createState() => _PropertyPickerState();
}

class _PropertyPickerState extends State<_PropertyPicker> {
  late final _selected = {for (final p in widget.selected) p.id: p};
  late final _options = {
    for (final p in widget.properties) p.id: p,
    for (final p in widget.selected) p.id: p,
  }.values.toList();
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final t = widget.translate;
    final options = _options
        .where((p) => p.label.toLowerCase().contains(_query))
        .toList();
    return AnimatedPadding(
      duration: const Duration(milliseconds: 150),
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: FractionallySizedBox(
        heightFactor: .82,
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  decoration: InputDecoration(
                    prefixIcon: const Icon(Icons.search),
                    labelText: t('Search properties', 'प्रॉपर्टी खोजें'),
                    border: const OutlineInputBorder(),
                  ),
                  onChanged: (value) =>
                      setState(() => _query = value.trim().toLowerCase()),
                ),
                const SizedBox(height: 8),
                Expanded(
                  child: options.isEmpty
                      ? Center(
                          child: Text(
                            t('No properties found', 'कोई प्रॉपर्टी नहीं मिली'),
                          ),
                        )
                      : ListView.builder(
                          itemCount: options.length,
                          itemBuilder: (context, index) {
                            final property = options[index];
                            return CheckboxListTile(
                              title: Text(property.label),
                              value: _selected.containsKey(property.id),
                              onChanged: (checked) => setState(() {
                                if (checked ?? false) {
                                  _selected[property.id] = property;
                                } else {
                                  _selected.remove(property.id);
                                }
                              }),
                            );
                          },
                        ),
                ),
                const SizedBox(height: 8),
                FilledButton(
                  onPressed: () =>
                      Navigator.pop(context, _selected.values.toList()),
                  child: Text(t('Done', 'हो गया')),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

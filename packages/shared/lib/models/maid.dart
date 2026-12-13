import 'json.dart';

class MaidProperty {
  const MaidProperty(this.id, this.label);

  factory MaidProperty.fromJson(Map<String, dynamic> json) => MaidProperty(
    reqString(json['flatId'], field: 'flatId'),
    reqString(json['flatLabel'], field: 'flatLabel'),
  );

  final String id;
  final String label;
}

class MaidProfile {
  const MaidProfile({
    required this.id,
    required this.name,
    required this.workType,
    required this.status,
    this.mobile,
    this.photoFileId,
    this.startTime,
    this.endTime,
    this.properties = const [],
  });

  factory MaidProfile.fromJson(Map<String, dynamic> json) {
    final hours = asMap(json['workingHours']);
    return MaidProfile(
      id: reqString(json['id'], field: 'id'),
      name: reqString(json['name'], field: 'name'),
      workType: reqString(json['workType'], field: 'workType'),
      status: reqString(json['status'], field: 'status'),
      mobile: asStringOrNull(json['mobile']),
      photoFileId: asStringOrNull(json['photoFileId']),
      startTime: asStringOrNull(hours['start']),
      endTime: asStringOrNull(hours['end']),
      properties: asMapList(json['flats']).map(MaidProperty.fromJson).toList(),
    );
  }

  final String id;
  final String name;
  final String workType;
  final String status;

  /// Registered 10-digit mobile number (older records may have none).
  final String? mobile;
  final String? photoFileId;
  final String? startTime;
  final String? endTime;
  final List<MaidProperty> properties;

  bool matches(String query) =>
      name.toLowerCase().contains(query) ||
      workType.toLowerCase().contains(query) ||
      (mobile ?? '').contains(query) ||
      properties.any(
        (property) => property.label.toLowerCase().contains(query),
      );
}

class MaidRoster {
  const MaidRoster({required this.maids, required this.today});

  final List<MaidProfile> maids;
  final DateTime today;
}

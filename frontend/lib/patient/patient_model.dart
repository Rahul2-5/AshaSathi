import 'dart:convert';

class Patient {
  final int? id; // server ID (nullable for offline-only)
  final String uuid; // GLOBAL ID (critical)
  final String name;
  final String gender;
  // SQLite's existing non-null age column needs a distinct value for missing
  // data. Never render or send this value as an actual age (zero is valid).
  static const unknownAge = -1;
  final int age;
  bool get hasKnownAge => age >= 0;
  final String dateOfBirth;
  final String address;
  final String phoneNumber;
  final String description;
  final String caste;
  final bool isPregnant;
  final int? monthsOfPregnancy;
  final String expectedDeliveryDate;
  final bool declinedHealthInfo;
  final Map<String, bool> diseases;
  final String? photoPath;
  final int?
  updatedAt; // timestamp for sorting recent patients (millisecondsSinceEpoch)

  // Exact server-issued concurrency token, separate from the local sort clock.
  final String? serverVersion;

  Patient({
    this.id,
    required this.uuid,
    required this.name,
    required this.gender,
    required this.age,
    required this.dateOfBirth,
    required this.address,
    required this.phoneNumber,
    this.description = '',
    this.caste = '',
    this.isPregnant = false,
    this.monthsOfPregnancy,
    this.expectedDeliveryDate = '',
    this.declinedHealthInfo = false,
    this.diseases = const {},
    this.photoPath,
    this.updatedAt,
    this.serverVersion,
  });

  static Map<String, bool> _parseDiseases(dynamic value) {
    if (value is Map) {
      return value.map((key, dynamic entry) {
        return MapEntry(key.toString(), entry == true);
      });
    }

    if (value is String && value.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(value);
        if (decoded is Map) {
          return decoded.map((key, dynamic entry) {
            return MapEntry(key.toString(), entry == true);
          });
        }
      } catch (_) {}
    }

    return const {};
  }

  List<String> get activeDiseaseLabels {
    return diseases.entries
        .where((entry) => entry.value)
        .map((entry) => entry.key)
        .toList();
  }

  static int? _integer(Object? value) => value is int
      ? value
      : value is String
      ? int.tryParse(value.trim())
      : null;

  static int? _timestamp(Object? value) =>
      _integer(value) ??
      (value is String
          ? DateTime.tryParse(value)?.millisecondsSinceEpoch
          : null);

  static String _text(Object? value) => value is String ? value : '';

  static String? wireVersion(Object? value) =>
      value is String && value.isNotEmpty ? value : null;

  factory Patient.fromJson(Map<String, dynamic> json) =>
      Patient._read(json, wireVersion(json['updatedAt']));

  static Patient _read(Map<String, dynamic> json, String? version) {
    final rawId = _integer(json['id']);
    final id = rawId != null && rawId > 0 ? rawId : null;
    final uuid = [
      _text(json['uuid']).trim(),
      _text(json['clientTempId']).trim(),
      if (id != null) id.toString(),
    ].where((s) => s.isNotEmpty).firstOrNull;
    final name = _text(json['patientName']).trim();
    if (uuid == null || name.isEmpty) {
      throw const FormatException('Patient record lacks identity or name');
    }
    final age = _integer(json['age']);
    return Patient(
      id: id,
      uuid: uuid,
      name: name,
      gender: _text(json['gender']),
      age: age != null && age >= 0 ? age : unknownAge,
      dateOfBirth: _text(json['dateOfBirth']),
      address: _text(json['address']),
      phoneNumber: _text(json['phoneNumber']),
      description: _text(json['description']),
      caste: _text(json['caste']),
      isPregnant: json['isPregnant'] == true,
      monthsOfPregnancy: _integer(json['monthsOfPregnancy']),
      expectedDeliveryDate: _text(json['expectedDeliveryDate']),
      declinedHealthInfo: json['declinedHealthInfo'] == true,
      diseases: _parseDiseases(json['diseases']),
      photoPath: json['photoPath'] is String
          ? json['photoPath'] as String
          : null,
      updatedAt: _timestamp(json['updatedAt']),
      serverVersion: version,
    );
  }

  factory Patient.fromOffline(Map<String, dynamic> map) => Patient._read({
    ...map,
    'id': map['serverId'],
    'patientName': map['name'],
    'isPregnant': map['isPregnant'] == true || map['isPregnant'] == 1,
    'declinedHealthInfo':
        map['declinedHealthInfo'] == true || map['declinedHealthInfo'] == 1,
  }, wireVersion(map['serverVersion']));
}

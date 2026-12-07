class HandleRow {
  HandleRow({
    required this.id,
    required this.platform,
    required this.handle,
    required this.status,
  });
  final String id;
  final String platform;
  final String handle;
  final String status;

  factory HandleRow.fromJson(Map<String, dynamic> json) => HandleRow(
    id: json['id'] as String,
    platform: json['platform'] as String,
    handle: json['handle'] as String,
    status: json['status'] as String,
  );
}

class LookupResult {
  LookupResult({
    required this.status,
    this.handle,
    this.rank,
    this.rating,
    this.maxRating,
    this.solvedCount,
    this.tagDistribution = const [],
    this.ratingHistory = const [],
    this.cached = false,
    this.age = 0,
    this.retryAfterS,
  });
  final String status;
  final String? handle;
  final String? rank;
  final int? rating;
  final int? maxRating;
  final int? solvedCount;
  final List<Map<String, dynamic>> tagDistribution;
  final List<Map<String, dynamic>> ratingHistory;
  final bool cached;
  final int age;
  final int? retryAfterS;

  factory LookupResult.fromJson(Map<String, dynamic> json) => LookupResult(
    status: json['status'] as String,
    handle: json['handle'] as String?,
    rank: json['rank'] as String?,
    rating: json['rating'] as int?,
    maxRating: json['maxRating'] as int?,
    solvedCount: json['solvedCount'] as int?,
    tagDistribution: (json['tagDistribution'] as List<dynamic>?)
        ?.map((item) => Map<String, dynamic>.from(item as Map))
        .toList() ?? const [],
    ratingHistory: (json['ratingHistory'] as List<dynamic>?)
        ?.map((item) => Map<String, dynamic>.from(item as Map))
        .toList() ?? const [],
    cached: json['cached'] == true,
    age: json['age'] as int? ?? 0,
    retryAfterS: json['retry_after_s'] as int?,
  );
}

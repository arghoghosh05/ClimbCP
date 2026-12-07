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
    tagDistribution:
        (json['tagDistribution'] as List<dynamic>?)
            ?.map((item) => Map<String, dynamic>.from(item as Map))
            .toList() ??
        const [],
    ratingHistory:
        (json['ratingHistory'] as List<dynamic>?)
            ?.map((item) => Map<String, dynamic>.from(item as Map))
            .toList() ??
        const [],
    cached: json['cached'] == true,
    age: json['age'] as int? ?? 0,
    retryAfterS: json['retry_after_s'] as int?,
  );
}

class TodayLadderRow {
  const TodayLadderRow({
    required this.slot,
    required this.status,
    required this.problemKey,
    required this.problemName,
    required this.problemIndex,
    required this.rating,
    required this.targetTag,
    required this.tag2,
    required this.justification,
    required this.justificationSource,
    this.solvedAtLocal,
  });

  final int slot;
  final String status;
  final String? problemKey;
  final String? problemName;
  final String? problemIndex;
  final int? rating;
  final String? targetTag;
  final String? tag2;
  final String? justification;
  final String? justificationSource;
  final String? solvedAtLocal;
}

class TodayTagScore {
  const TodayTagScore({
    required this.tag,
    required this.status,
    required this.attempts,
    required this.solved,
    required this.acRate,
    required this.weakness,
    required this.wa,
    required this.tle,
    required this.mle,
    required this.re,
    required this.friction14,
  });

  final String tag;
  final String status;
  final int attempts;
  final int solved;
  final double? acRate;
  final double? weakness;
  final int wa;
  final int tle;
  final int mle;
  final int re;
  final int friction14;
}

class TodaySnapshot {
  const TodaySnapshot({
    required this.localDate,
    required this.timeZone,
    required this.solvedToday,
    required this.streak,
    required this.streakLongest,
    required this.ladderSolved,
    required this.ladderTotal,
    required this.nextLocalMidnight,
    required this.lastSyncedAt,
    required this.lastError,
    required this.syncQueued,
    required this.syncJobStatus,
    required this.ladderMode,
    required this.ladder,
    required this.tagScores,
    required this.unexploredTags,
    required this.timeToAcSeconds,
  });

  final String localDate;
  final String timeZone;
  final int solvedToday;
  final int streak;
  final int streakLongest;
  final int ladderSolved;
  final int ladderTotal;
  final DateTime? nextLocalMidnight;
  final DateTime? lastSyncedAt;
  final String? lastError;
  final bool syncQueued;
  final String? syncJobStatus;
  final String ladderMode;
  final List<TodayLadderRow> ladder;
  final List<TodayTagScore> tagScores;
  final List<String> unexploredTags;
  final List<int> timeToAcSeconds;
}

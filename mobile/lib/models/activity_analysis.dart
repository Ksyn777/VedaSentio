/// A completed observation window, not a medical assessment.
class ActivityWindow {
  const ActivityWindow({
    required this.startEpoch,
    required this.endEpoch,
    required this.status,
    required this.reason,
    required this.trainingSamples,
    this.observedCount,
    this.longestGapSeconds,
    this.expectedCountLow,
    this.expectedCountHigh,
    this.expectedGapHighSeconds,
  });

  final int startEpoch;
  final int endEpoch;
  final String status;
  final String reason;
  final int trainingSamples;
  final int? observedCount;
  final int? longestGapSeconds;
  final int? expectedCountLow;
  final int? expectedCountHigh;
  final int? expectedGapHighSeconds;

  factory ActivityWindow.fromJson(Map<String, dynamic> json) {
    int number(String key, {int max = 8640000000000}) {
      final value = json[key];
      if (value is! int || value < 0 || value > max) {
        throw const FormatException('Invalid activity number.');
      }
      return value;
    }

    int? optional(String key, {int max = 2147483647}) =>
        json[key] == null ? null : number(key, max: max);

    final start = number('window_start_epoch');
    final end = number('window_end_epoch');
    final status = json['status'];
    final reason = json['reason'];
    const reasons = {
      'unknown': {'incomplete_observation', 'no_completed_observation'},
      'learning': {'insufficient_history'},
      'normal': {'within_profile'},
      'anomaly': {'low_activity', 'high_activity', 'long_gap'},
    };
    if (start % 3600 != 0 ||
        end != start + 3600 ||
        status is! String ||
        reason is! String ||
        !(reasons[status]?.contains(reason) ?? false) ||
        json['model'] != 'hourly_quantiles_v1') {
      throw const FormatException('Invalid activity window.');
    }
    final samples = number('training_samples', max: 28);
    final observed = optional('observed_count');
    final gap = optional('longest_gap_seconds', max: 3600);
    final low = optional('expected_count_low');
    final high = optional('expected_count_high');
    final gapHigh = optional('expected_gap_high_seconds', max: 3600);
    final evaluated = status == 'normal' || status == 'anomaly';
    if ((status == 'unknown' && (observed != null || gap != null)) ||
        (status != 'unknown' && (observed == null || gap == null)) ||
        (evaluated &&
            (samples < 7 || low == null || high == null ||
                gapHigh == null || low > high)) ||
        (!evaluated && (low != null || high != null || gapHigh != null)) ||
        (status == 'learning' && samples >= 7)) {
      throw const FormatException('Inconsistent activity window.');
    }
    return ActivityWindow(
      startEpoch: start,
      endEpoch: end,
      status: status,
      reason: reason,
      trainingSamples: samples,
      observedCount: observed,
      longestGapSeconds: gap,
      expectedCountLow: low,
      expectedCountHigh: high,
      expectedGapHighSeconds: gapHigh,
    );
  }
}

class ActivityAnalysisData {
  ActivityAnalysisData({
    required this.homeId,
    required this.latest,
    required List<ActivityWindow> history,
  }) : history = List.unmodifiable(history);

  final String homeId;
  final ActivityWindow latest;
  final List<ActivityWindow> history;

  factory ActivityAnalysisData.fromJson(
    Map<String, dynamic> json,
    String expectedHomeId,
  ) {
    final rawLatest = json['latest'];
    final rawHistory = json['history'];
    if (json['home_id'] != expectedHomeId ||
        rawLatest is! Map<String, dynamic> ||
        rawHistory is! List ||
        rawHistory.length > 24) {
      throw const FormatException('Invalid activity response.');
    }
    final latest = ActivityWindow.fromJson(rawLatest);
    final history = <ActivityWindow>[];
    for (final item in rawHistory) {
      if (item is! Map<String, dynamic>) {
        throw const FormatException('Invalid activity history.');
      }
      final window = ActivityWindow.fromJson(item);
      if (window.startEpoch > latest.startEpoch ||
          (history.isNotEmpty &&
              history.last.startEpoch <= window.startEpoch)) {
        throw const FormatException('Invalid activity history order.');
      }
      history.add(window);
    }
    return ActivityAnalysisData(
      homeId: expectedHomeId,
      latest: latest,
      history: history,
    );
  }
}

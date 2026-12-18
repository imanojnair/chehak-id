enum ScheduleType { untilStopped, sunriseSunset, fixedPeriod }

enum SolarEvent { sunrise, sunset }

class ScheduleConfig {
  final String sessionName;
  final String observerName;
  final ScheduleType scheduleType;
  final int cycleDurationSeconds;
  final int restDurationSeconds;
  final SolarEvent startSolarEvent;
  final int startOffsetMinutes; // negative = before event, positive = after
  final SolarEvent endSolarEvent;
  final int endOffsetMinutes;
  final DateTime? fixedStart;
  final DateTime? fixedEnd;
  final bool autoUploadWebdav;
  final DateTime? lastRunAt;
  final String? lastStatus;

  const ScheduleConfig({
    this.sessionName = 'Scheduled Monitoring',
    this.observerName = 'Field Observer',
    this.scheduleType = ScheduleType.untilStopped,
    this.cycleDurationSeconds = 300, // 5 min default
    this.restDurationSeconds = 300, // 5 min default
    this.startSolarEvent = SolarEvent.sunrise,
    this.startOffsetMinutes = -30,
    this.endSolarEvent = SolarEvent.sunset,
    this.endOffsetMinutes = 30,
    this.fixedStart,
    this.fixedEnd,
    this.autoUploadWebdav = true,
    this.lastRunAt,
    this.lastStatus,
  });

  ScheduleConfig copyWith({
    String? sessionName,
    String? observerName,
    ScheduleType? scheduleType,
    int? cycleDurationSeconds,
    int? restDurationSeconds,
    SolarEvent? startSolarEvent,
    int? startOffsetMinutes,
    SolarEvent? endSolarEvent,
    int? endOffsetMinutes,
    DateTime? fixedStart,
    DateTime? fixedEnd,
    bool? autoUploadWebdav,
    DateTime? lastRunAt,
    String? lastStatus,
  }) {
    return ScheduleConfig(
      sessionName: sessionName ?? this.sessionName,
      observerName: observerName ?? this.observerName,
      scheduleType: scheduleType ?? this.scheduleType,
      cycleDurationSeconds: cycleDurationSeconds ?? this.cycleDurationSeconds,
      restDurationSeconds: restDurationSeconds ?? this.restDurationSeconds,
      startSolarEvent: startSolarEvent ?? this.startSolarEvent,
      startOffsetMinutes: startOffsetMinutes ?? this.startOffsetMinutes,
      endSolarEvent: endSolarEvent ?? this.endSolarEvent,
      endOffsetMinutes: endOffsetMinutes ?? this.endOffsetMinutes,
      fixedStart: fixedStart ?? this.fixedStart,
      fixedEnd: fixedEnd ?? this.fixedEnd,
      autoUploadWebdav: autoUploadWebdav ?? this.autoUploadWebdav,
      lastRunAt: lastRunAt ?? this.lastRunAt,
      lastStatus: lastStatus ?? this.lastStatus,
    );
  }
}

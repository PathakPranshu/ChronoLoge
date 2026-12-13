// Table and column names live here to prevent spelling mistakes in SQL.
abstract final class DatabaseConstants {
  static const version = 19;
}

abstract final class DiarySettingsKeys {
  static const automaticTracking = 'automatic_tracking_enabled';
  static const mode = 'diary_mode';
  static const reviewedVenuePrompts = 'reviewed_venue_prompts_enabled';
  static const landmarkRecognition = 'landmark_recognition_enabled';
  static const tripMotionStart = 'trip_motion_start';
  static const cyclingDetection = 'cycling_detection_enabled';
  static const demoMode = 'demo_mode_enabled';
  static const newsInterests = 'news_interests';

  static String automaticSummaryStart(String userId) =>
      'automatic_summary_start_$userId';
}

abstract final class DiaryEntriesTable {
  static const name = 'diary_entries';
  static const date = 'date';
  static const title = 'title';
  static const textData = 'text_data';
  static const richText = 'rich_text';
  static const mood = 'mood';
  static const createdAt = 'created_at';
  static const updatedAt = 'updated_at';
  static const deletedAt = 'deleted_at';
  static const summaryClaimedAt = 'summary_claimed_at';
  static const summaryGeneratedAt = 'summary_generated_at';
}

// Media belongs to a diary summary or to one timeline item.
abstract final class DiaryMediaTable {
  static const name = 'diary_media';
  static const id = 'id';
  static const entryDate = 'entry_date';
  static const timelineItemId = 'timeline_item_id';
  static const mediaLocation = 'media_location';
  static const mediaType = 'media_type';
  static const sortOrder = 'sort_order';

  static const imageType = 'image';
  static const voiceMemoType = 'voice_memo';
}

abstract final class DiaryTimelineItemsTable {
  static const name = 'diary_timeline_items';
  static const id = 'id';
  static const entryDate = 'entry_date';
  static const occurredAt = 'occurred_at';
  static const textData = 'text_data';
  // What the user wrote on an automatic item; text_data stays automatic.
  static const userNote = 'user_note';
  static const mood = 'mood';
  static const source = 'source';
  static const eventType = 'event_type';
  static const locationSnapshotId = 'location_snapshot_id';
  static const placeId = 'place_id';
  static const visitId = 'visit_id';
  static const tripId = 'trip_id';
  static const weatherSnapshotId = 'weather_snapshot_id';
  static const confidence = 'confidence';

  static const locationChangeEvent = 'location_change';
}

// These snapshots keep historic diary locations after raw samples are deleted.
abstract final class LocationSnapshotsTable {
  static const name = 'location_snapshots';
  static const id = 'id';
  static const recordedAt = 'recorded_at';
  static const latitude = 'latitude';
  static const longitude = 'longitude';
  static const locationLabel = 'location_label';
  static const neighbourhood = 'neighbourhood';
  static const accuracyMetres = 'accuracy_m';
  static const googlePlaceId = 'google_place_id';
}

// These raw samples are temporary and help detect visits and trips.
abstract final class LocationSamplesTable {
  static const name = 'location_samples';
  static const id = 'id';
  static const recordedAt = 'recorded_at';
  static const latitude = 'latitude';
  static const longitude = 'longitude';
  static const accuracyMetres = 'accuracy_metres';
  static const speedMetresSecond = 'speed_metres_second';
}

abstract final class PlacesTable {
  static const name = 'places';
  static const id = 'id';
  static const nameColumn = 'name';
  static const latitude = 'latitude';
  static const longitude = 'longitude';
  static const radiusMetres = 'radius_metres';
  static const category = 'category';
  static const isUserNamed = 'is_user_named';
  static const firstVisitedAt = 'first_visited_at';
  static const lastVisitedAt = 'last_visited_at';
  static const visitCount = 'visit_count';
  static const isConfirmed = 'is_confirmed';
  static const isIgnored = 'is_ignored';

  /// The stay's name from Google or the area (a Neighbourhood as JSON).
  static const neighbourhood = 'neighbourhood';

  /// The address of a place the user saved from a Google search.
  static const address = 'address';
}

abstract final class VisitsTable {
  static const name = 'visits';
  static const id = 'id';
  static const placeId = 'place_id';
  static const arrivedAt = 'arrived_at';
  static const departedAt = 'departed_at';
  static const latitude = 'latitude';
  static const longitude = 'longitude';
  static const confidence = 'confidence';
  static const isFirstVisit = 'is_first_visit';
}

abstract final class TripsTable {
  static const name = 'trips';
  static const id = 'id';
  static const startedAt = 'started_at';
  static const endedAt = 'ended_at';
  static const startVisitId = 'start_visit_id';
  static const endVisitId = 'end_visit_id';
  static const transportMode = 'transport_mode';
  static const distanceMetres = 'distance_metres';
  static const confidence = 'confidence';
}

abstract final class WeatherSnapshotsTable {
  static const name = 'weather_snapshots';
  static const id = 'id';
  static const observedAt = 'observed_at';
  static const retrievedAt = 'retrieved_at';
  static const latitude = 'latitude';
  static const longitude = 'longitude';
  static const temperatureCelsius = 'temperature_celsius';
  static const apparentTemperatureCelsius = 'apparent_temperature_celsius';
  static const precipitationMm = 'precipitation_mm';
  static const cloudCoverPercent = 'cloud_cover_percent';
  static const windSpeedKph = 'wind_speed_kph';
  static const weatherCode = 'weather_code';
  static const weatherLabel = 'weather_label';
  static const provider = 'provider';
  static const isHistorical = 'is_historical';
}

abstract final class MemoryPromptsTable {
  static const name = 'memory_prompts';
  static const id = 'id';
  static const visitId = 'visit_id';
  static const timelineItemId = 'timeline_item_id';
  static const promptType = 'prompt_type';
  static const createdAt = 'created_at';
  static const shownAt = 'shown_at';
  static const respondedAt = 'responded_at';
  static const status = 'status';
}

abstract final class SettingsTable {
  static const name = 'settings';
  static const setting = 'setting';
  static const value = 'value';
}

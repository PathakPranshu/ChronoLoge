const landmarkTypes = [
  "tourist_attraction",
  "castle",
  "cultural_landmark",
  "historical_landmark",
  "historical_place",
  "monument",
];
const venueTypes = ["cafe", "restaurant", "museum", "art_gallery", ...landmarkTypes];
const maxAccuracyMetres = 35;
const venueDistanceMetres = 35;
const landmarkDistanceMetres = 75;
// Include nearby competitors past the match limit so they can still make a match ambiguous.
const searchRadiusMetres = landmarkDistanceMetres + maxAccuracyMetres;

function isUsableFix({ latitude, longitude, accuracyMetres }) {
  return [latitude, longitude, accuracyMetres].every(Number.isFinite) &&
    Math.abs(latitude) <= 90 && Math.abs(longitude) <= 180 &&
    accuracyMetres > 0 && accuracyMetres <= maxAccuracyMetres;
}

function nearbySearchBody(fix, includedPrimaryTypes) {
  return {
    includedPrimaryTypes,
    rankPreference: "DISTANCE",
    maxResultCount: 10,
    locationRestriction: {
      circle: {
        center: { latitude: fix.latitude, longitude: fix.longitude },
        radius: searchRadiusMetres,
      },
    },
  };
}

function distanceMetres(from, to) {
  const radians = Math.PI / 180;
  const latitude = (to.latitude - from.latitude) * radians;
  const longitude = (to.longitude - from.longitude) * radians;
  const halfChord = Math.sin(latitude / 2) ** 2 +
    Math.cos(from.latitude * radians) * Math.cos(to.latitude * radians) *
    Math.sin(longitude / 2) ** 2;
  return 12742000 * Math.asin(Math.min(1, Math.sqrt(halfChord)));
}

function nearestVenues(fix, places) {
  return places
    .filter((place) => Number.isFinite(place.location?.latitude) &&
      Number.isFinite(place.location?.longitude))
    .map((place) => ({ place, distance: distanceMetres(fix, place.location) }))
    .sort((a, b) => a.distance - b.distance);
}

function matchReviewedVenue(fix, places) {
  const [nearest, next] = nearestVenues(fix, places);
  if (!nearest) return { placeId: null, outcome: "no_candidates", primaryType: null };

  const primaryType = venueTypes.includes(nearest.place.primaryType)
    ? nearest.place.primaryType
    : null;
  const distanceLimit = landmarkTypes.includes(primaryType)
    ? landmarkDistanceMetres
    : venueDistanceMetres;
  if (nearest.distance > distanceLimit) {
    return { placeId: null, outcome: "too_far", primaryType };
  }
  if (next && next.distance - nearest.distance < Math.max(15, fix.accuracyMetres)) {
    return { placeId: null, outcome: "ambiguous", primaryType };
  }
  // Decide which venue the stop matches before considering its review count.
  if (!nearest.place.id || (nearest.place.userRatingCount ?? 0) < 5) {
    return { placeId: null, outcome: "insufficient_place_details", primaryType };
  }
  return { placeId: nearest.place.id, outcome: "matched", primaryType };
}

module.exports = {
  isUsableFix,
  landmarkTypes,
  matchReviewedVenue,
  nearestVenues,
  nearbySearchBody,
  venueTypes,
};

const { nearestVenues } = require("./match-reviewed-venue");

// Fixes less precise than this can't tell neighbouring shops apart.
const maxAccuracyMetres = 75;
// A shop or café counts only when the user is practically at its pin.
const smallPlaceMetres = 40;
// Large sites (campuses, malls, government buildings, parks, landmarks) can
// have their pin far from where the user actually is on the grounds.
const largePlaceMetres = 150;
const searchRadiusMetres = largePlaceMetres;

const largePlaceTypes = new Set([
  "airport", "amusement_park", "aquarium", "botanical_garden", "castle",
  "church", "city_hall", "convention_center", "courthouse",
  "cultural_landmark", "embassy", "event_venue", "garden",
  "government_office", "hindu_temple", "historical_landmark",
  "historical_place", "hospital", "local_government_office", "monument",
  "mosque", "museum", "national_park", "park", "place_of_worship",
  "primary_school", "school", "secondary_school", "shopping_mall",
  "stadium", "synagogue", "tourist_attraction", "train_station",
  "university", "zoo",
]);

// Places that are never what someone means by "where I was".
const excludedPrimaryTypes = ["atm", "bus_stop", "parking", "taxi_stand"];

function isUsableNamingFix({ latitude, longitude, accuracyMetres }) {
  return [latitude, longitude, accuracyMetres].every(Number.isFinite) &&
    Math.abs(latitude) <= 90 && Math.abs(longitude) <= 180 &&
    accuracyMetres > 0 && accuracyMetres <= maxAccuracyMetres;
}

function namingSearchBody(fix) {
  return {
    excludedPrimaryTypes,
    rankPreference: "DISTANCE",
    maxResultCount: 20,
    locationRestriction: {
      circle: {
        center: { latitude: fix.latitude, longitude: fix.longitude },
        radius: searchRadiusMetres,
      },
    },
  };
}

function displayName(place) {
  const name = place.displayName?.text;
  return typeof name === "string" ? name.trim().slice(0, 120) : "";
}

// Picks the one named place the user is clearly at, or none. The nearest
// place wins when nothing else is about as close; when several are, the one
// far more people know (by review count) wins, e.g. a landmark building over
// the small offices inside it.
function matchNamedPlace(fix, places) {
  const candidates = nearestVenues(fix, places).filter(({ place, distance }) =>
    displayName(place).length > 0 &&
    distance <= (largePlaceTypes.has(place.primaryType) ? largePlaceMetres : smallPlaceMetres));
  const [nearest] = candidates;
  if (!nearest) return null;

  const gap = Math.max(15, fix.accuracyMetres);
  const close = candidates.filter(({ distance }) => distance - nearest.distance < gap);
  let chosen = close.length === 1 ? nearest : null;
  if (!chosen) {
    const [best, next] = [...close].sort((a, b) =>
      (b.place.userRatingCount ?? 0) - (a.place.userRatingCount ?? 0));
    const bestCount = best.place.userRatingCount ?? 0;
    if (bestCount >= 50 && bestCount >= 3 * (next.place.userRatingCount ?? 0)) chosen = best;
  }
  if (!chosen) return null;

  const text = (value, length) => typeof value === "string" ? value.trim().slice(0, length) : null;
  return {
    name: displayName(chosen.place),
    primaryType: text(chosen.place.primaryType, 60),
    typeLabel: text(chosen.place.primaryTypeDisplayName?.text, 60),
    // Google's own one-line description; only well-known places have one.
    summary: text(chosen.place.editorialSummary?.text, 300),
    large: largePlaceTypes.has(chosen.place.primaryType),
  };
}

async function identifyPlace({ fix, key, request = fetch }) {
  const response = await request("https://places.googleapis.com/v1/places:searchNearby", {
    method: "POST",
    headers: {
      "Content-Type": "application/json",
      "X-Goog-Api-Key": key,
      "X-Goog-FieldMask":
        "places.displayName,places.location,places.primaryType," +
        "places.primaryTypeDisplayName,places.userRatingCount,places.editorialSummary",
    },
    body: JSON.stringify(namingSearchBody(fix)),
    cache: "no-store",
    signal: AbortSignal.timeout(5000),
  });
  if (!response.ok) throw new Error(`Places returned ${response.status}`);
  const { places = [] } = await response.json();
  return matchNamedPlace(fix, places);
}

module.exports = {
  identifyPlace,
  isUsableNamingFix,
  largePlaceTypes,
  matchNamedPlace,
  namingSearchBody,
};

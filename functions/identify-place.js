const { nearestVenues } = require("./match-reviewed-venue");
const { isAirport } = require("./transit-stops");

// Fixes less precise than this can't tell neighbouring shops apart.
const maxAccuracyMetres = 75;
// A shop or café counts only when the user is practically at its pin.
const smallPlaceMetres = 40;
// Large sites (campuses, malls, government buildings, parks, landmarks) can
// have their pin far from where the user actually is on the grounds.
const largePlaceMetres = 150;
const searchRadiusMetres = largePlaceMetres;
// An airport's pin sits in the middle of the airfield, often a kilometre or
// more from the terminals (the same limit the flight check uses).
const airportMetres = 3000;
// Big airports have their own type; desks and kiosks inside are "airport".
const airportTypes = ["airport", "international_airport"];

const largePlaceTypes = new Set([
  "airport", "international_airport", "amusement_park", "aquarium", "botanical_garden", "castle",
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
    // The best-known places nearby, so a landmark isn't crowded out of the
    // 20 results by the shops around it.
    rankPreference: "POPULARITY",
    maxResultCount: 20,
    locationRestriction: {
      circle: {
        center: { latitude: fix.latitude, longitude: fix.longitude },
        radius: searchRadiusMetres,
      },
    },
  };
}

// Only places whose main type is airport. Desks and kiosks inside a terminal
// are typed that way too and would fill a nearest-first list, so the most
// popular come first: the airport itself.
function airportSearchBody(fix) {
  return {
    includedPrimaryTypes: airportTypes,
    rankPreference: "POPULARITY",
    maxResultCount: 5,
    locationRestriction: {
      circle: {
        center: { latitude: fix.latitude, longitude: fix.longitude },
        radius: airportMetres,
      },
    },
  };
}

function displayName(place) {
  const name = place.displayName?.text;
  return typeof name === "string" ? name.trim().slice(0, 120) : "";
}

// Picks the place the user is at: of the places close enough (a shop
// within 40 m, a large site within 150 m), the one most people have reviewed,
// so a landmark wins over the small businesses around it. The nearer one
// wins a tie. A business merely filed under "airport" (a desk, a helipad, a
// travel shop) is never named as one.
function matchNamedPlace(fix, places) {
  const [best] = nearestVenues(fix, places)
    .filter(({ place, distance }) =>
      displayName(place).length > 0 &&
      (!airportTypes.includes(place.primaryType) || isAirport(place)) &&
      distance <= (largePlaceTypes.has(place.primaryType) ? largePlaceMetres : smallPlaceMetres))
    .sort((a, b) => (b.place.userRatingCount ?? 0) - (a.place.userRatingCount ?? 0));
  return best ? describe(best.place) : null;
}

// The airport within 3 km, for a stop at a terminal kerb or gate, far from
// the airport's own pin. Desks and counters inside can be typed "airport"
// too, so the one far more people reviewed (the airport itself) wins.
function matchAirport(fix, places) {
  const [airport] = nearestVenues(fix, places)
    .filter(({ place, distance }) => isAirport(place) &&
      displayName(place).length > 0 && distance <= airportMetres)
    .sort((a, b) => (b.place.userRatingCount ?? 0) - (a.place.userRatingCount ?? 0));
  return airport ? describe(airport.place) : null;
}

function describe(place) {
  const text = (value, length) => typeof value === "string" ? value.trim().slice(0, length) : null;
  return {
    name: displayName(place),
    primaryType: text(place.primaryType, 60),
    typeLabel: text(place.primaryTypeDisplayName?.text, 60),
    // Google's own one-line description; only well-known places have one.
    summary: text(place.editorialSummary?.text, 300),
    large: largePlaceTypes.has(place.primaryType),
  };
}

async function identifyPlace({ fix, key, request = fetch }) {
  async function search(body) {
    const response = await request("https://places.googleapis.com/v1/places:searchNearby", {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        "X-Goog-Api-Key": key,
        "X-Goog-FieldMask":
          "places.displayName,places.location,places.primaryType," +
          "places.primaryTypeDisplayName,places.userRatingCount,places.editorialSummary",
      },
      body: JSON.stringify(body),
      cache: "no-store",
      signal: AbortSignal.timeout(5000),
    });
    if (!response.ok) throw new Error(`Places returned ${response.status}`);
    return (await response.json()).places ?? [];
  }
  // Nothing named right here, e.g. at a terminal kerb far from the
  // airport's pin: name the airport, if a real one is within 3 km.
  const named = matchNamedPlace(fix, await search(namingSearchBody(fix)));
  return named ?? matchAirport(fix, await search(airportSearchBody(fix)));
}

module.exports = {
  airportSearchBody,
  identifyPlace,
  isUsableNamingFix,
  largePlaceTypes,
  matchAirport,
  matchNamedPlace,
  namingSearchBody,
};

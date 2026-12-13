// Tells the app whether points on a long trip are at an airport or a railway
// station, so it can recognise flights and train journeys.

// An airport's pin can be a few kilometres from its terminals.
const airportMetres = 3000;
const stationMetres = 400;
// Big airports have their own type; desks and kiosks inside are "airport".
const airportTypes = ["airport", "international_airport"];
// Even a small regional airport has thousands of reviews. A desk, kiosk or
// shop typed "airport" (e.g. a city-centre luggage concierge) has far fewer.
const minAirportReviews = 500;

// A real airport, not a business Google filed under "airport".
function isAirport(place) {
  return place.primaryType === "international_airport" ||
    (place.primaryType === "airport" && (place.userRatingCount ?? 0) >= minAirportReviews);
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

// Up to 6 points: the trip's start, a few places it paused, and its end.
function parsePoints(data) {
  const points = data?.points;
  if (!Array.isArray(points) || points.length === 0 || points.length > 6) return null;
  const valid = points.every((point) =>
    Number.isFinite(point?.latitude) && Number.isFinite(point?.longitude) &&
    Math.abs(point.latitude) <= 90 && Math.abs(point.longitude) <= 180);
  return valid ? points.map(({ latitude, longitude }) => ({ latitude, longitude })) : null;
}

// "airport", "station" or null for one point.
function stopAt(point, places) {
  let stop = null;
  for (const place of places) {
    if (!Number.isFinite(place.location?.latitude)) continue;
    const metres = distanceMetres(point, place.location);
    // Only a real airport: taxi stands and airline offices list "airport"
    // among their types too.
    if (isAirport(place) && metres <= airportMetres) return "airport";
    if ((place.types ?? []).includes("train_station") && metres <= stationMetres) {
      stop = "station";
    }
  }
  return stop;
}

// The name of the airport at a point, e.g. "Kempegowda International
// Airport", so the app can name the stop a flight left from or landed at.
// Desks inside can be typed "airport" too: the most reviewed one wins.
function airportNameAt(point, places) {
  const [airport] = places
    .filter((place) => isAirport(place) &&
      Number.isFinite(place.location?.latitude) &&
      distanceMetres(point, place.location) <= airportMetres)
    .sort((a, b) => (b.userRatingCount ?? 0) - (a.userRatingCount ?? 0));
  const name = airport?.displayName?.text;
  return typeof name === "string" && name.trim() ? name.trim().slice(0, 120) : null;
}

// For each point: "airport", "station" or null, and the airport's name.
async function findTransitStops({ points, key, request = fetch }) {
  async function search(fieldMask, body) {
    const response = await request("https://places.googleapis.com/v1/places:searchNearby", {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        "X-Goog-Api-Key": key,
        "X-Goog-FieldMask": fieldMask,
      },
      body: JSON.stringify(body),
      signal: AbortSignal.timeout(5000),
    });
    if (!response.ok) throw new Error(`Places returned ${response.status}`);
    return (await response.json()).places ?? [];
  }
  const area = (point) => ({ circle: { center: point, radius: airportMetres } });
  const results = await Promise.all(points.map(async (point) => {
    const stop = stopAt(point, await search(
      "places.location,places.primaryType,places.types,places.userRatingCount",
      {
        includedTypes: [...airportTypes, "train_station"],
        rankPreference: "DISTANCE",
        maxResultCount: 10,
        locationRestriction: area(point),
      },
    ));
    if (stop !== "airport") return { stop, airport: null };
    // Desks and kiosks in the terminal are typed "airport" too and fill the
    // nearest results, so the name comes from the most popular ones.
    const airports = await search(
      "places.location,places.primaryType,places.displayName,places.userRatingCount",
      {
        includedPrimaryTypes: airportTypes,
        rankPreference: "POPULARITY",
        maxResultCount: 5,
        locationRestriction: area(point),
      },
    );
    return { stop, airport: airportNameAt(point, airports) };
  }));
  return {
    stops: results.map(({ stop }) => stop),
    airports: results.map(({ airport }) => airport),
  };
}

module.exports = { airportNameAt, findTransitStops, isAirport, parsePoints, stopAt };

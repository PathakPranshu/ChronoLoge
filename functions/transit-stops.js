// Tells the app whether points on a long trip are at an airport or a railway
// station, so it can recognise flights and train journeys.

// An airport's pin can be a few kilometres from its terminals.
const airportMetres = 3000;
const stationMetres = 400;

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
    if (place.primaryType === "airport" && metres <= airportMetres) return "airport";
    if ((place.types ?? []).includes("train_station") && metres <= stationMetres) {
      stop = "station";
    }
  }
  return stop;
}

async function findTransitStops({ points, key, request = fetch }) {
  return Promise.all(points.map(async (point) => {
    const response = await request("https://places.googleapis.com/v1/places:searchNearby", {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        "X-Goog-Api-Key": key,
        "X-Goog-FieldMask": "places.location,places.primaryType,places.types",
      },
      body: JSON.stringify({
        includedTypes: ["airport", "train_station"],
        rankPreference: "DISTANCE",
        maxResultCount: 10,
        locationRestriction: { circle: { center: point, radius: airportMetres } },
      }),
      signal: AbortSignal.timeout(5000),
    });
    if (!response.ok) throw new Error(`Places returned ${response.status}`);
    const { places = [] } = await response.json();
    return stopAt(point, places);
  }));
}

module.exports = { findTransitStops, parsePoints, stopAt };

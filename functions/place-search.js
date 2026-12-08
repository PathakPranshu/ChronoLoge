const { isPlaceId } = require("./place-photo");

// Search results are biased to within this distance of the user.
const searchBiasMetres = 50000;

function cleanQuery(value) {
  if (typeof value !== "string") return null;
  const query = value.trim().slice(0, 100);
  return query.length >= 2 ? query : null;
}

function hasLocation({ latitude, longitude } = {}) {
  return [latitude, longitude].every(Number.isFinite) &&
    Math.abs(latitude) <= 90 && Math.abs(longitude) <= 180;
}

function autocompleteBody(query, near) {
  return {
    input: query,
    ...(hasLocation(near) && {
      locationBias: {
        circle: {
          center: { latitude: near.latitude, longitude: near.longitude },
          radius: searchBiasMetres,
        },
      },
    }),
  };
}

// Keeps only place suggestions, as { placeId, title, subtitle }.
function readSuggestions(response) {
  return (response?.suggestions ?? [])
    .map(({ placePrediction: place }) => place)
    .filter((place) => isPlaceId(place?.placeId))
    .slice(0, 8)
    .map((place) => ({
      placeId: place.placeId,
      title: (place.structuredFormat?.mainText?.text ?? place.text?.text ?? "").slice(0, 120),
      subtitle: (place.structuredFormat?.secondaryText?.text ?? "").slice(0, 200),
    }))
    .filter(({ title }) => title.length > 0);
}

// Search as you type, like the Google Maps search box. Billed as
// "Autocomplete Requests" (Essentials): 10,000 free a month.
async function searchPlaces({ query, near, key, request = fetch }) {
  const response = await request("https://places.googleapis.com/v1/places:autocomplete", {
    method: "POST",
    headers: { "Content-Type": "application/json", "X-Goog-Api-Key": key },
    body: JSON.stringify(autocompleteBody(query, near)),
    signal: AbortSignal.timeout(5000),
  });
  if (!response.ok) throw new Error(`Places returned ${response.status}`);
  return readSuggestions(await response.json());
}

// Where a chosen suggestion is. Location and address only, so it is billed
// as Place Details Essentials: 10,000 free a month.
async function placeLocation({ placeId, key, request = fetch }) {
  const response = await request(`https://places.googleapis.com/v1/places/${placeId}`, {
    headers: { "X-Goog-Api-Key": key, "X-Goog-FieldMask": "id,location,formattedAddress" },
    signal: AbortSignal.timeout(5000),
  });
  if (!response.ok) throw new Error(`Places returned ${response.status}`);
  const place = await response.json();
  if (!hasLocation(place.location)) return null;
  return {
    latitude: place.location.latitude,
    longitude: place.location.longitude,
    address: typeof place.formattedAddress === "string" ? place.formattedAddress.slice(0, 200) : "",
  };
}

module.exports = {
  autocompleteBody,
  cleanQuery,
  placeLocation,
  readSuggestions,
  searchPlaces,
};

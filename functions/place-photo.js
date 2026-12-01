const { landmarkTypes, nearestVenues, searchRadiusMetres, venueTypes } =
  require("./match-reviewed-venue");

const largeVenueTypes = ["shopping_mall", "school", "primary_school", "secondary_school", "university"];
const photoVenueTypes = [...venueTypes, ...largeVenueTypes];

function isPlaceId(value) {
  return typeof value === "string" && /^[A-Za-z0-9_-]{1,256}$/.test(value);
}

// A school campus or mall can have its map pin farther from the entrance.
function matchPhotoVenue(fix, places) {
  const candidates = nearestVenues(fix, places).filter(({ place, distance }) => {
    const wide = landmarkTypes.includes(place.primaryType) ||
      largeVenueTypes.includes(place.primaryType);
    return isPlaceId(place.id) && distance <= (wide ? 75 : 35);
  });
  const nearest = candidates[0];
  if (!nearest) return { place: null, choices: [] };
  const close = candidates.filter(({ distance }) =>
    distance - nearest.distance < Math.max(15, fix.accuracyMetres));
  if (close.length === 1) return { place: nearest.place, choices: [] };
  return {
    place: null,
    choices: close.slice(0, 5).map(({ place }) => ({
      placeId: place.id,
      name: place.displayName?.text ?? "Unnamed venue",
    })),
  };
}

async function loadPlacePhoto({ fix, placeId, key, request = fetch }) {
  async function read(path, fieldMask, body) {
    const response = await request(`https://places.googleapis.com/v1/${path}`, {
      method: body ? "POST" : "GET",
      headers: {
        "X-Goog-Api-Key": key,
        ...(fieldMask && { "X-Goog-FieldMask": fieldMask }),
        ...(body && { "Content-Type": "application/json" }),
      },
      body: body ? JSON.stringify(body) : undefined,
      cache: "no-store",
      signal: AbortSignal.timeout(4000),
    });
    if (response.status === 404) return null;
    if (!response.ok) throw new Error(`Places returned ${response.status}`);
    return await response.json();
  }

  let place;
  if (placeId) {
    place = await read(`places/${placeId}`, "id,photos");
  } else {
    const nearby = await read(
      "places:searchNearby",
      "places.id,places.displayName,places.location,places.primaryType,places.photos",
      {
        includedPrimaryTypes: photoVenueTypes,
        rankPreference: "DISTANCE",
        maxResultCount: 10,
        locationRestriction: {
          circle: {
            center: { latitude: fix.latitude, longitude: fix.longitude },
            radius: searchRadiusMetres,
          },
        },
      },
    );
    const match = matchPhotoVenue(fix, nearby?.places ?? []);
    if (match.choices.length) return { choices: match.choices };
    place = match.place;
  }
  if (!place) return {};

  const id = place.id;
  const photo = place.photos?.find(({ name }) => {
    const parts = typeof name === "string" ? name.split("/") : [];
    return parts.length === 4 && parts[0] === "places" && parts[1] === id &&
      parts[2] === "photos" && /^[A-Za-z0-9_-]+$/.test(parts[3]);
  });
  if (!isPlaceId(id) || !photo) return isPlaceId(id) ? { placeId: id } : {};

  const image = await read(`${photo.name}/media?maxWidthPx=960&skipHttpRedirect=true`);
  if (!image?.photoUri) return { placeId: id };
  return {
    placeId: id,
    photo: {
      imageUrl: image.photoUri,
      sourceUrl: photo.googleMapsUri,
      authors: photo.authorAttributions ?? [],
    },
  };
}

module.exports = { isPlaceId, loadPlacePhoto, matchPhotoVenue };

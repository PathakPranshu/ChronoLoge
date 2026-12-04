const { isUsableFix, landmarkTypes, nearestVenues, nearbySearchBody, venueTypes } =
  require("./match-reviewed-venue");

const largeVenueTypes = ["shopping_mall", "school", "primary_school", "secondary_school", "university"];
const photoVenueTypes = [...venueTypes, ...largeVenueTypes];

// A named place is searched within this distance of the stop.
const nameSearchMetres = 50000;
// How many name-search results to check before giving up on the name.
const nameCandidatesToCheck = 3;

// Billing (Places API New) is set by the fields asked for, so each request
// asks only for what it needs:
//   Text Search, places.id only        -> Essentials IDs Only: free, unlimited
//   Place Details, id/location/photos  -> Essentials: 10,000 free a month
//   Place Photos media                 -> Place Details Photos: 1,000 free
//   Nearby Search (fallback only)      -> Pro: 5,000 free a month
const idOnlySearchFields = "places.id";
const placeDetailsFields = "id,location,photos";

function isPlaceId(value) {
  return typeof value === "string" && /^[A-Za-z0-9_-]{1,256}$/.test(value);
}

// The name shown on the card, e.g. "Vidhana Soudha" or "Santa Monica".
function cleanPlaceName(value) {
  if (typeof value !== "string") return null;
  const name = value.trim().slice(0, 120);
  return name.length >= 2 ? name : null;
}

function hasLocation({ latitude, longitude } = {}) {
  return [latitude, longitude].every(Number.isFinite) &&
    Math.abs(latitude) <= 90 && Math.abs(longitude) <= 180;
}

function nameSearchBody(name, fix) {
  return {
    textQuery: name,
    maxResultCount: 5,
    locationBias: {
      circle: {
        center: { latitude: fix.latitude, longitude: fix.longitude },
        radius: nameSearchMetres,
      },
    },
  };
}

// The first place with a photo that is actually near the stop, so a search
// for "Santa Monica" can't return a place of that name on another continent.
function matchNamedPhotoPlace(fix, places) {
  return nearestVenues(fix, places)
    .filter(({ place, distance }) => isPlaceId(place.id) &&
      (place.photos?.length ?? 0) > 0 && distance <= nameSearchMetres)
    .sort((a, b) => places.indexOf(a.place) - places.indexOf(b.place))[0]?.place ?? null;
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

async function loadPlacePhoto({ fix, placeId, name, key, request = fetch }) {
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
    // A place ID saved from an earlier lookup: IDs-only details, free.
    place = await read(`places/${placeId}`, "id,photos");
  } else {
    // First the card's name, like searching it in Google Maps: landmarks,
    // government buildings, cafés, neighbourhoods and cities. The search
    // returns IDs only; details are then read for the top results.
    const placeName = cleanPlaceName(name);
    if (placeName && hasLocation(fix)) {
      const found = await read(
        "places:searchText",
        idOnlySearchFields,
        nameSearchBody(placeName, fix),
      );
      const ids = (found?.places ?? [])
        .map((candidate) => candidate.id)
        .filter(isPlaceId)
        .slice(0, nameCandidatesToCheck);
      for (const id of ids) {
        const details = await read(`places/${id}`, placeDetailsFields);
        place = details && matchNamedPhotoPlace(fix, [details]);
        if (place) break;
      }
    }
    // Fallback when the name finds nothing: the venue at a precise fix.
    if (!(place?.photos?.length) && isUsableFix(fix)) {
      const nearby = await read(
        "places:searchNearby",
        "places.id,places.displayName,places.location,places.primaryType,places.photos",
        nearbySearchBody(fix, photoVenueTypes),
      );
      const places = nearby?.places ?? [];
      const match = matchPhotoVenue(fix, places);
      // Several venues equally close: take the nearest, never ask the user.
      const closest = match.choices
        .map(({ placeId: id }) => places.find((candidate) => candidate.id === id))
        .find((candidate) => candidate?.photos?.length);
      place = match.place?.photos?.length ? match.place : closest ?? match.place;
    }
  }
  const id = place?.id;
  if (!isPlaceId(id)) return {};
  const photo = place.photos?.find(({ name }) => {
    const parts = typeof name === "string" ? name.split("/") : [];
    return parts.length === 4 && parts[0] === "places" && parts[1] === id &&
      parts[2] === "photos" && /^[A-Za-z0-9_-]+$/.test(parts[3]);
  });
  if (!photo) return { placeId: id };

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

module.exports = {
  cleanPlaceName,
  hasLocation,
  isPlaceId,
  loadPlacePhoto,
  matchNamedPhotoPlace,
  matchPhotoVenue,
  nameSearchBody,
};

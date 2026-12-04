const assert = require("node:assert/strict");
const test = require("node:test");
const {
  cleanPlaceName,
  loadPlacePhoto,
  matchNamedPhotoPlace,
  nameSearchBody,
} = require("./place-photo");

const vidhanaSoudha = { latitude: 12.9796, longitude: 77.5906 };

function place(id, latitude, longitude, photos = 1) {
  return {
    id,
    location: { latitude, longitude },
    photos: Array.from({ length: photos }, (_, index) => ({
      name: `places/${id}/photos/p${index}`,
      googleMapsUri: "https://maps.google.com/?cid=1",
      authorAttributions: [{ displayName: "Photographer" }],
    })),
  };
}

// Answers each Places URL path exactly, and records what was asked for.
function fakePlaces(responses) {
  const calls = [];
  const request = async (url, options) => {
    const path = url.replace("https://places.googleapis.com/v1/", "").split("?")[0];
    calls.push({
      path,
      fields: options.headers["X-Goog-FieldMask"],
      body: options.body && JSON.parse(options.body),
    });
    return { ok: true, status: 200, json: async () => responses[path] ?? {} };
  };
  return { calls, request };
}

test("cleans the place name shown on the card", () => {
  assert.equal(cleanPlaceName("  Vidhana Soudha "), "Vidhana Soudha");
  assert.equal(cleanPlaceName("x"), null);
  assert.equal(cleanPlaceName(42), null);
});

test("searches the name around the stop", () => {
  const body = nameSearchBody("Santa Monica", vidhanaSoudha);
  assert.equal(body.textQuery, "Santa Monica");
  assert.deepEqual(body.locationBias.circle.center, vidhanaSoudha);
});

test("ignores a same-named place far away and places without photos", () => {
  const match = matchNamedPhotoPlace(vidhanaSoudha, [
    place("faraway", 34.0195, -118.4912),
    place("nophotos", 12.98, 77.59, 0),
    place("nearby", 12.9797, 77.5907),
  ]);
  assert.equal(match.id, "nearby");
});

test("finds a photo by name with an ID-only search, then cheap details", async () => {
  const { calls, request } = fakePlaces({
    "places:searchText": { places: [{ id: "vidhana" }] },
    "places/vidhana": place("vidhana", 12.9797, 77.5907),
    "places/vidhana/photos/p0/media": {
      photoUri: "https://lh3.googleusercontent.com/photo",
    },
  });
  const result = await loadPlacePhoto({
    fix: vidhanaSoudha,
    name: "Vidhana Soudha",
    key: "test",
    request,
  });
  assert.equal(result.placeId, "vidhana");
  assert.equal(result.photo.imageUrl, "https://lh3.googleusercontent.com/photo");
  assert.deepEqual(
    calls.map(({ path, fields }) => [path, fields]),
    [
      // Billed as "Text Search Essentials (IDs Only)": free.
      ["places:searchText", "places.id"],
      // Billed as Place Details Essentials.
      ["places/vidhana", "id,location,photos"],
      ["places/vidhana/photos/p0/media", undefined],
    ],
  );
  assert.equal(calls[0].body.textQuery, "Vidhana Soudha");
});

test("skips a same-named result far away and checks the next one", async () => {
  const { calls, request } = fakePlaces({
    "places:searchText": { places: [{ id: "faraway" }, { id: "nearby" }] },
    "places/faraway": place("faraway", 34.0195, -118.4912),
    "places/nearby": place("nearby", 12.9797, 77.5907),
    "places/nearby/photos/p0/media": {
      photoUri: "https://lh3.googleusercontent.com/nearby",
    },
  });
  const result = await loadPlacePhoto({
    fix: vidhanaSoudha,
    name: "Santa Monica",
    key: "test",
    request,
  });
  assert.equal(result.placeId, "nearby");
  assert.ok(!calls.some(({ path }) => path === "places:searchNearby"));
});

test("only falls back to the paid nearby search when the name finds nothing", async () => {
  const cafe = (id, metresNorth) => ({
    ...place(id, vidhanaSoudha.latitude + metresNorth / 111195, vidhanaSoudha.longitude),
    primaryType: "cafe",
  });
  const { calls, request } = fakePlaces({
    "places:searchText": { places: [] },
    "places:searchNearby": { places: [cafe("near", 5), cafe("next", 8)] },
    "places/near/photos/p0/media": {
      photoUri: "https://lh3.googleusercontent.com/near",
    },
  });
  const result = await loadPlacePhoto({
    fix: { ...vidhanaSoudha, accuracyMetres: 10 },
    name: "Somewhere unknown",
    key: "test",
    request,
  });
  // Equally close venues resolve to the nearest; the user never chooses.
  assert.equal(result.choices, undefined);
  assert.equal(result.placeId, "near");
  assert.deepEqual(calls.map(({ path }) => path), [
    "places:searchText",
    "places:searchNearby",
    "places/near/photos/p0/media",
  ]);
});

test("a saved place ID reads only IDs-only details", async () => {
  const { calls, request } = fakePlaces({
    "places/saved": place("saved", 12.9797, 77.5907),
    "places/saved/photos/p0/media": {
      photoUri: "https://lh3.googleusercontent.com/saved",
    },
  });
  const result = await loadPlacePhoto({ placeId: "saved", key: "test", request });
  assert.equal(result.placeId, "saved");
  assert.deepEqual(calls[0], { path: "places/saved", fields: "id,photos", body: undefined });
});

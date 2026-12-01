const assert = require("node:assert/strict");
const test = require("node:test");
const { lookupReviewedVenue } = require("./index");
const { isUsableFix, matchReviewedVenue, venueTypes } = require("./match-reviewed-venue");
const { loadPlacePhoto, matchPhotoVenue } = require("./place-photo");

const fix = { latitude: 12, longitude: 77, accuracyMetres: 20 };

function place(id, metresNorth, userRatingCount, primaryType) {
  return {
    id,
    userRatingCount,
    primaryType,
    location: { latitude: fix.latitude + metresNorth / 111195, longitude: fix.longitude },
  };
}

test("includes distinct primary types for landmarks in the nearby search", () => {
  for (const landmarkType of [
    "tourist_attraction",
    "castle",
    "cultural_landmark",
    "historical_landmark",
    "historical_place",
    "monument",
  ]) {
    assert.ok(venueTypes.includes(landmarkType), `Missing place type: ${landmarkType}`);
  }
});

test("matches an isolated reviewed venue", () => {
  assert.deepEqual(matchReviewedVenue(fix, [place("cafe", 5, 5, "cafe"), place("museum", 60, 50)]), {
    placeId: "cafe",
    outcome: "matched",
    primaryType: "cafe",
  });
});

test("uses 35 metres for cafes and 75 metres for reviewed landmarks", () => {
  assert.equal(matchReviewedVenue(fix, [place("cafe", 36, 50, "cafe")]).outcome, "too_far");
  assert.deepEqual(matchReviewedVenue(fix, [place("tower", 74, 50, "monument")]), {
    placeId: "tower",
    outcome: "matched",
    primaryType: "monument",
  });
  assert.equal(matchReviewedVenue(fix, [place("tower", 76, 50, "monument")]).outcome, "too_far");
});

test("checks for nearby competitors even beyond the landmark match radius", () => {
  const results = [place("tower", 74, 50, "monument"), place("castle", 85, 20, "castle")];
  assert.equal(matchReviewedVenue(fix, results).outcome, "ambiguous");
});

test("does not replace the nearest unreviewed spot with a farther venue", () => {
  assert.deepEqual(matchReviewedVenue(fix, [place("near", 4, 2), place("farther", 30, 60)]), {
    placeId: null,
    outcome: "insufficient_place_details",
    primaryType: null,
  });
});

test("skips close competing venues, distant venues, and empty results", () => {
  assert.deepEqual(matchReviewedVenue(fix, [place("a", 5, 15), place("b", 17, 70)]), {
    placeId: null,
    outcome: "ambiguous",
    primaryType: null,
  });
  assert.deepEqual(matchReviewedVenue(fix, [place("distant", 45, 100)]), {
    placeId: null,
    outcome: "too_far",
    primaryType: null,
  });
  assert.deepEqual(matchReviewedVenue(fix, []), {
    placeId: null,
    outcome: "no_candidates",
    primaryType: null,
  });
});

test("rejects invalid or imprecise fixes before a paid request", () => {
  assert.equal(isUsableFix(fix), true);
  assert.equal(isUsableFix({ ...fix, accuracyMetres: 36 }), false);
  assert.equal(isUsableFix({ ...fix, latitude: 91 }), false);
  assert.equal(isUsableFix({ ...fix, longitude: "77" }), false);
});

test("the callable requires sign-in before considering a lookup", async () => {
  await assert.rejects(
    lookupReviewedVenue.run({ data: fix }),
    { code: "unauthenticated" },
  );
  assert.deepEqual(
    await lookupReviewedVenue.run({ auth: { uid: "test-user" }, data: { ...fix, accuracyMetres: 50 } }),
    { placeId: null },
  );
  await assert.rejects(
    lookupReviewedVenue.run({ auth: { uid: "test-user" }, data: { action: "photo", placeId: "../invalid" } }),
    { code: "invalid-argument" },
  );
});

test("photo matching supports malls and schools and asks about close venues", () => {
  const mall = place("mall", 55, 0, "shopping_mall");
  const school = place("school", 65, 0, "secondary_school");
  assert.equal(matchPhotoVenue(fix, [mall]).place, mall);
  assert.equal(matchPhotoVenue(fix, [school]).place, school);
  assert.deepEqual(
    matchPhotoVenue(fix, [mall, school]).choices.map(({ placeId }) => placeId),
    ["mall", "school"],
  );
});

test("a saved place ID fetches photo metadata and one attributed image", async () => {
  const calls = [];
  const authors = [{ displayName: "Example Photographer" }];
  const result = await loadPlacePhoto({
    placeId: "mall",
    key: "test-key",
    request: async (url, options) => {
      calls.push({ url, mask: options.headers["X-Goog-FieldMask"] });
      return new Response(JSON.stringify(calls.length === 1 ? {
        id: "mall",
        photos: [
          { name: "places/differentPlace/photos/otherPhoto" },
          {
            name: "places/mall/photos/image",
            googleMapsUri: "https://maps.google.com/maps/example",
            authorAttributions: authors,
          },
        ],
      } : { photoUri: "https://lh3.googleusercontent.com/example" }));
    },
  });
  assert.deepEqual(calls, [
    { url: "https://places.googleapis.com/v1/places/mall", mask: "id,photos" },
    {
      url: "https://places.googleapis.com/v1/places/mall/photos/image/media?maxWidthPx=960&skipHttpRedirect=true",
      mask: undefined,
    },
  ]);
  assert.deepEqual(result, {
    placeId: "mall",
    photo: {
      imageUrl: "https://lh3.googleusercontent.com/example",
      sourceUrl: "https://maps.google.com/maps/example",
      authors,
    },
  });
});
